// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import UIKit

@Observable @MainActor
final class IPadSidebarInsets {
    fileprivate var horizontal = CGSize.zero
}

struct IPadPlayerAlignment: ViewModifier {
    let sidebarInsets: IPadSidebarInsets
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let insets = sidebarInsets.horizontal
        let isLeftToRight = layoutDirection == .leftToRight
        content
            .padding(.leading, isLeftToRight ? insets.width : insets.height)
            .padding(.trailing, isLeftToRight ? insets.height : insets.width)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: insets)
    }
}

@available(iOS 26.0, *)
struct IPadTabContentGuide: UIViewControllerRepresentable {
    let sidebarInsets: IPadSidebarInsets

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.sidebarInsets = sidebarInsets
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.removeGuideObserver()
    }

    final class Controller: UIViewController {
        weak var sidebarInsets: IPadSidebarInsets?
        private weak var tabController: UITabBarController?
        private var pendingInsets: CGSize?
        private var guideObserver: GuideObserver?

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            updateInsets()
        }

        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            updateInsets()
        }

        private func updateInsets() {
            guard let window = view.window else { return }
            if tabController?.viewIfLoaded?.window !== window {
                removeGuideObserver()
                if let tabBarController {
                    tabController = tabBarController
                } else if let root = window.rootViewController {
                    tabController = Self.findTabController(in: root)
                }
            }
            guard let tabController, let tabView = tabController.viewIfLoaded else { return }
            if guideObserver == nil { observeGuide(of: tabController, in: tabView) }
            let guideFrame = tabController.contentLayoutGuide.layoutFrame
            guard guideFrame.width > 0, view.bounds.width > 0 else { return }
            let guide = tabView.convert(guideFrame, to: view)
            let bounds = view.bounds
            let insets = CGSize(width: max(0, guide.minX - bounds.minX).rounded(),
                                height: max(0, bounds.maxX - guide.maxX).rounded())
            guard insets.width + insets.height < bounds.width else { return }
            guard pendingInsets != insets else { return }
            pendingInsets = insets
            // Publish after UIKit's layout pass and only invalidate the player.
            Task { @MainActor [weak self] in
                guard let self, pendingInsets == insets else { return }
                sidebarInsets?.horizontal = insets
            }
        }

        private func observeGuide(of controller: UITabBarController, in tabView: UIView) {
            // The outer SwiftUI stack can keep the same size while UIKit moves the
            // guide. A child pinned to the guide gets a layout callback in that case.
            let observer = GuideObserver()
            observer.translatesAutoresizingMaskIntoConstraints = false
            observer.isUserInteractionEnabled = false
            observer.accessibilityElementsHidden = true
            observer.onLayout = { [weak self] in self?.updateInsets() }
            guideObserver = observer
            tabView.addSubview(observer)
            let guide = controller.contentLayoutGuide
            NSLayoutConstraint.activate([
                observer.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
                observer.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
                observer.topAnchor.constraint(equalTo: guide.topAnchor),
                observer.heightAnchor.constraint(equalToConstant: 1)
            ])
        }

        func removeGuideObserver() {
            guideObserver?.removeFromSuperview()
            guideObserver = nil
        }

        private static func findTabController(in controller: UIViewController) -> UITabBarController? {
            if let controller = controller as? UITabBarController { return controller }
            for child in controller.children {
                if let tab = findTabController(in: child) { return tab }
            }
            return nil
        }
    }

    private final class GuideObserver: UIView {
        var onLayout: (() -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }
}
