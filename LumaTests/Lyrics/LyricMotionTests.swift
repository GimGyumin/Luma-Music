// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
// Independent implementation from docs/clean-room/LYRIC_MOTION_SPEC.md.

import Testing
import Foundation
@testable import Luma

private func approx(_ a: Double, _ b: Double, tolerance: Double = 1e-6) -> Bool {
    abs(a - b) <= tolerance
}

private func spans(_ pairs: [(Int, Int)]) -> [LyricLineTimeline.Span] {
    pairs.map { LyricLineTimeline.Span(start: $0.0, end: $0.1) }
}

// MARK: - LyricLineTimeline

@Suite("LyricLineTimeline")
struct LyricLineTimelineTests {

    @Test func overlappingSpansStayLitTogether() {
        var timeline = LyricLineTimeline(spans: spans([(0, 3000), (1000, 4000), (5000, 6000)]))
        #expect(timeline.gaps.isEmpty)

        var state = timeline.update(to: 500)
        #expect(state.lit == [0])
        #expect(state.sounding == [0])
        #expect(state.anchor == 0)

        state = timeline.update(to: 1500)
        #expect(state.lit == [0, 1])
        #expect(state.sounding == [0, 1])
        #expect(state.anchor == 0)

        // Line 0 ends; nothing new starts, so lit is unchanged.
        state = timeline.update(to: 3500)
        #expect(state.sounding == [1])
        #expect(state.lit == [0, 1])
        #expect(state.anchor == 0)

        state = timeline.update(to: 5200)
        #expect(state.sounding == [2])
        #expect(state.lit == [2])
        #expect(state.anchor == 2)
    }

    @Test func seekIntoOverlapIncludesEarlierCompanions() {
        var timeline = LyricLineTimeline(spans: spans([(0, 3000), (1000, 4000), (5000, 6000)]))
        var state = timeline.update(to: 2000, seeking: true)
        #expect(state.lit == [0, 1])
        #expect(state.sounding == [0, 1])
        #expect(state.anchor == 0)

        state = timeline.update(to: 3500, seeking: true)
        #expect(state.lit == [0, 1])
        #expect(state.sounding == [1])
        #expect(state.anchor == 0)
    }

    @Test func lineStaysLitAcrossShortPause() {
        var timeline = LyricLineTimeline(spans: spans([(0, 1000), (2000, 3000)]))
        timeline.update(to: 0)
        let pause = timeline.update(to: 1500)
        #expect(pause.sounding.isEmpty)
        #expect(pause.lit == [0])
        #expect(pause.anchor == 0)
        #expect(pause.gap == nil)
        #expect(!pause.showsGapIndicator)

        let next = timeline.update(to: 2100)
        #expect(next.lit == [1])
        #expect(next.anchor == 1)
    }

