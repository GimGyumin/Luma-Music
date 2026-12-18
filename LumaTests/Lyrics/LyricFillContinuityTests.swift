// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import Testing
@testable import Luma

@Suite("TTML word fill continuity")
struct LyricFillContinuityTests {
    @Test func displayClockAdvancesBetweenScheduledSamplesAndStopsOnStall() {
        let policy = PerformanceBudget.make(thermalPressure: .nominal, isLowPowerMode: true,
            isAppActive: true, reduceMotion: false)
        let transportLimit = policy.lyricPositionPredictionLimitMs
        let frameLimit = policy.lyricFramePredictionLimitMs(karaokePlayback: false)
        // A word-timed TTML document can arrive with line-only server metadata.
        // Exercise the slower row ticker as well as the low-power transport clock.
        let rowTick = Int(policy.lyricsTickIntervalNs(karaokePlayback: false) / 1_000_000)
        let transportTick = Int(policy.playbackProgressInterval / .milliseconds(1))
        var anchor = 0, anchorAt = 0.0, previous = 0
        for ms in stride(from: 0, through: transportTick * 2, by: 10) {
            let host = Double(ms) / 1000
            if ms % rowTick == 0 {
                let media = ms / transportTick * transportTick
                let sample = LyricPresentationClock.time(sampleMs: media, sampledAt: Double(media) / 1000,
                    now: host, advancing: true, predictionLimitMs: transportLimit)
                let expected = LyricPresentationClock.time(sampleMs: anchor, sampledAt: anchorAt,
                    now: host, advancing: true, predictionLimitMs: frameLimit)
                anchor = LyricPresentationClock.reconcile(sampleMs: sample, expectedMs: expected, seeking: false)
                anchorAt = host
            }
            let frame = LyricPresentationClock.time(sampleMs: anchor, sampledAt: anchorAt, now: host,
                advancing: true, previousMs: previous, predictionLimitMs: frameLimit)
            #expect(abs(frame - ms) <= 3)
            if ms > 0 { #expect((7...13).contains(frame - previous)) }
            previous = frame
        }
        #expect(LyricPresentationClock.time(sampleMs: 0, sampledAt: 0, now: 10,
            advancing: true, predictionLimitMs: transportLimit) == transportLimit)
        #expect(LyricPresentationClock.time(sampleMs: 300, sampledAt: 0, now: 1,
            advancing: false, predictionLimitMs: transportLimit) == 300)
    }

    @Test @MainActor func overlappingLeadKeepsFillingItsLastSyllable() throws {
        let data = Data("""
        <tt xmlns="http://www.w3.org/ns/ttml"><body><div>
          <p begin="0" end="3"><span begin="0" end="1">아</span><span begin="1" end="3">름</span></p>
          <p begin="1.5" end="4"><span begin="1.5" end="4">다음</span></p>
        </div></body></tt>
        """.utf8)
        let rows = LyricDisplayBuilder.rows(from: try AppleLyricTTMLParser.parse(data: data))
        #expect(rows.count == 2)
        let first = try #require(rows.first)
        #expect(first.endMs == 1_500)
        var timeline = LyricLineTimeline(spans: rows.compactMap(\.soundingBounds))
        let token = try #require(first.words.last)
        func ink(at ms: Int) throws -> Int {
            let view = LyricWordKaraokeLine(words: [token], adjustedMs: ms, fontSize: 64, reduceMotion: true)
                .padding(12).background(.black)
            let image = try #require(ImageRenderer(content: view).cgImage)
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            return try pixels.withUnsafeMutableBytes { storage in
                let context = try #require(CGContext(data: storage.baseAddress, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return stride(from: 0, to: storage.count, by: 4).reduce(0) { $0 + Int(storage[$1]) }
            }
        }
        var previousInk = 0
        for ms in [1_500, 1_800, 2_100, 2_400, 2_700] {
            #expect(timeline.update(to: ms).sounding == [0, 1])
            let lit = try ink(at: ms)
            #expect(lit > previousInk)
            previousInk = lit
        }
        #expect(timeline.update(to: 3_000).sounding == [1])
        #expect(timeline.update(to: 2_000, seeking: true).sounding == [0, 1])
    }

    @Test func lateClockCatchesUpFasterThanAnEarlyOneIsPulledBack() {
        #expect(LyricPresentationClock.reconcile(sampleMs: 1080, expectedMs: 1000, seeking: false) == 1020)
        #expect(LyricPresentationClock.reconcile(sampleMs: 920, expectedMs: 1000, seeking: false) == 998)
        #expect(LyricPresentationClock.reconcile(sampleMs: 1001, expectedMs: 1000, seeking: false) == 1001)
    }

    @Test func agedTransportSampleKeepsItsOwnTimestamp() {
        let clock = LyricPresentationClock.self
        #expect(clock.sampledAt(positionMs: 500, samplePositionMs: 500, sampleTime: 10, now: 10.08) == 10)
        #expect(clock.sampledAt(positionMs: 700, samplePositionMs: 500, sampleTime: 10, now: 10.08) == 10.08)
        #expect(clock.sampledAt(positionMs: 500, samplePositionMs: 500, sampleTime: 10, now: 12) == 12)
    }
}
