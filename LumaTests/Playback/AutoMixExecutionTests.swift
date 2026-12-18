// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import Testing
import AudioStreaming
@testable import Luma

/// Every planner outcome maps to one audible style; a rejected overlap must
/// never silently become "no transition" (the previous AutoMix failure).
@Suite("AutoMix execution mapping")
struct AutoMixExecutionTests {
    private func analysis(bpm: Double, tonic: Int = 0, energyDB: Float = -20, vocal: Float? = nil,
                          lufs: Float? = nil) -> AutoMixAnalysis {
        let windows = 400
        var result = AutoMixAnalysis(
            duration: 200, analyzedSeconds: 200, sampleRate: 44_100,
            tempo: TempoEstimate(bpm: bpm, confidence: 1, beatPhaseSeconds: 0),
            downbeat: AutoMixDownbeat(phaseSeconds: 0, beatsPerBar: 4, confidence: 0.9),
            key: AutoMixKey(tonic: tonic, isMinor: false, confidence: 0.9),
            energyDB: [Float](repeating: energyDB, count: windows),
            vocalLikelihood: vocal.map { [Float](repeating: $0, count: windows) },
            sections: [])
        result.integratedLUFS = lufs
        return result
    }

    private func plan(_ outgoing: AutoMixAnalysis?, _ incoming: AutoMixAnalysis?, pair: Bool = false) -> AutoMixPlan {
        AutoMixPlanner.plan(AutoMixRequest(
            outgoing: outgoing, incoming: incoming, fadeDuration: 6, remaining: 8, trackDuration: 200,
            hasNext: true, repeatOne: false, autoMixEnabled: true, supportsOverlap: true, isLocal: true,
            isWireless: false, gaplessEnabled: true, isGaplessAlbumPair: pair))
    }

    private func execute(_ plan: AutoMixPlan) -> (style: AutoMixPlanner.Style, transition: PCMTransitionProbe?) {
        let result = AutoMixPlanner.execution(for: plan, trackDurations: [200, 200])
        return (result.style, result.transition.map { PCMTransitionProbe(duration: $0.duration,
            shorter: $0.allowsShorterOverlap, bass: $0.bassHandover) })
    }

    struct PCMTransitionProbe: Equatable { let duration: Double; let shorter: Bool; let bass: Bool }

    @Test func compatibleTempoAndKeyBlendOnTheBarWithABassHandover() throws {
        let result = execute(plan(analysis(bpm: 120), analysis(bpm: 121)))
        #expect(result.style == .phraseAligned)
        let transition = try #require(result.transition)
        #expect(transition.bass)
        #expect(!transition.shorter) // a beat-aligned start must not slip late
    }

    @Test func tempoMismatchBecomesAnAdaptiveCrossfadeNotACut() throws {
        let result = execute(plan(analysis(bpm: 90), analysis(bpm: 140)))
        #expect(result.style == .adaptiveCrossfade)
        let transition = try #require(result.transition)
        #expect(transition.duration >= CrossfadePlanner.minimumFadeDuration)
        #expect(transition.shorter)
        #expect(!transition.bass)
    }

    @Test func clashingKeysGetOnlyABriefBlend() throws {
        // C major (0) vs F♯ major (6): far apart on the Camelot wheel.
        let result = execute(plan(analysis(bpm: 120), analysis(bpm: 120, tonic: 6)))
        #expect(result.style == .adaptiveCrossfade)
        #expect(try #require(result.transition).duration <= AutoMixPlanner.shortBlendSeconds)
    }

    @Test func twoVocalsGetOnlyABriefBlend() throws {
        let result = execute(plan(analysis(bpm: 120, vocal: 0.9), analysis(bpm: 120, vocal: 0.9)))
        #expect(try #require(result.transition).duration <= AutoMixPlanner.shortBlendSeconds)
    }

    @Test func missingAnalysisIsADirectHandOver() {
        let result = execute(plan(nil, nil))
        #expect(result.style == .direct)
        #expect(result.transition == nil)
    }

    @Test func gaplessAlbumPairStaysGapless() {
        let result = execute(plan(analysis(bpm: 120), analysis(bpm: 120), pair: true))
        #expect(result.style == .gapless)
        #expect(result.transition == nil)
    }

    @Test func loudnessFromOneAnalyzerDoesNotVetoThePair() {
        // Previously rejected as "energy-missing" when only one side carried LUFS.
        let result = execute(plan(analysis(bpm: 120, lufs: -9), analysis(bpm: 121)))
        #expect(result.style == .phraseAligned)
    }
}