    @Test func introAndMidSongGaps() {
        var timeline = LyricLineTimeline(spans: spans([(6000, 8000), (14000, 16000), (16000, 17000)]))
        #expect(timeline.gaps == [
            LyricLineTimeline.Gap(start: 0, end: 6000, previousLine: -1),
            LyricLineTimeline.Gap(start: 8000, end: 14000, previousLine: 0),
        ])

        var state = timeline.update(to: 1000)
        #expect(state.lit.isEmpty)
        #expect(state.anchor == 0)
        #expect(state.gap?.previousLine == -1)
        #expect(state.showsGapIndicator)

        state = timeline.update(to: 6500)
        #expect(state.lit == [0])
        #expect(state.gap == nil)
        #expect(!state.showsGapIndicator)

        state = timeline.update(to: 9000)
        #expect(state.lit.isEmpty)
        #expect(state.anchor == 0)
        #expect(state.gap == LyricLineTimeline.Gap(start: 8000, end: 14000, previousLine: 0))
        #expect(state.showsGapIndicator)

        state = timeline.update(to: 14500)
        #expect(state.lit == [1])
        #expect(state.anchor == 1)
        #expect(state.gap == nil)
    }

    @Test func gapThresholdIsInclusive() {
        #expect(LyricLineTimeline(spans: spans([(0, 1000), (5999, 7000)])).gaps.isEmpty)
        #expect(LyricLineTimeline(spans: spans([(0, 1000), (6000, 7000)])).gaps == [
            LyricLineTimeline.Gap(start: 1000, end: 6000, previousLine: 0),
        ])
    }

    @Test func seekBackwardsRebuildsAndForwardContinues() {
        var timeline = LyricLineTimeline(spans: spans([(0, 1000), (1000, 2000), (2000, 3000)]))
        let first = timeline.update(to: 2500)
        #expect(first.lit == [2])

        // Time moving backwards is a jump even without the seeking flag.
        var state = timeline.update(to: 500)
        #expect(state.lit == [0])
        #expect(state.sounding == [0])
        #expect(state.anchor == 0)

        state = timeline.update(to: 1200)
        #expect(state.lit == [1])
        #expect(state.anchor == 1)

        state = timeline.update(to: 2500, seeking: true)
        #expect(state.lit == [2])
        #expect(state.anchor == 2)
    }

    @Test func forwardSkipOnlyLightsSpansThatStillSound() {
        var timeline = LyricLineTimeline(spans: spans([(0, 1000), (1000, 2000), (2000, 3000)]))
        timeline.update(to: 500)
        let state = timeline.update(to: 2500)
        #expect(state.lit == [2])
        #expect(state.sounding == [2])
    }

    @Test func zeroLengthSpansAreSkippedOnSeek() {
        var timeline = LyricLineTimeline(spans: spans([(0, 1000), (1000, 1000), (1000, 2000)]))
        let state = timeline.update(to: 1000, seeking: true)
        #expect(state.lit == [2])
        #expect(state.anchor == 2)
    }

    @Test func finishedClearsLitButKeepsAnchor() {
        var timeline = LyricLineTimeline(spans: spans([(0, 1000), (1000, 2000)]))
        timeline.update(to: 0)
        var state = timeline.update(to: 1500)
        #expect(!state.finished)
        #expect(state.lit == [1])

        state = timeline.update(to: 2000)
        #expect(state.finished)
        #expect(state.lit.isEmpty)
        #expect(state.sounding.isEmpty)
        #expect(state.anchor == 1)

        var fresh = LyricLineTimeline(spans: spans([(0, 1000), (1000, 2000)]))
        let seeked = fresh.update(to: 5000, seeking: true)
        #expect(seeked.finished)
        #expect(seeked.lit.isEmpty)
        #expect(seeked.time == 5000)
    }

    @Test func emptyTimelineIsNeverFinished() {
        var timeline = LyricLineTimeline(spans: [])
        let state = timeline.update(to: 10_000)
        #expect(!state.finished)
        #expect(state.lit.isEmpty)
        #expect(state.gap == nil)
    }
}

// MARK: - LyricGapDots

@Suite("LyricGapDots")
struct LyricGapDotsTests {

    @Test func restOutsideTheWindow() {
        // Non-intro lead-in.
        #expect(LyricGapDots.sample(elapsed: 200, duration: 10_000, isIntro: false) == .rest)
        // Visible window 2000 − 400 − 900 = 700 ms is too short.
        #expect(LyricGapDots.sample(elapsed: 1000, duration: 2000, isIntro: false) == .rest)
        #expect(LyricGapDots.sample(elapsed: 10_000, duration: 10_000, isIntro: true) == .rest)
        #expect(LyricGapDots.sample(elapsed: .nan, duration: 10_000, isIntro: true) == .rest)
        #expect(LyricGapDots.sample(elapsed: 100, duration: .infinity, isIntro: true) == .rest)
    }

    @Test func fadeInAndFill() {
        // Intro, duration 10 000: visible = 9100, thirds of 3033.33 ms.
        let fading = LyricGapDots.sample(elapsed: 175, duration: 10_000, isIntro: true)
        #expect(approx(fading.groupOpacity, 0.5))

        let filling = LyricGapDots.sample(elapsed: 2000, duration: 10_000, isIntro: true)
        #expect(filling.dotLevels.count == 3)
        let x = 2000.0 / (9100.0 / 3)
        let expected = 0.25 + 0.75 * (x * x * (3 - 2 * x))
        #expect(approx(filling.dotLevels[0], expected))
        #expect(approx(filling.dotLevels[1], 0.25))
        #expect(approx(filling.dotLevels[2], 0.25))
        #expect(approx(filling.groupOpacity, 1))
    }

