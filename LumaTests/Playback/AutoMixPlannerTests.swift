// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("AutoMix transition planner")
struct AutoMixPlannerTests {
    private func analysis(
        bpm: Double,
        key: AutoMixKey? = AutoMixKey(tonic: 0, isMinor: false, confidence: 0.9),
        energyDB: Float = -20,
        vocal: Float? = nil,
        vocalCurve: ((_ frame: Int, _ frames: Int) -> Float)? = nil,
        downbeatConfidence: Double = 0.9,
        analyzeSeconds: Double = 200
    ) -> AutoMixAnalysis {
        let windows = max(1, Int(analyzeSeconds / 0.5))
        let energy = [Float](repeating: energyDB, count: windows)
        let vocalValues = vocalCurve.map { curve in (0..<windows).map { curve($0, windows) } }
            ?? vocal.map { value in [Float](repeating: value, count: windows) }
        return AutoMixAnalysis(
            duration: analyzeSeconds,
            analyzedSeconds: analyzeSeconds,
            sampleRate: 44_100,
            tempo: TempoEstimate(bpm: bpm, confidence: 1, beatPhaseSeconds: 0),
            downbeat: AutoMixDownbeat(phaseSeconds: 0, beatsPerBar: 4, confidence: downbeatConfidence),
            key: key,
            energyDB: energy,
            vocalLikelihood: vocalValues,
            sections: []
        )
    }

    private func request(
        outgoing: AutoMixAnalysis? = nil,
        incoming: AutoMixAnalysis? = nil,
        fade: Double = 8,
        remaining: Double = 8,
        autoMix: Bool = true,
        gapless: Bool = false,
        pair: Bool = false,
        wired: Bool = true,
        local: Bool = true,
        trackDuration: Double? = nil,
        windowStart: Double? = nil
    ) -> AutoMixRequest {
        AutoMixRequest(
            outgoing: outgoing,
            incoming: incoming,
            fadeDuration: fade,
            remaining: remaining,
            trackDuration: trackDuration ?? outgoing?.duration ?? 200,
            hasNext: true,
            repeatOne: false,
            autoMixEnabled: autoMix,
            supportsOverlap: true,
            isLocal: local,
            isWireless: !wired,
            gaplessEnabled: gapless,
            isGaplessAlbumPair: pair,
            outgoingWindowStart: windowStart
        )
    }

