// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
import Foundation
@testable import Luma

@Suite("Mix analysis")
struct MixAnalysisTests {
    private let rate: Double = 44_100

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

    @Test func detectsTempoAcrossTheRange() throws {
        // 174 is the octave case: every second beat also fits 87 BPM.
        for expected in [90.0, 128.0, 174.0] {
            let onset = MixAnalysis.onsetEnvelope(samples: clicks(bpm: expected, seconds: 16), sampleRate: rate)
            let tempo = try #require(MixAnalysis.estimateTempo(onset: onset))
            #expect(abs(tempo.bpm - expected) < 2, "detected \(tempo.bpm) for \(expected)")
            #expect(tempo.isReliable)
        }
    }

    @Test func blockwiseOnsetsMatchTheWholeSignal() throws {
        // `TrackEnvelopeAnalyzer` decodes in 0.5 s buffers and used to normalise each buffer
        // separately. That made every quiet half-second as loud as a chorus and inserted a
        // 2 Hz pattern into the flux: the same 174 BPM click track measured 180 BPM with
        // full confidence through the block path. Per-hop flux must be independent of how
        // the samples were split for decoding.
        let samples = clicks(bpm: 174, seconds: 16)
        let whole = MixAnalysis.onsetEnvelope(samples: samples, sampleRate: rate)
        let blockFrames = Int(rate * 0.5)
        var previousLogEnergy: Double?
        var flux: [Float] = []
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + blockFrames)
            flux.append(contentsOf: MixAnalysis.rawOnsetEnvelope(
                samples: Array(samples[index..<end]),
                sampleRate: rate,
                previousLogEnergy: &previousLogEnergy
            ))
            index = end
        }
        let blocked = MixAnalysis.normalizedOnsets(flux)

        #expect(blocked.count == whole.count)
        var maximumDifference: Float = 0
        for i in 0..<min(whole.count, blocked.count) {
            maximumDifference = max(maximumDifference, abs(whole[i] - blocked[i]))
        }
        #expect(maximumDifference < 1e-5, "block-wise envelope diverged by \(maximumDifference)")

        let tempo = try #require(MixAnalysis.estimateTempo(onset: blocked))
        #expect(abs(tempo.bpm - 174) < 2, "block-wise path detected \(tempo.bpm)")
        #expect(tempo.isReliable)
    }

    @Test func silenceHasNoTempo() {
        let silence = [Float](repeating: 0, count: Int(rate * 10))
        #expect(MixAnalysis.estimateTempo(onset: MixAnalysis.onsetEnvelope(samples: silence, sampleRate: rate)) == nil)
    }

    @Test func noiseIsNotReportedAsReliable() throws {
        var generator = SystemRandomNumberGenerator()
        let noise = (0..<Int(rate * 10)).map { _ in Float.random(in: -0.2...0.2, using: &generator) }
        if let tempo = MixAnalysis.estimateTempo(onset: MixAnalysis.onsetEnvelope(samples: noise, sampleRate: rate)) {
            #expect(!tempo.isReliable)
        }
    }

    @Test func snapsFadeDurationToWholeBeats() {
        let tempo = TempoEstimate(bpm: 120, confidence: 0.9, beatPhaseSeconds: 0.1)
        #expect(abs(MixAnalysis.beatAlignedDuration(4.1, tempo: tempo, minimum: 0.5) - 4.0) < 0.0001)
        #expect(abs(MixAnalysis.beatAlignedDuration(4.6, tempo: tempo, minimum: 0.5) - 4.5) < 0.0001)
        #expect(MixAnalysis.beatAlignedDuration(3.0, tempo: nil, minimum: 0.5) == 3.0)
        let weak = TempoEstimate(bpm: 120, confidence: 0.1, beatPhaseSeconds: 0)
        #expect(MixAnalysis.beatAlignedDuration(4.1, tempo: weak, minimum: 0.5) == 4.1)
    }

    @Test func plannerReportsBeatAlignedFadeLength() {
        let plan = CrossfadePlanner.plan(CrossfadeRequest(
            fadeDuration: 4.1,
            remaining: 4.1,
            trackDuration: 200,
            hasNext: true,
            repeatOne: false,
            outgoingTempo: TempoEstimate(bpm: 120, confidence: 0.9, beatPhaseSeconds: 0)
        ))
        #expect(plan.kind == .fade)
        #expect(abs(plan.fadeOutDuration - 4.0) < 0.0001)
        #expect(plan.reason == "beat-aligned")
    }

    @Test func adaptiveBufferKeepsTheFloorWithoutMeasurements() {
        #expect(PlaybackBufferPolicy.adaptiveForwardBuffer(
            isLocal: true, isLimited: false, isWireless: false,
            measuredKbps: nil, requiredKbps: nil, stalls: 0
        ) == 0)
        #expect(PlaybackBufferPolicy.adaptiveForwardBuffer(
            isLocal: false, isLimited: false, isWireless: false,
            measuredKbps: nil, requiredKbps: nil, stalls: 0
        ) == 10)
    }

    @Test func adaptiveBufferGrowsOnlyWhenTheLinkIsTightOrStalling() {
        // 10 s floor on an unmetered local route. Under 1.15× headroom doubles it;
        // 1.15–2.5× takes the 1.5× step; above 2.5× keeps the floor.
        #expect(PlaybackBufferPolicy.adaptiveForwardBuffer(
            isLocal: false, isLimited: false, isWireless: false,
            measuredKbps: 352, requiredKbps: 320, stalls: 0
        ) == 20)
        #expect(PlaybackBufferPolicy.adaptiveForwardBuffer(
            isLocal: false, isLimited: false, isWireless: false,
            measuredKbps: 400, requiredKbps: 320, stalls: 0
        ) == 15)
        #expect(PlaybackBufferPolicy.adaptiveForwardBuffer(
            isLocal: false, isLimited: false, isWireless: false,
            measuredKbps: 2_000, requiredKbps: 320, stalls: 0
        ) == 10)
        #expect(PlaybackBufferPolicy.adaptiveForwardBuffer(
            isLocal: false, isLimited: false, isWireless: false,
            measuredKbps: 2_000, requiredKbps: 320, stalls: 1
        ) == 20)
    }

    @Test func adaptiveWirelessBufferStaysUnderTheCeiling() {
        // 20 s wireless floor, doubled on a stalling link, capped at 45 s.
        #expect(PlaybackBufferPolicy.adaptiveForwardBuffer(
            isLocal: false, isLimited: false, isWireless: true,
            measuredKbps: 300, requiredKbps: 320, stalls: 0
        ) == 40)
        #expect(PlaybackBufferPolicy.adaptiveForwardBuffer(
            isLocal: false, isLimited: true, isWireless: true,
            measuredKbps: 300, requiredKbps: 320, stalls: 3
        ) == 45)
    }
}
