// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Coordinates cold-start network so Home can claim the server first.
/// Discover / Library / session restore wait here instead of stampeding `getAlbumList2`.
@MainActor
enum AppBootGate {
    private static let readiness = BootReadiness()

    static func markHomeReady() {
        DiagnosticsLifecycle.finishHomeReady()
        readiness.markReady()
    }

    /// Resets between tests / server switches. Parked waiters time out on their own.
    static func reset() {
        readiness.reset()
    }

    /// Waits until Home marks ready. Timeout is a safety valve (no-server / stuck Home);
    /// keep it above the Subsonic request timeout so waiters don't stampede mid-fetch.
    static func waitForHome(timeout: Duration = .seconds(45)) async {
        await readiness.wait(timeout: timeout)
    }
}
