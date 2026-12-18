// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
import Foundation
@testable import Luma

@Suite("Adaptive crossfade planning")
struct CrossfadePlannerTests {
    private func request(
        duration: Double = 5,
        remaining: Double = 4,
        trackDuration: Double = 200,
        hasNext: Bool = true,
        repeatOne: Bool = false,
        tail: [Float]? = nil,
        head: [Float]? = nil
    ) -> CrossfadeRequest {
        CrossfadeRequest(fadeDuration: duration, remaining: remaining, trackDuration: trackDuration,
                         hasNext: hasNext, repeatOne: repeatOne,
                         outgoingTailDB: tail, incomingHeadDB: head)
    }

    @Test func withoutAnalysisTheUsersDurationIsKept() {
        let plan = CrossfadePlanner.plan(request())
        #expect(plan.kind == .fade)
        #expect(plan.fadeOutDuration == 5)
        #expect(plan.startRemaining == 5)
        #expect(plan.reason == "default")
    }

    @Test func aQuietOutroStartsTheFadeEarlier() {
        // First 3 s of the analysed tail (six windows) is the body at -10 dBFS; the last 5 s is
        // an outro that has already fallen away to -40.
        var tail = Array(repeating: Float(-10), count: 6)
        tail += Array(repeating: Float(-12), count: 4)
        tail += Array(repeating: Float(-40), count: 22)
        // The click that reaches the plan once the tail is inside the adapted window.
        let plan = CrossfadePlanner.plan(request(remaining: 7.4, tail: tail))
        #expect(plan.kind == .fade)
        #expect(plan.reason == "quiet-tail")
        #expect(plan.fadeOutDuration == 7.5)
        #expect(plan.startRemaining == 7.5)
    }

    @Test func aLoudOutroKeepsTheUsersDuration() {
        let tail = Array(repeating: Float(-9), count: 32)
        let plan = CrossfadePlanner.plan(request(tail: tail))
        #expect(plan.reason == "default")
        #expect(plan.fadeOutDuration == 5)
    }

    @Test func aLoudTailIntoALoudStartBecomesABriefFade() {
        let tail = Array(repeating: Float(-6), count: 32)
        let head = Array(repeating: Float(-8), count: 32)
        let plan = CrossfadePlanner.plan(request(tail: tail, head: head))
        #expect(plan.kind == .hardCut)
        #expect(plan.isEnabled)
        #expect(plan.fadeOutDuration == CrossfadePlanner.minimumFadeDuration)
        #expect(plan.startRemaining == CrossfadePlanner.minimumFadeDuration)
        #expect(plan.reason == "hard-cut-segue")
    }

    @Test func aLoudTailIntoASoftStartStillFades() {
        let tail = Array(repeating: Float(-6), count: 32)
        let head = Array(repeating: Float(-45), count: 32)
        let plan = CrossfadePlanner.plan(request(tail: tail, head: head))
        #expect(plan.kind == .fade)
    }

    @Test func noTransitionIsPlannedWithoutANextTrack() {
        let plan = CrossfadePlanner.plan(request(hasNext: false))
        #expect(plan.kind == .disabled)
        #expect(plan.reason == "no-next")
    }

    @Test func repeatOneIsNeverFaded() {
        let plan = CrossfadePlanner.plan(request(repeatOne: true))
        #expect(plan.kind == .disabled)
        #expect(plan.reason == "repeat-one")
    }

    @Test func aShortTrackIsNotFaded() {
        let plan = CrossfadePlanner.plan(request(trackDuration: 9))
        #expect(plan.kind == .disabled)
        #expect(plan.reason == "short-track")
    }

    @Test func aVeryShortSettingIsNotAFade() {
        let plan = CrossfadePlanner.plan(request(duration: 0.2))
        #expect(plan.kind == .disabled)
        #expect(plan.reason == "duration-too-short")
    }

    @Test func theFadeNeverEatsMoreThanItsShareOfTheTrack() {
        // 12 s track, 5 s setting, quiet outro: 1.5x would be 7.5 s, but 40% of 12 s is 4.8 s.
        var tail = Array(repeating: Float(-10), count: 6)
        tail += Array(repeating: Float(-40), count: 26)
        let plan = CrossfadePlanner.plan(request(remaining: 6, trackDuration: 12, tail: tail))
        #expect(plan.kind == .fade)
        #expect(plan.fadeOutDuration <= 12 * CrossfadePlanner.maximumTrackShare + 0.0001)
    }

    @Test func windowMeansAndPeaksReadTheRightSegment() throws {
        let levels: [Float] = [-10, -20, -30, -40]
        #expect(try #require(CrossfadePlanner.meanLevel(levels, last: 1.0, windowSeconds: 0.5)) == -35)
        #expect(try #require(CrossfadePlanner.meanLevel(levels, first: 1.0, windowSeconds: 0.5)) == -15)
        #expect(try #require(CrossfadePlanner.peakLevel(levels, first: 1.0, windowSeconds: 0.5)) == -10)
    }
}