    @Test func breathingFitsWholeCycles() {
        // P = 9100 / round(9100 / 3000) = 9100 / 3.
        let period = 9100.0 / 3
        let peak = LyricGapDots.sample(elapsed: period / 2, duration: 10_000, isIntro: true)
        #expect(approx(peak.groupScale, 1.10))
        let beforeFinale = LyricGapDots.sample(elapsed: 9099.999, duration: 10_000, isIntro: true)
        #expect(approx(beforeFinale.groupScale, 1, tolerance: 1e-6))
    }

    @Test func finalePulseThenRelease() {
        // Finale starts at t = 9100 and lasts 900 ms.
        let start = LyricGapDots.sample(elapsed: 9100, duration: 10_000, isIntro: true)
        #expect(start.dotLevels == [1, 1, 1])
        #expect(approx(start.groupScale, 1))

        let peak = LyricGapDots.sample(elapsed: 9100 + 540, duration: 10_000, isIntro: true)
        #expect(approx(peak.groupScale, 1.18))
        #expect(approx(peak.groupOpacity, 1))

        // f = 0.8 → fall = easeIn(0.5) = 0.125.
        let falling = LyricGapDots.sample(elapsed: 9100 + 720, duration: 10_000, isIntro: true)
        #expect(approx(falling.groupScale, 1.18 + (0.4 - 1.18) * 0.125))
        #expect(approx(falling.groupOpacity, 0.875))

        let end = LyricGapDots.sample(elapsed: 9999.999, duration: 10_000, isIntro: true)
        #expect(approx(end.groupScale, 0.4, tolerance: 1e-4))
        #expect(approx(end.groupOpacity, 0, tolerance: 1e-4))
    }

    @Test func noMotionKeepsScaleButAnimatesOpacity() {
        for elapsed in [1516.0, 5000, 9640, 9820] {
            let dots = LyricGapDots.sample(elapsed: elapsed, duration: 10_000, isIntro: true, allowsMotion: false)
            #expect(dots.groupScale == 1)
        }
        let falling = LyricGapDots.sample(elapsed: 9820, duration: 10_000, isIntro: true, allowsMotion: false)
        #expect(approx(falling.groupOpacity, 0.875))
        #expect(falling.dotLevels == [1, 1, 1])
    }
}

// MARK: - LyricScrollSpring

@Suite("LyricScrollSpring")
struct LyricScrollSpringTests {

    @Test func fixedCases() {
        let seek = LyricScrollSpring.parameters(seeking: true, lineIntervalMs: 300)
        #expect(seek.stiffness == 100 && seek.damping == 20)
        let gap = LyricScrollSpring.parameters(seeking: false, inGap: true, lineIntervalMs: 300)
        #expect(gap.stiffness == 100 && gap.damping == 20)
        let end = LyricScrollSpring.parameters(seeking: false, lineIntervalMs: 300, atEnd: true)
        #expect(end.stiffness == 150 && end.damping == 24)
        let missing = LyricScrollSpring.parameters(seeking: false, lineIntervalMs: nil)
        #expect(missing.stiffness == 100 && missing.damping == 20)
        let nan = LyricScrollSpring.parameters(seeking: false, lineIntervalMs: .nan)
        #expect(nan.stiffness == 100 && nan.damping == 20)
    }

    @Test func intervalEndpointsAndClamping() {
        let fast = LyricScrollSpring.parameters(seeking: false, lineIntervalMs: 150)
        #expect(approx(fast.stiffness, 240))
        #expect(approx(fast.damping, 1.9 * 240.0.squareRoot()))
        let faster = LyricScrollSpring.parameters(seeking: false, lineIntervalMs: 50)
        #expect(approx(faster.stiffness, 240))
        let slow = LyricScrollSpring.parameters(seeking: false, lineIntervalMs: 900)
        #expect(approx(slow.stiffness, 160))
        let slower = LyricScrollSpring.parameters(seeking: false, lineIntervalMs: 5000)
        #expect(approx(slower.stiffness, 160))
        // Midpoint: smoothstep(0.5) = 0.5 → 200.
        let mid = LyricScrollSpring.parameters(seeking: false, lineIntervalMs: 525)
        #expect(approx(mid.stiffness, 200))
    }

