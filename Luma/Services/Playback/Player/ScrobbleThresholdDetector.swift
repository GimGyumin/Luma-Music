// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Decides, once per track, when enough of it has been heard to scrobble.
///
/// A track qualifies when it lasts at least 30 seconds and the accumulated play time
/// reaches half its length, capped at four minutes (`min(240 s, duration / 2)`).
/// `check` reports the crossing only once; call `reset()` whenever the track changes.
nonisolated struct ScrobbleThresholdDetector: Sendable {
    /// Tracks shorter than this are never scrobbled.
    private static let shortestEligibleTrack: TimeInterval = 30
    /// No track needs more listening than this to qualify.
    private static let listeningCap: TimeInterval = 240

    private(set) var fired: Bool = false

    /// `true` on the first call that finds the threshold crossed, `false` on every other call.
    mutating func check(duration: TimeInterval, accumulated: TimeInterval) -> Bool {
        if fired || !Self.isMet(duration: duration, accumulated: accumulated) { return false }
        fired = true
        return true
    }

    mutating func reset() {
        fired = false
    }

    private static func isMet(duration: TimeInterval, accumulated: TimeInterval) -> Bool {
        guard duration >= shortestEligibleTrack else { return false }
        return accumulated >= min(listeningCap, duration / 2)
    }
}
