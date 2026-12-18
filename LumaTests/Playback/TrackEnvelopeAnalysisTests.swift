// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
import Foundation
import AVFoundation
@testable import Luma

@Suite("Track loudness envelope")
struct TrackEnvelopeAnalysisTests {
    private let rate: Double = 44_100

    private func tone(amplitude: Float, seconds: Double, sampleRate: Double) -> [Float] {
        Array(repeating: amplitude, count: Int(seconds * sampleRate))
    }

    @Test func constantHalfScaleToneIsMinusSixDBFS() {
        // RMS of +-0.5 is 0.5, and 10·log10(0.25) = -6.02 dBFS.
        let levels = TrackEnvelopeAnalyzer.levelsDB(
            samples: tone(amplitude: 0.5, seconds: 1, sampleRate: rate), sampleRate: rate
        )
        #expect(levels.count == 2) // two 0.5 s windows
        for level in levels {
            #expect(abs(level - (-6.0206)) < 0.01)
        }
    }

    @Test func silenceSitsOnTheFloor() {
        let levels = TrackEnvelopeAnalyzer.levelsDB(
            samples: tone(amplitude: 0, seconds: 1, sampleRate: rate), sampleRate: rate
        )
        #expect(levels.count == 2)
        #expect(levels.allSatisfy { $0 == TrackEnvelopeAnalyzer.floorDB })
    }

    @Test func aFinalPartialWindowIsStillMeasured() {
        let levels = TrackEnvelopeAnalyzer.levelsDB(
            samples: tone(amplitude: 1, seconds: 0.25, sampleRate: rate), sampleRate: rate
        )
        #expect(levels.count == 1)
        #expect(abs(levels[0]) < 0.01) // full scale is 0 dBFS
    }

    @Test func aDecayingTailIsMeasuredWindowByWindow() {
        var samples = tone(amplitude: 1, seconds: 1, sampleRate: rate)
        samples += tone(amplitude: 0.1, seconds: 1, sampleRate: rate)
        let levels = TrackEnvelopeAnalyzer.levelsDB(samples: samples, sampleRate: rate)
        #expect(levels.count == 4)
        #expect(abs(levels[0]) < 0.01)
        #expect(abs(levels[2] - (-20)) < 0.01) // 10·log10(0.01) = -20 dBFS
    }

    /// A metronome: 4 ms 2 kHz bursts every beat.
    private func clicks(bpm: Double, seconds: Double) -> [Float] {
        var samples = [Float](repeating: 0, count: Int(seconds * rate))
        let interval = 60 / bpm
        var time = 0.0
        while time < seconds {
            let start = Int(time * rate)
            let length = Int(0.004 * rate)
            for offset in 0..<length where start + offset < samples.count {
                samples[start + offset] = Float(sin(2 * Double.pi * 2_000 * Double(offset) / rate)) * 0.8
            }
            time += interval
        }
        return samples
    }

    @Test func blockReadsKeepTheMeasuredTempoOnTheGrid() throws {
        // AVAudioFile returns fewer frames than a 0.5 s request (21 504 of 22 050 here).
        // A per-block hop grid dropped that remainder and measured this 174 BPM file as
        // 180 BPM at full confidence, which made CrossfadePlanner snap to the wrong grid.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-tempo-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        try writeFixture(clicks(bpm: 174, seconds: 16), to: url, format: format)

        let envelope = try TrackEnvelopeAnalyzer.analyze(url: url)
        let tempo = try #require(envelope.tempo)
        #expect(abs(tempo.bpm - 174) < 2, "measured \(tempo.bpm)")
        #expect(tempo.isReliable)
    }

    @Test func theTailWindowsEndAtTheEndOfTheTrack() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-envelope-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }

        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        var samples = tone(amplitude: 1, seconds: 2, sampleRate: rate)
        samples += tone(amplitude: 0.1, seconds: 2, sampleRate: rate)
        try writeFixture(samples, to: url, format: format)

        let envelope = try TrackEnvelopeAnalyzer.analyze(url: url)
        #expect(abs(envelope.analyzedDuration - 4) < 0.05)
        let lastWindow = try #require(envelope.tailDB.last)
        #expect(abs(lastWindow - (-20)) < 0.5)
        let firstWindow = try #require(envelope.headDB.first)
        #expect(abs(firstWindow) < 0.5)
    }

    /// Writes through a file handle that is released before the caller reads the URL back.
    private func writeFixture(_ samples: [Float], to url: URL, format: AVAudioFormat) throws {
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let chunk = 4096
        var index = 0
        while index < samples.count {
            let count = min(chunk, samples.count - index)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
            buffer.frameLength = AVAudioFrameCount(count)
            if let channel = buffer.floatChannelData?[0] {
                for offset in 0..<count { channel[offset] = samples[index + offset] }
            }
            try file.write(from: buffer)
            index += count
        }
    }
}
