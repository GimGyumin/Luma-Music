// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Synchronization

/// App-lifetime traces. These stay fixed per process and are never named after a song,
/// account or server. If diagnostics are disabled, `DiagnosticsCenter` returns the shared
/// disabled trace.
nonisolated enum DiagnosticsLifecycle {
    private struct Traces {
        var coldStart: PerformanceTrace?
        var homeReady: PerformanceTrace?
        var warmStart: PerformanceTrace?
    }

    private static let traces = Mutex(Traces())

    static func beginAppLaunch() {
        let center = DiagnosticsCenter.shared
        let cold = center.begin(.coldStart)
        let home = center.begin(.homeReady)
        let previous = traces.withLock { current in
            let previous = (current.coldStart, current.homeReady)
            current.coldStart = cold
            current.homeReady = home
            return previous
        }
        previous.0?.finish(.cancelled)
        previous.1?.finish(.cancelled)
    }

    /// First SwiftUI root is on screen. Finishing twice is a no-op.
    static func finishColdStart(result: DiagnosticsResult = .success) {
        let trace = traces.withLock { current in
            defer { current.coldStart = nil }
            return current.coldStart
        }
        trace?.finish(result)
    }

    /// The bootstrap gate opened: Home can issue the first catalog request.
    static func finishHomeReady(result: DiagnosticsResult = .success) {
        let trace = traces.withLock { current in
            defer { current.homeReady = nil }
            return current.homeReady
        }
        trace?.finish(result)
    }

    /// Returning from background is a different latency budget from a cold launch.
    static func beginWarmStart() {
        let trace = DiagnosticsCenter.shared.begin(.warmStart)
        let previous = traces.withLock { current in
            defer { current.warmStart = trace }
            return current.warmStart
        }
        previous?.finish(.cancelled)
    }

    static func finishWarmStart(result: DiagnosticsResult = .success) {
        let trace = traces.withLock { current in
            defer { current.warmStart = nil }
            return current.warmStart
        }
        trace?.finish(result)
    }

    /// Test seam. Production code never calls this.
    static func resetForTests() {
        let previous = traces.withLock { current in
            defer { current = Traces() }
            return current
        }
        previous.coldStart?.finish(.cancelled)
        previous.homeReady?.finish(.cancelled)
        previous.warmStart?.finish(.cancelled)
    }
}
