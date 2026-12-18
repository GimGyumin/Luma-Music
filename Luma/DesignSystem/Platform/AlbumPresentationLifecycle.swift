// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit
import OSLog

/// Suspends page-owned loading at departure, resumes it on a real return, and disables
/// touch handling on a page that has left its navigation stack. It never changes the
/// page's visibility: the SwiftUI zoom owns that surface for the whole transition.
struct AlbumPresentationLifecycle: UIViewControllerRepresentable {
    var pageID: String = ""
    var onDeparture: () -> Void = {}
    var onReturn: () async -> Void = {}
    func makeUIViewController(context: Context) -> AlbumPresentationController {
        let controller = AlbumPresentationController()
        controller.pageID = pageID
        controller.onDeparture = onDeparture
        controller.onReturn = onReturn
        controller.bindValuePath(context.environment.detailNavigationPath)
        return controller
    }
    func updateUIViewController(_ controller: AlbumPresentationController, context: Context) {
        controller.pageID = pageID
        controller.onDeparture = onDeparture
        controller.onReturn = onReturn
        controller.bindValuePath(context.environment.detailNavigationPath)
    }
}

final class AlbumPresentationController: UIViewController {
    var pageID: String = ""
    var onDeparture: () -> Void = {}
    var onReturn: () async -> Void = {}
    private let sessionID = String(UUID().uuidString.prefix(8))
    private var returnTask: Task<Void, Never>?
    private var appearanceRevision = 0
    private var isVisible = false
    private var pageWasAttached = false
    private var departureStarted = false
    private var departureCompletionPending = false
    /// Set when the edge-swipe coordinator is interactive. While true, a path
    /// reduction cannot be treated as a committed pop; the gesture may still cancel.
    private var isInteractiveDeparture = false
    /// Set once a transition has committed the page off the navigation stack. Late
    /// appearance callbacks after that point must never resume page-owned work even if
    /// the stack array updates a turn later.
    private var committedPop = false
    /// A committed pop or swipe-back. Unlike `committedPop`, this is also set while the
    /// UIKit transition is still settling, so a late `viewDidAppear` cannot restart
    /// album loading behind the shrinking zoom snapshot.
    private var isDismissing = false
    private weak var page: UIViewController?
    private weak var navigation: UINavigationController?
    private var mountedPathDepth: Int?
    private var currentPathDepth: (() -> Int)?

    func bindValuePath(_ path: Binding<NavigationPath>?) {
        guard let path else { return }
        // Capture once: a dismissed destination may be updated after its path shrinks.
        // Replacing this depth then would make a late didAppear look like a real return.
        if mountedPathDepth == nil, path.wrappedValue.count > 0 {
            mountedPathDepth = path.wrappedValue.count
        }
        currentPathDepth = { path.wrappedValue.count }
    }