    @Test func stiffnessAndDampingFallAsLinesSlowDown() {
        var previous = LyricScrollSpring.parameters(seeking: false, lineIntervalMs: 150)
        for interval in stride(from: 175.0, through: 900, by: 25) {
            let current = LyricScrollSpring.parameters(seeking: false, lineIntervalMs: interval)
            #expect(current.stiffness < previous.stiffness)
            #expect(current.damping < previous.damping)
            // Slightly under-damped.
            #expect(current.damping < 2 * current.stiffness.squareRoot())
            previous = current
        }
    }
}

// MARK: - PlaybackJumpDetector

@Suite("PlaybackJumpDetector")
struct PlaybackJumpDetectorTests {

    @Test func firstSampleIsNeverAJump() {
        var detector = PlaybackJumpDetector()
        let jump = detector.isJump(mediaMs: 90_000, wallMs: 0, playing: true)
        #expect(!jump)
    }

    @Test func playingTolerance() {
        // Wall delta 1000 → expected 1000, tolerance 500.
        var detector = PlaybackJumpDetector()
        var jump = false
        _ = detector.isJump(mediaMs: 0, wallMs: 0, playing: true)
        jump = detector.isJump(mediaMs: 1000, wallMs: 1000, playing: true)
        #expect(!jump)
        jump = detector.isJump(mediaMs: 2500, wallMs: 2000, playing: true)   // 500 over: not > 500
        #expect(!jump)
        jump = detector.isJump(mediaMs: 4001, wallMs: 3000, playing: true)    // 501 over
        #expect(jump)

        // Small frame delta → tolerance floors at 200.
        detector.reset()
        _ = detector.isJump(mediaMs: 0, wallMs: 0, playing: true)
        jump = detector.isJump(mediaMs: 216, wallMs: 16, playing: true)      // 200 over
        #expect(!jump)
        jump = detector.isJump(mediaMs: 450, wallMs: 32, playing: true)       // 218 over
        #expect(jump)

        // Long wall gap is clamped to 1000.
        detector.reset()
        _ = detector.isJump(mediaMs: 0, wallMs: 0, playing: true)
        jump = detector.isJump(mediaMs: 5000, wallMs: 5000, playing: true)
        #expect(jump)
    }

    @Test func pausedTolerance() {
        var detector = PlaybackJumpDetector()
        var jump = false
        _ = detector.isJump(mediaMs: 0, wallMs: 0, playing: false)
        jump = detector.isJump(mediaMs: 200, wallMs: 1000, playing: false)
        #expect(!jump)
        jump = detector.isJump(mediaMs: 401, wallMs: 2000, playing: false)
        #expect(jump)
    }

    @Test func backwardsIsAJump() {
        var detector = PlaybackJumpDetector()
        _ = detector.isJump(mediaMs: 10_000, wallMs: 0, playing: true)
        let jump = detector.isJump(mediaMs: 9_990, wallMs: 16, playing: true)
        #expect(jump)
    }

    @Test func nonFiniteResets() {
        var detector = PlaybackJumpDetector()
        var jump = false
        _ = detector.isJump(mediaMs: 0, wallMs: 0, playing: true)
        jump = detector.isJump(mediaMs: .nan, wallMs: 16, playing: true)
        #expect(!jump)
        // First sample after the implicit reset.
        jump = detector.isJump(mediaMs: 60_000, wallMs: 32, playing: true)
        #expect(!jump)
    }
}

// MARK: - LyricGlyphMotion

@Suite("LyricGlyphMotion")
struct LyricGlyphMotionTests {

    private func sample(
        time: Double,
        start: Double = 0,
        end: Double = 1500,
        index: Int = 0,
        count: Int = 1,
        emphasized: Bool = true,
        last: Bool = false,
        background: Bool = false,
        motion: Bool = true
    ) -> LyricGlyphMotion {
        LyricGlyphMotion.sample(
            time: time, start: start, end: end, fontSize: 100,
            glyphIndex: index, glyphCount: count, emphasized: emphasized, isLastWord: last,
            isBackgroundVocal: background, allowsMotion: motion
        )
    }

    @Test func cjkDetection() {
        #expect(LyricGlyphMotion.containsCJK("愛"))
        #expect(LyricGlyphMotion.containsCJK("한"))
        #expect(LyricGlyphMotion.containsCJK("ひ"))
        #expect(LyricGlyphMotion.containsCJK("カ"))
        #expect(LyricGlyphMotion.containsCJK("\u{3400}"))
        #expect(LyricGlyphMotion.containsCJK("love 愛"))
        #expect(!LyricGlyphMotion.containsCJK("love"))
        #expect(!LyricGlyphMotion.containsCJK(""))
    }

