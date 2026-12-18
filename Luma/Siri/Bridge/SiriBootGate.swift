// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Coordinates Siri cold starts.
///
/// App Intents may run before `AppContainer` has finished loading the persisted
/// server (a Siri launch can wake the process and run `perform()` while the
/// boot task is still mid-flight). The catalog waits here so a request made the
/// instant the app launches still sees the active server instead of an empty
/// result, while the timeout guarantees a cold start never deadlocks.
@MainActor
enum SiriBootGate {
    private static let readiness = BootReadiness()

    static func markReady() {
        readiness.markReady()
    }

    static func reset() {
        readiness.reset()
    }

    static func waitUntilReady(timeout: Duration = .seconds(10)) async {
        await readiness.wait(timeout: timeout)
    }
}
