// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

/// The scrobble rule: a track of at least 30 s counts once the listener has
/// accumulated half of it, but never needs more than 240 s. The detector
/// answers `true` a single time until it is reset.
@Suite("ScrobbleThresholdDetector")
struct ScrobbleThresholdTests {

    /// Runs one evaluation against a brand-new detector.
    private func firstCheck(duration: TimeInterval, accumulated: TimeInterval) -> Bool {
        var detector = ScrobbleThresholdDetector()
        return detector.check(duration: duration, accumulated: accumulated)
    }

    /// A detector that has already crossed the threshold of a 300 s track.
    private func detectorThatAlreadyFired() -> ScrobbleThresholdDetector {
        var detector = ScrobbleThresholdDetector()
        _ = detector.check(duration: 300, accumulated: 200)
        return detector
    }

    // MARK: - Crossing the threshold

    @Test("fires exactly at 0.5 × duration for short tracks (< 480 s)")
    func firesAtExactHalfShortTrack() {
        // half of 100 s is 50 s, well under the 240 s cap
        #expect(firstCheck(duration: 100, accumulated: 50))
    }

    @Test("fires exactly at 240 s for long tracks (> 480 s)")
    func firesAtCappedThresholdLongTrack() {
        // half of 600 s would be 300 s, so the 240 s cap applies
        #expect(firstCheck(duration: 600, accumulated: 240))
    }

    @Test("fires when accumulated exceeds threshold")
    func firesAboveThreshold() {
        // needed: 150 s of a 300 s track; 200 s is past it
        #expect(firstCheck(duration: 300, accumulated: 200))
    }

    // MARK: - Staying silent

    @Test("does not fire when duration is below 30 s regardless of accumulated time")
    func doesNotFireForSubThirtySecondTrack() {
        #expect(firstCheck(duration: 20, accumulated: 200) == false)
    }

    @Test("does not fire when accumulated is below 0.5 × duration")
    func doesNotFireBelowAccumulatedThreshold() {
        // needed: 150 s; only 100 s heard
        #expect(firstCheck(duration: 300, accumulated: 100) == false)
    }

    @Test("does not fire when accumulated is below threshold at duration boundary (30 s)")
    func doesNotFireAtDurationBoundaryWithInsufficientAccumulated() {
        // a 30 s track qualifies, but needs 15 s; only 10 s heard
        #expect(firstCheck(duration: 30, accumulated: 10) == false)
    }

    // MARK: - Single shot

    @Test("fired flag is false on fresh detector")
    func initiallyNotFired() {
        let untouched = ScrobbleThresholdDetector()
        #expect(untouched.fired == false)
    }

    @Test("fired flag becomes true after crossing threshold")
    func firedFlagSetAfterFiring() {
        #expect(detectorThatAlreadyFired().fired)
    }

    @Test("one-shot: returns true once then false on all subsequent calls")
    func oneShot() {
        var detector = ScrobbleThresholdDetector()
        let answers = [
            detector.check(duration: 300, accumulated: 200),
            detector.check(duration: 300, accumulated: 200),
            detector.check(duration: 300, accumulated: 300),
        ]
        #expect(answers == [true, false, false])
    }

    // MARK: - Reset

    @Test("reset clears fired flag and allows a second fire")
    func resetAllowsSecondFire() {
        var detector = detectorThatAlreadyFired()
        detector.reset()
        #expect(detector.fired == false)
        let firesAgain = detector.check(duration: 300, accumulated: 200)
        #expect(firesAgain)
    }

    @Test("reset on a fresh detector is a no-op")
    func resetOnFreshDetectorIsNoOp() {
        var detector = ScrobbleThresholdDetector()
        detector.reset()
        #expect(detector.fired == false)
        let firesAgain = detector.check(duration: 300, accumulated: 200)
        #expect(firesAgain)
    }
}