    @Test func emphasisEligibility() {
        #expect(LyricGlyphMotion.qualifiesForEmphasis(text: "hello", duration: 1100))
        #expect(!LyricGlyphMotion.qualifiesForEmphasis(text: "hello", duration: 1099))
        #expect(!LyricGlyphMotion.qualifiesForEmphasis(text: "a", duration: 2000))
        #expect(LyricGlyphMotion.qualifiesForEmphasis(text: "abcdefgh", duration: 2000))
        #expect(!LyricGlyphMotion.qualifiesForEmphasis(text: "abcdefghi", duration: 2000))
        #expect(LyricGlyphMotion.qualifiesForEmphasis(text: " hi ", duration: 2000))
        #expect(LyricGlyphMotion.qualifiesForEmphasis(text: "夢", duration: 1200))
        #expect(!LyricGlyphMotion.qualifiesForEmphasis(text: "hello", duration: .nan))
    }

    @Test func baseLift() {
        let half = sample(time: 500, end: 1000, emphasized: false)
        #expect(approx(half.lift, 6 * 0.875))
        #expect(half.scale == 1)
        #expect(approx(sample(time: 1000, end: 1000, emphasized: false).lift, 6))
        #expect(approx(sample(time: 5000, end: 1000, emphasized: false).lift, 6))
        #expect(approx(sample(time: 1000, end: 1000, emphasized: false, background: true).lift, 9))
        // Short words rise over at least 800 ms: t/span = 200/800.
        let short = sample(time: 200, end: 100, emphasized: false)
        #expect(approx(short.lift, 6 * (1 - pow(0.75, 3))))
    }

    @Test func restWithoutMotionOrFiniteInput() {
        #expect(sample(time: 750, motion: false) == .rest)
        #expect(sample(time: .nan) == .rest)
        #expect(sample(time: 750, end: .infinity) == .rest)
    }

    @Test func emphasisAtEnvelopePeak() {
        // eSpan 1500 → a = 0.5, L = 1500, peak at p = 0.5 (t = 750).
        let peak = sample(time: 750)
        #expect(approx(peak.scale, 1.04))
        #expect(approx(peak.shiftX, -0.625))
        #expect(approx(peak.lift, 6 * 0.875 + 1))
        let glow = 0.4 * (1500.0 / 2500).squareRoot()
        #expect(approx(peak.glow, glow))
        #expect(approx(peak.glowRadius, min(0.28, glow * 0.35) * 100))
    }

    @Test func emphasisIsZeroAtEnvelopeEnds() {
        let atStart = sample(time: 0)
        #expect(atStart.scale == 1)
        #expect(atStart.glow == 0)
        #expect(atStart.shiftX == 0)
        let atEnd = sample(time: 1500)
        #expect(atEnd.scale == 1)
        #expect(atEnd.glow == 0)
        #expect(atEnd.glowRadius == 0)
        #expect(approx(atEnd.lift, 6))
    }

    @Test func lastWordAndGlyphStagger() {
        // Last word: a = 0.5 × 1.35 = 0.675, L = 1725, peak at 862.5.
        let last = sample(time: 862.5, last: true)
        #expect(approx(last.scale, 1 + 0.08 * 0.675))

        // Glyph 3 of 4: delay = 0.35 × 1500 × 3/4 = 393.75; peak at 1143.75.
        let staggered = sample(time: 1143.75, index: 3, count: 4)
        #expect(approx(staggered.scale, 1.04))
        #expect(approx(staggered.shiftX, 1.25))
    }

    @Test func restTimeSettlesEverySample() {
        #expect(LyricGlyphMotion.restTime(start: 0, end: 1000) == 3300)
        #expect(LyricGlyphMotion.restTime(start: 0, end: 3000) == 3000 + 4500 + 800)
        let rest = LyricGlyphMotion.restTime(start: 0, end: 1000)
        for index in 0..<4 {
            let atRest = sample(time: rest, end: 1000, index: index, count: 4, last: true)
            let later = sample(time: rest + 100_000, end: 1000, index: index, count: 4, last: true)
            #expect(atRest == later)
        }
    }
}

