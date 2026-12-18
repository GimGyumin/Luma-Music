// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SafariServices
import UIKit

/// Presents web links in an in-app Safari sheet on top of whatever is currently on screen.
enum ExternalLinkOpener {
    /// Like `open(_:)`, but silently ignores anything that is not a link into the official
    /// GitHub project. Help and Feedback use it so that unexpected remote content can never
    /// send the user to an arbitrary address.
    @MainActor
    static func openTrusted(_ url: URL?) {
        guard let candidate = url, LumaURLs.isTrustedGitHubURL(candidate) else { return }
        open(candidate)
    }

    /// Shows `url` in an `SFSafariViewController` page sheet. Does nothing when no foreground
    /// window is available to present from.
    @MainActor
    static func open(_ url: URL) {
        guard let host = frontmostController() else { return }
        let browser = SFSafariViewController(url: url)
        browser.modalPresentationStyle = .pageSheet
        host.present(browser, animated: true)
    }

    /// Root controller of the key window in the foreground-active scene, followed down to the
    /// controller the user is actually looking at.
    @MainActor
    private static func frontmostController() -> UIViewController? {
        let windowScenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = windowScenes.first(where: { $0.activationState == .foregroundActive })
        guard let root = activeScene?.keyWindow?.rootViewController else { return nil }
        return descend(from: root)
    }

    /// Follows presented modals first, then the visible child of navigation and tab containers.
    @MainActor
    private static func descend(from controller: UIViewController) -> UIViewController {
        if let modal = controller.presentedViewController {
            return descend(from: modal)
        }
        switch controller {
        case let navigation as UINavigationController:
            return descend(from: navigation.visibleViewController ?? navigation)
        case let tabs as UITabBarController:
            return descend(from: tabs.selectedViewController ?? tabs)
        default:
            return controller
        }
    }
}