    private var valuePathHasPopped: Bool {
        guard let mountedPathDepth, let currentPathDepth else { return false }
        return currentPathDepth() < mountedPathDepth
    }

    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        captureNavigationPage()
        let coordinator = transitionCoordinator ?? navigation?.transitionCoordinator
        // SwiftUI can detach this representable while its hosting page is still on top.
        guard valuePathHasPopped || hostingPageIsLeaving(page, in: navigation, coordinator: coordinator) else { return }
        beginDeparture(using: coordinator)
    }

    private func beginDeparture(using coordinator: (any UIViewControllerTransitionCoordinator)?) {
        guard !departureStarted, !committedPop else { return }
        departureStarted = true
        appearanceRevision &+= 1
        isVisible = false
        departureCompletionPending = false
        returnTask?.cancel()
        returnTask = nil
        isInteractiveDeparture = coordinator?.isInteractive == true
        logPop("willDepart")
        onDeparture()
        if let coordinator { registerDepartureTransition(using: coordinator) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        captureNavigationPage()
        // A late appearance callback from a page that already left the stack is what
        // re-presents a completed swipe-back. committedPop is intentionally permanent
        // for this controller: a complete pop must never resume or re-enable the page.
        guard !committedPop, !isDismissing, !departureCompletionPending,
              !pageHasLeftNavigationStack, !valuePathHasPopped else {
            disableInteractionIfPopped()
            return
        }
        enablePageInteraction()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        captureNavigationPage()
        if page?.viewIfLoaded?.window != nil { pageWasAttached = true }
        guard !committedPop, !isDismissing, !pageHasLeftNavigationStack, !valuePathHasPopped else {
            disableInteractionIfPopped()
            return
        }
        // Record the appearance before the settle gate: a cancelled swipe completes
        // before or after didAppear, and the completion owns the actual resume.
        isVisible = true
        isInteractiveDeparture = false
        guard !departureCompletionPending else { return }
        enablePageInteraction()
        resumeIfCurrent(revision: appearanceRevision)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        captureNavigationPage()
        if !departureStarted {
            let detached = pageWasAttached && page?.viewIfLoaded?.window == nil
            guard !isCurrentPage || detached else { return }
            beginDeparture(using: nil)
        }
        let completionWasPending = departureCompletionPending
        isVisible = false
        departureCompletionPending = false
        returnTask?.cancel()
        returnTask = nil
        // Do not mark a committed pop while a transition is still interactive. SwiftUI
        // can remove the path value as the edge-swipe begins; only the transition
        // completion can distinguish a commit from a cancelled swipe.
        if !completionWasPending, !isInteractiveDeparture {
            if !isPageInStack || valuePathHasPopped {
                committedPop = true
                isDismissing = true
            }
        }
        logPop("didDisappear")
        disableInteractionIfPopped()
    }

    /// Registers against the transition that is starting in `viewWillDisappear`.
    ///
    /// `isCancelled` at the completion is the authoritative difference between a
    /// cancelled edge-swipe (page stays) and a committed one (page is gone). Appearance
    /// callbacks alone cannot tell those apart while the transition is still settling.
    private func registerDepartureTransition(using coordinator: any UIViewControllerTransitionCoordinator) {
        let revision = appearanceRevision
        departureCompletionPending = true
        let registered = coordinator.animate(alongsideTransition: nil) { [weak self] context in
            guard let self, appearanceRevision == revision else { return }
            departureCompletionPending = false
            Logger.ui.debug("[ALBUM-POP] transition-complete session=\(self.sessionID, privacy: .public) album=\(self.pageID, privacy: .public) cancelled=\(context.isCancelled, privacy: .public) inStack=\(self.isPageInStack, privacy: .public) window=\(self.page?.view.window != nil, privacy: .public)")
            if context.isCancelled {
                isInteractiveDeparture = false
                isDismissing = false
                enablePageInteraction()
                // Resume here when the appearance already landed, otherwise didAppear
                // resumes once the cancelled swipe has fully settled.
                resumeIfCurrent(revision: revision)
            } else {
                isInteractiveDeparture = false
                // Push-over keeps the page in `navigation.viewControllers`; only a page
                // that actually left the stack is a committed pop.
                if !isPageInStack || valuePathHasPopped {
                    isDismissing = true
                    committedPop = true
                    returnTask?.cancel()
                } else {
                    // SwiftUI can commit the path removal one turn after the UIKit
                    // completion. Re-check once the stack has settled; a genuine
                    // push-over keeps the page in the array and is left alone.
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        Logger.ui.debug("[ALBUM-POP] settle session=\(self.sessionID, privacy: .public) album=\(self.pageID, privacy: .public) inStack=\(self.isPageInStack, privacy: .public) visible=\(self.isVisible, privacy: .public) window=\(self.page?.view.window != nil, privacy: .public)")
                        guard !self.isVisible else { return }
                        if !self.isPageInStack || self.valuePathHasPopped {
                            self.isDismissing = true
                            self.committedPop = true
                            self.returnTask?.cancel()
                            self.disableInteractionIfPopped()
                        }
                    }
                }
                disableInteractionIfPopped()
            }
        }
        if !registered { departureCompletionPending = false }

        coordinator.notifyWhenInteractionChanges { [weak self] context in
            guard let self, appearanceRevision == revision else { return }
            // Only a real edge-swipe owns this decision. A push, sheet or
            // fullScreenCover can share the coordinator but is not user-driven.
            guard context.initiallyInteractive, !context.isInteractive else { return }
            Logger.ui.debug("[ALBUM-POP] interaction-end session=\(self.sessionID, privacy: .public) album=\(self.pageID, privacy: .public) cancelled=\(context.isCancelled, privacy: .public) inStack=\(self.isPageInStack, privacy: .public)")
            if context.isCancelled {
                self.isDismissing = false
                enablePageInteraction()
            } else {
                // The swipe-back was committed. Stop the outgoing page's controls from
                // accepting taps while the zoom settles; the next page is already
                // becoming visible underneath. If UIKit reports the cancellation late,
                // the appearance callbacks restore the returning page.
                self.isDismissing = true
                disableOutgoingInteraction()
            }
        }
    }

    private func disableOutgoingInteraction() {
        guard let page else { return }
        page.view.isUserInteractionEnabled = false
    }

    /// Blocks touches from a page that has left the navigation stack. Visibility and
    /// layer removal are deliberately untouched: mutating them while the navigation
    /// transition is still rendering produces black frames, a full-screen rebound, or
    /// an abrupt disappearance. The transition owns that surface.
    private func disableInteractionIfPopped() {
        guard let page, let navigation, page.view.isUserInteractionEnabled else { return }
        guard isDismissing || valuePathHasPopped
                || !navigation.viewControllers.contains(where: { $0 === page }) else { return }
        page.view.isUserInteractionEnabled = false
        Logger.ui.debug("[ALBUM-POP] interaction-disabled session=\(self.sessionID, privacy: .public) album=\(self.pageID, privacy: .public) pathPopped=\(self.valuePathHasPopped, privacy: .public) window=\(page.view.window != nil, privacy: .public)")
    }

    private func enablePageInteraction() {
        guard let page, !page.view.isUserInteractionEnabled else { return }
        page.view.isUserInteractionEnabled = true
        Logger.ui.debug("[ALBUM-POP] interaction-enabled session=\(self.sessionID, privacy: .public) album=\(self.pageID, privacy: .public) inStack=\(self.isPageInStack, privacy: .public)")
    }

    private var isPageInStack: Bool {
        guard let navigation else { return true }
        guard let page else { return false }
        return navigation.viewControllers.contains { $0 === page }
    }

    private func logPop(_ event: String) {
        Logger.ui.debug("[ALBUM-POP] \(event, privacy: .public) session=\(self.sessionID, privacy: .public) album=\(self.pageID, privacy: .public) inStack=\(self.isPageInStack, privacy: .public) top=\(self.isCurrentPage, privacy: .public) pathDepth=\(self.currentPathDepth?() ?? -1, privacy: .public) mountedDepth=\(self.mountedPathDepth ?? -1, privacy: .public) committed=\(self.committedPop, privacy: .public) dismissing=\(self.isDismissing, privacy: .public) window=\(self.page?.view.window != nil, privacy: .public)")
    }

    private var pageHasLeftNavigationStack: Bool {
        guard let navigation else { return false }
        guard let page else { return false }
        return !navigation.viewControllers.contains { $0 === page }
    }

    deinit {}

    private func captureNavigationPage() {
        var candidate = parent
        while let controller = candidate {
            if let stack = controller.navigationController,
               controller.parent === stack || stack.viewControllers.contains(where: { $0 === controller }) {
                page = controller
                navigation = stack
                return
            }
            candidate = controller.parent
        }
    }

    private var isCurrentPage: Bool {
        guard !isDismissing, !valuePathHasPopped else { return false }
        guard let navigation else { return parent != nil }
        // A navigation stack exists, but the controller that owns it could not be
        // identified: treat the page as gone rather than resuming it after a pop.
        guard let page else { return false }
        return navigation.topViewController === page
    }

    private func resumeIfCurrent(revision: Int) {
        guard !committedPop, !isDismissing, !pageHasLeftNavigationStack, isVisible, isCurrentPage,
              appearanceRevision == revision, returnTask == nil else { return }
        departureStarted = false
        returnTask = Task { [weak self] in
            guard !Task.isCancelled, let self, !committedPop, !isDismissing, isVisible,
                  !pageHasLeftNavigationStack, isCurrentPage,
                  appearanceRevision == revision else { return }
            await onReturn()
        }
    }
}

/// UIKit also forwards appearance events when SwiftUI is only reparenting a child.
@MainActor
func hostingPageIsLeaving(
    _ page: UIViewController?, in navigation: UINavigationController?,
    coordinator: (any UIViewControllerTransitionCoordinator)?
) -> Bool {
    guard let page, let navigation else { return true }
    if navigation.topViewController !== page || page.isBeingDismissed || navigation.isBeingDismissed { return true }
    if let outgoing = coordinator?.viewController(forKey: .from) {
        return outgoing === page || outgoing === navigation
    }
    return coordinator?.initiallyInteractive == true
}