// MARK: - LyricWipeEdge

@Suite("LyricWipeEdge")
struct LyricWipeEdgeTests {

    @Test func linearSweepClampedToFeather() {
        #expect(LyricWipeEdge.position(time: 500, start: 0, end: 1000, width: 200, feather: 10) == 100)
        #expect(LyricWipeEdge.position(time: -100, start: 0, end: 1000, width: 200, feather: 10) == -10)
        #expect(LyricWipeEdge.position(time: 2000, start: 0, end: 1000, width: 200, feather: 10) == 210)
        #expect(approx(LyricWipeEdge.position(time: 1005, start: 0, end: 1000, width: 200, feather: 10), 201))
        // Zero-length word divides by 1 ms.
        #expect(LyricWipeEdge.position(time: 0.5, start: 0, end: 0, width: 200, feather: 10) == 100)
    }
}

// MARK: - LyricTokenizer

@Suite("LyricTokenizer")
struct LyricTokenizerTests {
    typealias Word = LyricTokenizer.TimedWord

    @Test func latinSyllablesFormOneGroup() {
        let tokens = LyricTokenizer.tokenize([
            Word(text: "lo", start: 0, end: 600),
            Word(text: "ve", start: 600, end: 1300),
        ])
        #expect(tokens.map(\.word.text) == ["lo", "ve"])
        #expect(tokens.map(\.group) == [0, 0])
        #expect(tokens.allSatisfy { $0.groupStart == 0 && $0.groupEnd == 1300 })
        // Neither syllable qualifies alone, the whole word does (4 chars, 1300 ms).
        #expect(tokens.allSatisfy { $0.emphasized })
        #expect(tokens.allSatisfy { $0.isLastWord })
    }

    @Test func whitespaceSplitsGroups() {
        let tokens = LyricTokenizer.tokenize([
            Word(text: "Hello ", start: 0, end: 1000),
            Word(text: "world", start: 1000, end: 2000),
        ])
        #expect(tokens.map(\.word.text) == ["Hello", " ", "world"])
        #expect(tokens.map(\.group) == [0, 1, 2])
        #expect(tokens[1].word.start == 1000 && tokens[1].word.end == 1000)
        #expect(tokens.map(\.isLastWord) == [false, false, true])
        #expect(tokens.allSatisfy { !$0.emphasized })
    }

    @Test func timeIsSpreadOverVisibleCharacters() {
        let tokens = LyricTokenizer.tokenize([Word(text: "Hi you", start: 0, end: 2500)])
        #expect(tokens.map(\.word) == [
            Word(text: "Hi", start: 0, end: 1000),
            Word(text: " ", start: 1000, end: 1000),
            Word(text: "you", start: 1000, end: 2500),
        ])
        #expect(tokens.map(\.emphasized) == [false, false, true])
        #expect(tokens.map(\.isLastWord) == [false, false, true])
    }

    @Test func cjkSplitsPerCharacter() {
        let tokens = LyricTokenizer.tokenize([Word(text: "愛してる", start: 0, end: 2000)])
        #expect(tokens.map(\.word.text) == ["愛", "し", "て", "る"])
        #expect(tokens.map(\.group) == [0, 1, 2, 3])
        #expect(tokens.map(\.groupStart) == [0, 500, 1000, 1500])
        #expect(tokens.map(\.groupEnd) == [500, 1000, 1500, 2000])
        #expect(tokens.map(\.isLastWord) == [false, false, false, true])
        #expect(tokens.allSatisfy { !$0.emphasized })

        let long = LyricTokenizer.tokenize([Word(text: "夢", start: 0, end: 1200)])
        #expect(long.count == 1)
        #expect(long[0].emphasized)
        #expect(long[0].isLastWord)
    }

    @Test func trailingWhitespaceIsNotTheLastWord() {
        let tokens = LyricTokenizer.tokenize([
            Word(text: "a", start: 0, end: 100),
            Word(text: " ", start: 100, end: 200),
        ])
        #expect(tokens.map(\.group) == [0, 1])
        #expect(tokens.map(\.isLastWord) == [true, false])
    }

    @Test func emptyInput() {
        #expect(LyricTokenizer.tokenize([]).isEmpty)
    }
}
