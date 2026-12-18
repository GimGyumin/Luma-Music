// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

/// Shared controller that lets a detail page (album/playlist/artist) push its cover-derived
/// light/dark appearance up to the root chrome — tab bar and mini player — so their text /
/// glyphs flip to white or black to match the currently visible artwork page.
///
/// Detail pages write an override while visible and clear it on disappear; everything else
/// reads `overrideColorScheme ?? system colorScheme`.
@MainActor
@Observable
final class ChromeAppearance {
    /// Non-nil only while a themed detail page is frontmost and wants a forced scheme.
    private var owners: [(id: UUID, scheme: ColorScheme?)] = []
    var overrideColorScheme: ColorScheme? { owners.last?.scheme }

    func appear(id: UUID, scheme: ColorScheme?) {
        guard owners.last?.id != id || owners.last?.scheme != scheme else { return }
        owners.removeAll { $0.id == id }
        owners.append((id, scheme))
    }

    func update(id: UUID, scheme: ColorScheme?) {
        guard let index = owners.firstIndex(where: { $0.id == id }) else { return }
        guard owners[index].scheme != scheme else { return }
        owners[index].scheme = scheme
    }

    func disappear(id: UUID) {
        guard owners.contains(where: { $0.id == id }) else { return }
        owners.removeAll { $0.id == id }
    }
}

extension View {
    /// Pushes a themed detail page's `preferredColorScheme` into the shared
    /// `ChromeAppearance` while visible, restoring the previous override on disappear.
    func chromeAppearance(_ scheme: ColorScheme?) -> some View {
        modifier(ThemedChromeSchemeModifier(scheme: scheme))
    }
}

