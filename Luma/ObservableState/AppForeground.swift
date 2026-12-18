// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import Observation
import UIKit

/// Whether the app is on screen. Unlike `scenePhase`, it does not change while
/// the app switcher or Control Center covers the app, so pages that read it are
/// not redrawn or reloaded then, and an open menu stays open.
@MainActor
@Observable
final class AppForeground {
    static let shared = AppForeground()

    private(set) var isVisible = true

    private init() {
        isVisible = UIApplication.shared.applicationState != .background
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppForeground.shared.isVisible = false }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppForeground.shared.isVisible = true }
        }
    }
}
