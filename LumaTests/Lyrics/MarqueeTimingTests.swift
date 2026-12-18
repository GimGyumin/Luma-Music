// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import CoreGraphics
import Testing
@testable import Luma

@Suite("Title marquee timing")
struct MarqueeTimingTests {
    private let timing = MarqueeTiming.nowPlaying

    @Test func scrollsOnlyWhenTheTitleOverflowsByMoreThanFourPoints() {
        #expect(!timing.shouldScroll(textWidth: 204, containerWidth: 200))
        #expect(timing.shouldScroll(textWidth: 204.5, containerWidth: 200))
        #expect(!timing.shouldScroll(textWidth: 120, containerWidth: 200))
    }

    @Test func aZeroWidthContainerNeverScrolls() {
        #expect(!timing.shouldScroll(textWidth: 300, containerWidth: 0))
    }

    @Test func aLapMovesTheCopyOntoTheOriginalAtAConstantRate() {
        #expect(timing.travel(textWidth: 300) == 332)
        // (300 + 32) / 30 ≈ 11.07 s, whatever the title length the speed is the same.
        #expect(abs(timing.scrollDuration(textWidth: 300) - 332.0 / 30.0) < 0.0001)
        #expect(abs(timing.scrollDuration(textWidth: 600) / 632 - timing.scrollDuration(textWidth: 300) / 332) < 0.0001)
    }

    @Test func aCoordinatedLapLastsAsLongAsTheLongestLine() {
        let own = timing.scrollDuration(textWidth: 300)
        #expect(timing.iterationDuration(textWidth: 300, groupMax: nil) == own)
        #expect(timing.iterationDuration(textWidth: 300, groupMax: own + 4) == own + 4)
        #expect(timing.iterationDuration(textWidth: 300, groupMax: own - 4) == own)
    }

    @Test func musicStyleDefaults() {
        #expect(timing.delay == 3 && timing.rate == 30 && timing.gap == 32)
        #expect(MarqueeTiming.nowPlaying.fade == 16)
        #expect(MarqueeTiming.miniPlayer.fade == 12)
    }
}