/// Observe chrome below the navigation owner. A pop restores the previous scheme;
/// that update must not re-evaluate every NavigationStack destination mid-transition.
///
/// The style is pushed straight into the UIKit tab bar instead of using a root
/// `.toolbarColorScheme(_, for: .tabBar)`. The SwiftUI modifier participates in the
/// TabView's body evaluation, so publishing a new artwork scheme while a zoom
/// transition is settling can invalidate the transition snapshot and make the tab
/// bar flicker or reappear late. The bridge below is deliberately outside that path.
struct TabBarChromeAppearance: ViewModifier {
    @Environment(ChromeAppearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background {
            TabBarChromeBridge(
                desiredScheme: appearance.overrideColorScheme,
                systemScheme: colorScheme
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct ThemedChromeSchemeModifier: ViewModifier {
    let scheme: ColorScheme?
    @Environment(ChromeAppearance.self) private var chromeAppearance
    @State private var ownerID = UUID()

    func body(content: Content) -> some View {
        content.background {
            ChromeAppearanceLifecycle(appearance: chromeAppearance, ownerID: ownerID, scheme: scheme)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// SwiftUI onAppear runs for the revealed page before an interactive pop commits.
/// Publishing root TabView chrome then can invalidate the transition in progress.
/// UIKit's completed appearance callbacks also distinguish a cancelled pop correctly.
private struct ChromeAppearanceLifecycle: UIViewControllerRepresentable {
    let appearance: ChromeAppearance
    let ownerID: UUID
    let scheme: ColorScheme?

    func makeUIViewController(context: Context) -> ChromeAppearanceController {
        ChromeAppearanceController(appearance: appearance, ownerID: ownerID, scheme: scheme)
    }

    func updateUIViewController(_ controller: ChromeAppearanceController, context: Context) {
        controller.update(scheme: scheme)
    }

    static func dismantleUIViewController(_ controller: ChromeAppearanceController, coordinator: ()) {
        controller.releaseAppearance()
    }
}

final class ChromeAppearanceController: UIViewController {
    private let appearance: ChromeAppearance
    private let ownerID: UUID
    private var scheme: ColorScheme?
    private var isVisible = false
    private var pageWasAttached = false
    private var isLeaving = false
    private var visibilityRevision = 0
    private var departureCompletionPending = false
    private weak var navigationPage: UIViewController?
    private weak var navigationStack: UINavigationController?

    init(appearance: ChromeAppearance, ownerID: UUID, scheme: ColorScheme?) {
        self.appearance = appearance
        self.ownerID = ownerID
        self.scheme = scheme
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func loadView() {
        view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        captureNavigationPage()
        let coordinator = transitionCoordinator ?? navigationStack?.transitionCoordinator
        guard !isLeaving, hostingPageIsLeaving(navigationPage, in: navigationStack, coordinator: coordinator) else { return }
        isLeaving = true
        visibilityRevision &+= 1
        let revision = visibilityRevision
        if let coordinator {
            let appearance = appearance, ownerID = ownerID
            // didDisappear can be too late to find/register the interactive coordinator.
            // Register now, before the gesture's finish/cancel animation begins.
            departureCompletionPending = coordinator.animate(alongsideTransition: nil) { [weak self] context in
                guard let self else {
                    guard !context.isCancelled else { return }
                    DispatchQueue.main.async {
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { appearance.disappear(id: ownerID) }
                    }
                    return
                }
                guard visibilityRevision == revision else { return }
                departureCompletionPending = false
                if context.isCancelled {
                    isLeaving = false
                    guard isCurrentNavigationPage else { return }
                    isVisible = true
                    publishAppearanceIfCurrent()
                } else {
                    releaseAppearance()
                }
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        captureNavigationPage()
        guard isCurrentNavigationPage else { return }
        if navigationPage?.viewIfLoaded?.window != nil { pageWasAttached = true }
        guard !isVisible || isLeaving else { return }
        isVisible = true
        isLeaving = false
        departureCompletionPending = false
        visibilityRevision &+= 1
        publishAppearanceIfCurrent()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        let detached = pageWasAttached && navigationPage?.viewIfLoaded?.window == nil
        guard isLeaving || !isCurrentNavigationPage || detached else { return }
        releaseAppearance()
    }

    func update(scheme: ColorScheme?) {
        guard self.scheme != scheme else { return }
        self.scheme = scheme
        guard isVisible, !isLeaving else { return }
        // A palette can arrive during an interactive pop. Use the same completion
        // boundary as appearance changes, then recheck whether this page still owns it.
        publishAfterTransition { controller in
            guard controller.isVisible, !controller.isLeaving, controller.isCurrentNavigationPage else { return }
            controller.appearance.update(id: controller.ownerID, scheme: controller.scheme)
        }
    }

    private func captureNavigationPage() {
        var candidate = parent
        while let controller = candidate {
            if let stack = controller.navigationController,
               controller.parent === stack || stack.viewControllers.contains(where: { $0 === controller }) {
                navigationPage = controller
                navigationStack = stack
                return
            }
            candidate = controller.parent
        }
    }

    private var isCurrentNavigationPage: Bool {
        guard let navigationPage, let navigationStack else { return parent != nil }
        return navigationStack.topViewController === navigationPage
    }

    func releaseAppearance() {
        isVisible = false
        guard !departureCompletionPending else { return }
        visibilityRevision &+= 1
        // UIKit has called didDisappear, but the zoom transition can still own its
        // snapshot until the coordinator completes. Publishing into TabView in this
        // callback can invalidate that snapshot's removal transaction.
        let appearance = appearance, ownerID = ownerID
        let revision = visibilityRevision
        let release: @MainActor () -> Void = { [weak self] in
            guard self == nil || (self?.visibilityRevision == revision && self?.isVisible == false) else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { appearance.disappear(id: ownerID) }
        }
        DispatchQueue.main.async(execute: release)
    }

    private func publishAppearanceIfCurrent() {
        publishAfterTransition { controller in
            guard controller.isVisible, !controller.isLeaving, controller.isCurrentNavigationPage else { return }
            controller.appearance.appear(id: controller.ownerID, scheme: controller.scheme)
        }
    }

    private func publishAfterTransition(_ change: @escaping @MainActor (ChromeAppearanceController) -> Void) {
        let revision = visibilityRevision
        let publish: @MainActor () -> Void = { [weak self] in
            guard let self, visibilityRevision == revision else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { change(self) }
        }
        if let coordinator = transitionCoordinator {
            let scheduled = coordinator.animate(alongsideTransition: nil) { context in
                guard !context.isCancelled else { return }
                DispatchQueue.main.async(execute: publish)
            }
            if !scheduled { DispatchQueue.main.async(execute: publish) }
        } else {
            DispatchQueue.main.async(execute: publish)
        }
    }
}
