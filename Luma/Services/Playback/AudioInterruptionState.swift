// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// What an audio-session interruption (a call, Siri, another app, a screenshot) means for playback.
///
/// iOS reports a screenshot as an ordinary interruption, usually without `.shouldResume`, and the
/// screenshot notification can arrive on either side of it. Hence the grace period before a pause.
nonisolated struct AudioInterruptionState: Sendable {
    /// How long after a screenshot an interruption still counts as caused by it.
    static let screenshotWindow: TimeInterval = 2
    /// Covers the worst-case lag of the screenshot notification on older devices.
    static let pauseGrace: Duration = .milliseconds(380)

    enum Beginning: Equatable {
        /// A screenshot: leave the engine running, since pausing it is what crackles.
        case keepRunning
        case pauseAfterGrace
    }

    enum Ending: Equatable {
        case resume
        /// `pausesNow` when the interruption ended before the grace period did.
        case stayPaused(pausesNow: Bool, routeLost: Bool)
    }

    private(set) var isActive = false
    /// Playback was cut off and may resume. Outlives `end`, until the caller has acted on the answer.
    private(set) var holdsPlayback = false
    /// The output went away (AirPods in their case). Never resume that on the built-in speaker.
    private(set) var isRouteLoss = false
    private(set) var isPaused = false
    private(set) var awaitsScreenshotResume = false
    private var screenshotAt: Date?

    mutating func begin(routeLost: Bool) {
        isActive = true
        isRouteLoss = routeLost
        // A lost output always pauses, even when a screenshot is still waiting for its end.
        if routeLost { awaitsScreenshotResume = false }
    }

    /// Call after `begin`, when something was playing or is still held from an earlier interruption.
    mutating func hold(now: Date = Date()) -> Beginning {
        holdsPlayback = true
        isPaused = false
        let recentScreenshot = screenshotAt.map { now.timeIntervalSince($0) < Self.screenshotWindow } ?? false
        guard awaitsScreenshotResume || recentScreenshot, !isRouteLoss else { return .pauseAfterGrace }
        awaitsScreenshotResume = true
        return .keepRunning
    }

    /// Returns true when the running interruption is this screenshot's, so a pending pause must go.
    mutating func noteScreenshot(now: Date = Date()) -> Bool {
        screenshotAt = now
        // A screenshot alone does not deactivate audio; there is nothing to resume then.
        guard isActive, holdsPlayback, !isRouteLoss else { return false }
        awaitsScreenshotResume = true
        return true
    }

    mutating func markPaused() { isPaused = true }

    /// Returns nil for an end without a beginning.
    mutating func end(shouldResume: Bool) -> Ending? {
        guard isActive else { return nil }
        let pausesNow = !isPaused
        let routeLost = isRouteLoss
        isActive = false
        isPaused = false
        isRouteLoss = false
        if routeLost {
            awaitsScreenshotResume = false
            screenshotAt = nil
            return .stayPaused(pausesNow: pausesNow, routeLost: true)
        }
        if awaitsScreenshotResume, holdsPlayback {
            // Resume here: waiting for the app to become active felt like seconds of silence.
            awaitsScreenshotResume = false
            screenshotAt = nil
            return .resume
        }
        // Calls, Siri and alarms ask for a resume. Other long-form media usually does not.
        if holdsPlayback, shouldResume { return .resume }
        return .stayPaused(pausesNow: pausesNow && holdsPlayback, routeLost: false)
    }

    mutating func releasePlayback() { holdsPlayback = false }

    mutating func dropScreenshotResume() { awaitsScreenshotResume = false }

    /// The listener paused. The interruption itself may still be running.
    mutating func listenerPaused() {
        holdsPlayback = false
        isPaused = false
        awaitsScreenshotResume = false
        screenshotAt = nil
    }

    mutating func reset() { self = AudioInterruptionState() }
}