    @Test func gaplessAlbumPairWinsOverAutoMix() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 120), incoming: analysis(bpm: 120),
            gapless: true, pair: true
        ))
        #expect(plan.kind == .gapless)
        #expect(plan.overlapDuration == 0)
        #expect(plan.fallback == nil)
    }

    @Test func compatibleTracksProduceAnOverlapPlan() throws {
        let outgoing = analysis(bpm: 120)
        let incoming = analysis(bpm: 122)
        let plan = AutoMixPlanner.plan(request(outgoing: outgoing, incoming: incoming))
        #expect(plan.kind == .overlap)
        #expect(plan.overlapDuration == 8)
        #expect(abs(plan.startRemaining - 8) < 0.001)
        #expect(abs(plan.tempoRate - 120.0 / 122.0) < 0.001)
        #expect(plan.confidence > 0.35)
        #expect(plan.reason == "overlap-downbeat")
        let fallback = try #require(plan.fallback)
        #expect(fallback.kind == .fade)
    }

    @Test func disabledAutoMixReturnsTheExistingSequentialPlan() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 120), incoming: analysis(bpm: 120), autoMix: false
        ))
        #expect(plan.kind == .sequentialFade)
        #expect(plan.overlapDuration == 0)
        #expect(plan.fallback != nil)
    }

    @Test func tempoMismatchFallsBack() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 90), incoming: analysis(bpm: 140)
        ))
        #expect(plan.kind == .sequentialFade)
        #expect(plan.reason == "tempo-mismatch")
    }

    @Test func wirelessRouteFallsBack() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 120), incoming: analysis(bpm: 120), wired: false
        ))
        #expect(plan.kind == .sequentialFade)
    }

    @Test func remoteSourceFallsBack() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 120), incoming: analysis(bpm: 120), local: false
        ))
        #expect(plan.kind == .sequentialFade)
    }

    @Test func decodedStreamWindowUsesItsAbsolutePositionAndPreservesThePickup() {
        var outgoing = analysis(bpm: 120, downbeatConfidence: 0, analyzeSeconds: 12)
        outgoing.beatGrid = [4, 4.5, 5, 5.5, 6, 6.5, 7, 7.5]
        var incoming = analysis(bpm: 120, downbeatConfidence: 0, analyzeSeconds: 12)
        incoming.beatGrid = [0.2, 0.7, 1.2]
        let plan = AutoMixPlanner.plan(request(outgoing: outgoing, incoming: incoming, fade: 6,
            local: false, trackDuration: 132, windowStart: 120))
        #expect(plan.kind == .overlap)
        #expect(plan.reason == "overlap-beat")
        #expect(plan.incomingStart == 0)
        #expect(abs(plan.overlapDuration - 6.2) < 0.001)
    }

    @Test func truncatedStreamWindowKeepsOrdinaryQueueTransition() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 120, analyzeSeconds: 10),
            incoming: analysis(bpm: 120, analyzeSeconds: 12),
            local: false, trackDuration: 132, windowStart: 120))
        #expect(!plan.isOverlap)
        #expect(plan.reason == "analysis-truncated")
    }

    @Test func vocalHeavyBoundaryDoesNotOverlap() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 120, vocal: 0.95),
            incoming: analysis(bpm: 120, vocal: 0.95)
        ))
        #expect(plan.kind == .sequentialFade)
        #expect(plan.reason == "vocal-overlap")
    }

    @Test func vocalTailShortensTheBlendInsteadOfRejectingIt() {
        // Vocals until 1.5 s before the end. The 8 s window averages 0.78 (rejected before);
        // a 5 s window averages 0.68 and is clear.
        let outgoing = analysis(bpm: 120, vocalCurve: { frame, frames in frame < frames - 3 ? 0.95 : 0.05 })
        let incoming = analysis(bpm: 120, vocal: 0.05)
        #expect(AutoMixPlanner.vocalCollides(outgoing: outgoing, incoming: incoming, overlap: 8))
        let plan = AutoMixPlanner.plan(request(outgoing: outgoing, incoming: incoming))
        #expect(plan.kind == .overlap)
        #expect(plan.overlapDuration <= 5.001)
        #expect(plan.overlapDuration >= AutoMixPlanner.minimumOverlap)
        #expect(!AutoMixPlanner.vocalCollides(outgoing: outgoing, incoming: incoming, overlap: plan.overlapDuration))
    }

    @Test func clearWindowSearchStepsDownTheBeatGrid() {
        // Silent last second: n frames average 0.9·(n−2)/n, clear below 0.70 from n = 8 (4 s).
        let outgoing = analysis(bpm: 120, vocalCurve: { frame, frames in frame < frames - 2 ? 0.9 : 0 })
        let incoming = analysis(bpm: 120, vocal: 0)
        let clear = AutoMixPlanner.longestVocalClearOverlap(outgoing: outgoing, incoming: incoming,
                                                           upperBound: 8, step: 0.5)
        #expect(clear == 4)
        #expect(AutoMixPlanner.longestVocalClearOverlap(
            outgoing: analysis(bpm: 120, vocal: 0.9), incoming: incoming, upperBound: 8, step: 0.5) == nil)
    }

    @Test func distantKeysFallBack() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 120, key: AutoMixKey(tonic: 0, isMinor: false, confidence: 1)),
            incoming: analysis(bpm: 120, key: AutoMixKey(tonic: 6, isMinor: false, confidence: 1))
        ))
        #expect(plan.kind == .sequentialFade)
        #expect(plan.reason == "key-clash")
    }

    @Test func missingAnalysisFallsBack() {
        let plan = AutoMixPlanner.plan(request(outgoing: nil, incoming: nil))
        #expect(plan.kind == .sequentialFade)
        #expect(plan.reason == "analysis-missing")
    }

    @Test func weakDownbeatStillUsesTheRequestedFadeLength() {
        let outgoing = analysis(bpm: 120, downbeatConfidence: 0.1)
        let incoming = analysis(bpm: 120)
        let plan = AutoMixPlanner.plan(request(outgoing: outgoing, incoming: incoming))
        #expect(plan.kind == .overlap)
        #expect(abs(plan.startRemaining - 8) < 0.001)
        #expect(plan.reason == "overlap")
    }
}
