// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation
import Foundation
import Testing
@testable import Luma

@Suite("AutoMix full-track analysis")
struct AutoMixAnalysisTests {
    private let rate: Double = 44_100

    private func writeCAF(_ samples: [Float], to url: URL) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format,
                                                   frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData?[0].update(from: source.baseAddress!, count: source.count)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    /// A metronome with a low accent every fourth beat.
    private func clickTrack(bpm: Double, seconds: Double) -> [Float] {
        var samples = [Float](repeating: 0, count: Int(seconds * rate))
        let interval = 60 / bpm
        var time = 0.0
        var beat = 0
        while time < seconds {
            let start = Int(time * rate)
            let length = Int(0.006 * rate)
            let downbeat = beat % 4 == 0
            let frequency = downbeat ? 60.0 : 2_000.0
            let amplitude: Float = downbeat ? 0.9 : 0.5
            for offset in 0..<length where start + offset < samples.count {
                samples[start + offset] += Float(sin(2 * Double.pi * frequency
                    * Double(offset) / rate)) * amplitude
            }
            time += interval
            beat += 1
        }
        return samples
    }

    private func chord(_ notes: [(Double, Float)], seconds: Double) -> [Float] {
        var samples = [Float](repeating: 0, count: Int(seconds * rate))
        for (frequency, amplitude) in notes {
            for index in samples.indices {
                let attack = min(1, Double(index) / (rate * 0.02))
                let release = min(1, Double(samples.count - index) / (rate * 0.02))
                samples[index] += Float(sin(2 * Double.pi * frequency * Double(index) / rate))
                    * amplitude * Float(attack * release)
            }
        }
        return samples
    }

    private func withFile<T>(_ samples: [Float], _ body: (URL) throws -> T) throws -> T {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-automix-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeCAF(samples, to: url)
        return try body(url)
    }

    @Test func clickTrackHasTempoAndDownbeat() throws {
        try withFile(clickTrack(bpm: 120, seconds: 12)) { url in
            let analysis = try AutoMixAnalyzer.analyze(url: url)
            let tempo = try #require(analysis.tempo)
            #expect(abs(tempo.bpm - 120) < 2, "measured \(tempo.bpm)")
            #expect(tempo.isReliable)
            #expect(analysis.analyzedSeconds > 11)
            #expect(analysis.energyDB.count >= 20)
            let downbeat = try #require(analysis.downbeat)
            #expect(downbeat.beatsPerBar == 4)
            #expect(downbeat.confidence > 0.1)
            let phase = downbeat.phaseSeconds
            #expect(phase < 0.15 || phase > 1.8, "phase \(phase)")
            // A click track has no harmony; a key label here would be fabricated.
            #expect(analysis.key == nil)
        }
    }

    @Test func beatGridFollowsTempoDriftFromDecoderPCM() throws {
        let sampleRate = 11_025.0
        var audio = [Float](repeating: 0, count: Int(18 * sampleRate))
        var time = 0.15
        var expected: [Double] = []
        while time < 17.5 {
            expected.append(time)
            let start = Int(time * sampleRate)
            let frequency: Double = expected.count % 3 == 1 ? 75 : 1_700
            for index in 0..<Int(sampleRate * 0.009) {
                audio[start + index] = Float(sin(2 * .pi * frequency * Double(index) / sampleRate)) * 0.7
            }
            time += 0.475 + time * 0.003
        }
        let analysis = try AutoMixAnalyzer.analyze(samples: audio, sampleRate: sampleRate)
        let beats = try #require(analysis.beatGrid)
        let gridHits = expected.count { target in beats.contains { abs($0 - target) < 0.055 } }
        #expect(gridHits >= expected.count * 9 / 10)
        let bars = try #require(analysis.barGrid)
        #expect(analysis.downbeat?.beatsPerBar == 3)
        #expect(bars.count >= 9)
        #expect(bars.allSatisfy { bar in
            stride(from: 0, to: expected.count, by: 3).contains { abs(expected[$0] - bar) < 0.06 }
        })
    }

    @Test func decodedRhythmProducesAnAdaptivePlanOnTheSourceTimeline() throws {
        let sampleRate = 11_025.0
        func pulses(first: Double) -> [Float] {
            var samples = [Float](repeating: 0, count: Int(12 * sampleRate))
            for beat in 0..<24 {
                let frame = Int((first + Double(beat) * 0.5) * sampleRate)
                let length = Int(0.018 * sampleRate)
                for offset in 0..<length {
                    let time = Double(offset) / sampleRate
                    let envelope = sin(.pi * Double(offset) / Double(length))
                    samples[frame + offset] = Float(0.5 * envelope * sin(2 * .pi * 150 * time))
                }
            }
            return samples
        }
        let outgoing = try AutoMixAnalyzer.analyze(samples: pulses(first: 0.18), sampleRate: sampleRate)
        let incoming = try AutoMixAnalyzer.analyze(samples: pulses(first: 0.06), sampleRate: sampleRate)
        let plan = AutoMixPlanner.plan(AutoMixRequest(outgoing: outgoing, incoming: incoming,
            fadeDuration: 6, remaining: 8, trackDuration: 120, hasNext: true, repeatOne: false,
            autoMixEnabled: true, supportsOverlap: true, isLocal: false, isWireless: false,
            gaplessEnabled: true, isGaplessAlbumPair: false, outgoingWindowStart: 108))
        #expect(plan.isOverlap, "\(plan.reason)")
        #expect(["overlap-beat", "overlap-downbeat"].contains(plan.reason))
        #expect(abs(plan.overlapDuration - 6) > 0.07)
        let grid = plan.reason == "overlap-downbeat" ? incoming.barGrid : incoming.beatGrid
        let incomingFirst = try #require(grid?.first)
        let aligned = 12 - plan.overlapDuration + incomingFirst - plan.incomingStart
        #expect(outgoing.beatGrid?.contains { abs($0 - aligned) < 0.012 } == true)
    }

    @Test func majorAndMinorChordsProduceTheirKeys() throws {
        try withFile(chord([(130.81, 0.5), (261.63, 0.25), (329.63, 0.2), (392.00, 0.2)],
                           seconds: 6)) { url in
            let analysis = try AutoMixAnalyzer.analyze(url: url)
            #expect(analysis.key?.name == "C major", "got \(analysis.key?.name ?? "nil")")
            #expect(analysis.key?.camelot == "8B")
        }
        try withFile(chord([(110.0, 0.5), (220.0, 0.25), (261.63, 0.2), (329.63, 0.2)],
                           seconds: 6)) { url in
            let analysis = try AutoMixAnalyzer.analyze(url: url)
            #expect(analysis.key?.name == "A minor", "got \(analysis.key?.name ?? "nil")")
            #expect(analysis.key?.camelot == "8A")
        }
    }

    @Test func quietHeadAndTailBecomeIntroAndOutro() throws {
        let quiet = [Float](repeating: 0, count: Int(rate * 2))
        var loud = [Float](repeating: 0, count: Int(rate * 4))
        for index in loud.indices {
            loud[index] = 0.6 * Float(sin(2 * Double.pi * 440 * Double(index) / rate))
        }
        try withFile(quiet + loud + quiet) { url in
            let analysis = try AutoMixAnalyzer.analyze(url: url)
            #expect(analysis.sections.contains { $0.kind == .intro })
            #expect(analysis.sections.contains { $0.kind == .outro })
            let head = try #require(analysis.headEnergyDB(seconds: 1.5))
            let peak = try #require(analysis.energyDB.max())
            #expect(head < peak - 6)
        }
    }

    @Test func silenceOccupyingMostOfTheFileDoesNotSetItsMusicalLevel() throws {
        let sampleRate = 11_025.0
        let silence = [Float](repeating: 0, count: Int(sampleRate * 4))
        let tone = (0..<Int(sampleRate * 2)).map { Float(0.4 * sin(2 * .pi * 220 * Double($0) / sampleRate)) }
        let analysis = try AutoMixAnalyzer.analyze(samples: silence + tone + silence, sampleRate: sampleRate)
        #expect(analysis.sections.map(\.kind) == [.intro, .main, .outro])
        #expect(analysis.sections.first?.end == 4)
        #expect(analysis.sections.last?.start == 6)
    }

    @Test func camelotDistanceUsesTheWheel() {
        let cMajor = AutoMixKey(tonic: 0, isMinor: false, confidence: 0.9)
        let aMinor = AutoMixKey(tonic: 9, isMinor: true, confidence: 0.9)
        let gMajor = AutoMixKey(tonic: 7, isMinor: false, confidence: 0.9)
        #expect(cMajor.camelot == "8B")
        #expect(aMinor.camelot == "8A")
        #expect(gMajor.camelot == "9B")
        #expect(AutoMixKey.camelotDistance(cMajor, aMinor) == 1)
        #expect(AutoMixKey.camelotDistance(cMajor, gMajor) == 1)
        #expect(AutoMixKey.camelotDistance(cMajor, cMajor) == 0)
        // Across major and minor the wheel distance still counts, so a clash is rejected.
        let eFlatMinor = AutoMixKey(tonic: 3, isMinor: true, confidence: 0.9)
        #expect(AutoMixKey.camelotDistance(cMajor, eFlatMinor) == 7)
        #expect(AutoMixPlanner.analysisBudget(remaining: 200) == 188)
        #expect(AutoMixPlanner.analysisBudget(remaining: 8) == 1)
        #expect(AutoMixPlanner.analysisBudget(remaining: 0) == nil)
        #expect(AutoMixPlanner.analysisBudget(remaining: .nan) == nil)
        #expect(AutoMixKey.camelotDistance(
            AutoMixKey(tonic: 0, isMinor: false, confidence: 0.1), gMajor
        ) == nil)
    }
}
