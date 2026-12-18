// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AudioStreaming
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
        albumPair: Bool = false,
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
            isAlbumPair: albumPair,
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

    /// Frames are 0.5 s: `quietHead`/`quietTail` seconds of -80 dB around a -20 dB body.
    private func withSilence(_ base: AutoMixAnalysis, head: Double = 0, tail: Double = 0) -> AutoMixAnalysis {
        var energy = base.energyDB
        for index in 0..<min(energy.count, Int(head / 0.5)) { energy[index] = -80 }
        for index in 0..<min(energy.count, Int(tail / 0.5)) { energy[energy.count - 1 - index] = -80 }
        return AutoMixAnalysis(duration: base.duration, analyzedSeconds: base.analyzedSeconds,
                               sampleRate: base.sampleRate, tempo: base.tempo, downbeat: base.downbeat,
                               key: base.key, energyDB: energy, vocalLikelihood: base.vocalLikelihood,
                               sections: base.sections)
    }

    @Test func albumPairSeparatedByAGapIsMixed() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: withSilence(analysis(bpm: 120), tail: 3), incoming: analysis(bpm: 122),
            remaining: 12, gapless: true, albumPair: true))
        #expect(plan.kind == .overlap)
    }

    @Test func continuousAlbumJoinStaysGaplessWhenThereIsNothingToRemove() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 90), incoming: analysis(bpm: 140), gapless: true, albumPair: true))
        #expect(plan.kind == .gapless)
        #expect(plan.reason == "album-continuous")
    }

    @Test func albumJoinWithSilenceIsNotLeftGapless() {
        let outgoing = withSilence(analysis(bpm: 90), tail: 3)
        let incoming = withSilence(analysis(bpm: 140), head: 2)
        let plan = AutoMixPlanner.plan(request(
            outgoing: outgoing, incoming: incoming, gapless: true, albumPair: true))
        #expect(plan.kind != .gapless)
        #expect(AutoMixPlanner.trailingSilence(outgoing) == 3)
        #expect(AutoMixPlanner.leadingSilence(incoming) == 2)
    }

    @Test func silentIncomingHeadIsSkippedEvenWithoutABlend() {
        let hardCut = AutoMixPlan(kind: .hardCut, startRemaining: 0, overlapDuration: 0, incomingStart: 0,
                                  tempoRate: 1, confidence: 0, reason: "short-track", fallback: nil)
        let skipped = AutoMixPlanner.execution(for: hardCut, trackDurations: [200, 200], incomingLeadingSilence: 2.5)
        #expect(skipped.transition?.incomingOffset == 2.5)
        #expect(skipped.transition?.duration == AutoMixPlanner.silenceHandoverSeconds)
        #expect(AutoMixPlanner.execution(for: hardCut, trackDurations: [200, 200]).transition == nil)
        // The engine cannot skip more than six seconds.
        #expect(AutoMixPlanner.execution(for: hardCut, trackDurations: [200, 200],
                                         incomingLeadingSilence: 30).transition?.incomingOffset == 6)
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

    // MARK: - Music edges, recipes and the final check

    /// A grid of beats at `bpm`, with every second interval off by `jitter` seconds.
    private func gridded(_ base: AutoMixAnalysis, bpm: Double, jitter: Double = 0, phase: Double = 0) -> AutoMixAnalysis {
        var result = base
        let period = 60 / bpm
        let beats = stride(from: phase, to: base.analyzedSeconds, by: period).enumerated()
            .map { $1 + ($0.isMultiple(of: 2) ? 0 : jitter) }
        result.beatGrid = beats
        result.barGrid = beats.enumerated().filter { $0.offset.isMultiple(of: 4) }.map(\.element)
        return result
    }

    private func fadingOut(_ base: AutoMixAnalysis, seconds: Double, to floor: Float) -> AutoMixAnalysis {
        var energy = base.energyDB
        let windows = Int(seconds / 0.5)
        for index in 0..<windows {
            energy[energy.count - windows + index] = -20 + (floor + 20) * Float(index + 1) / Float(windows)
        }
        return AutoMixAnalysis(duration: base.duration, analyzedSeconds: base.analyzedSeconds,
                               sampleRate: base.sampleRate, tempo: base.tempo, downbeat: base.downbeat,
                               key: base.key, energyDB: energy, vocalLikelihood: base.vocalLikelihood,
                               sections: base.sections)
    }

    @Test func silenceBetweenCompatibleSongsIsRemovedAndTheMusicIsMixed() throws {
        let plan = AutoMixPlanner.plan(request(
            outgoing: withSilence(analysis(bpm: 120), tail: 4), incoming: withSilence(analysis(bpm: 120), head: 2),
            remaining: 12))
        #expect(plan.kind == .overlap)
        #expect(plan.outgoingTrim == 4)
        #expect(plan.incomingStart >= 2)
        let transition = try #require(AutoMixPlanner.execution(for: plan, trackDurations: [200, 200]).transition)
        #expect(transition.outgoingTrim == 4)
        #expect(transition.duration >= 4)
    }

    /// The trimmed plan is the plan for the same song without the silence.
    @Test func trimmingMatchesATrackThatNeverHadTheSilence() {
        let trimmed = AutoMixPlanner.plan(request(
            outgoing: withSilence(analysis(bpm: 120, analyzeSeconds: 200), tail: 4), incoming: analysis(bpm: 122),
            remaining: 12))
        let clean = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 120, analyzeSeconds: 196), incoming: analysis(bpm: 122)))
        #expect(abs(trimmed.overlapDuration - clean.overlapDuration) < 0.001)
        #expect(trimmed.reason == clean.reason)
    }

    @Test func onlyAFallingTailCountsAsAFadeOut() {
        let fading = fadingOut(analysis(bpm: 120), seconds: 10, to: -48)
        #expect(AutoMixPlanner.outgoingTrim(fading) > 4)
        var held = analysis(bpm: 120).energyDB
        for index in held.indices.suffix(12) { held[index] = -36 }
        let quietEnding = AutoMixAnalysis(duration: 200, analyzedSeconds: 200, sampleRate: 44_100, tempo: nil,
                                          downbeat: nil, key: nil, energyDB: held, vocalLikelihood: nil, sections: [])
        #expect(AutoMixPlanner.outgoingTrim(quietEnding) == 0)
    }

    /// The blend, the trimmed tail and the skipped head share a 30 s reservoir.
    @Test func everyTransitionFitsTheReservoir() {
        for tail in stride(from: 0.0, through: 12, by: 1) {
            for head in stride(from: 0.0, through: 8, by: 1) {
                for bpm in [72.0, 120, 170] {
                    let plan = AutoMixPlanner.plan(request(
                        outgoing: withSilence(analysis(bpm: bpm), tail: tail),
                        incoming: withSilence(analysis(bpm: bpm * 1.05), head: head), fade: 12, remaining: 60))
                    guard let mix = AutoMixPlanner.execution(for: plan, trackDurations: [200, 200],
                        incomingLeadingSilence: head).transition else { continue }
                    let held = mix.duration * (1 + max(1, mix.incomingRate)) + mix.outgoingTrim + mix.incomingOffset
                    #expect(held <= 28.5, "tail \(tail) head \(head) bpm \(bpm): \(held)")
                }
            }
        }
    }

    @Test func halfTimePairsAreBeatMatched() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: gridded(analysis(bpm: 174), bpm: 174), incoming: gridded(analysis(bpm: 87), bpm: 87)))
        #expect(plan.kind == .overlap)
        #expect(abs(plan.tempoRate - 1) < 0.001)
    }

    @Test func aVoiceOverAnInstrumentalIsBrieflyMixed() {
        let plan = AutoMixPlanner.plan(request(
            outgoing: analysis(bpm: 120, vocal: 0.95), incoming: analysis(bpm: 120, vocal: 0.05)))
        #expect(plan.kind == .overlap)
        #expect(plan.overlapDuration <= AutoMixPlanner.oneVoiceOverlap + 1)
    }

    @Test func beatsThatMissEachOtherAreNotBeatMatched() {
        // The tracked grid runs at 126 BPM although the estimate says 120.
        let plan = AutoMixPlanner.plan(request(
            outgoing: gridded(analysis(bpm: 120), bpm: 120), incoming: gridded(analysis(bpm: 120), bpm: 138)))
        #expect(plan.kind == .sequentialFade)
        #expect(plan.reason == "phase-drift")
        let steady = AutoMixPlanner.plan(request(
            outgoing: gridded(analysis(bpm: 120), bpm: 120), incoming: gridded(analysis(bpm: 126), bpm: 126)))
        #expect(steady.kind == .overlap)
    }

    private func features(spread: Double = 0.01, energy: Double = 1, quieter: Float = -14, sungOut: Bool = false,
                          sungIn: Bool = false, tempo: Double = 0.01, key: Int? = 0, bars: Double = 60) -> AutoMixRecipe.Features {
        .init(beatSpread: spread, energyDifference: energy, quieterSide: quieter, outgoingSung: sungOut,
              incomingSung: sungIn, tempoDifference: tempo, keyDistance: key, bars: bars)
    }

    @Test func aPairAlwaysGetsTheSameRecipeAndPairsDiffer() {
        let seeds = (0..<400).map { AutoMixRecipe.seed(outgoing: "song-\($0)", incoming: "song-\($0 + 1)") }
        let first = seeds.map { AutoMixRecipe.choose(features(), seed: $0) }
        #expect(first == seeds.map { AutoMixRecipe.choose(features(), seed: $0) })
        #expect(Set(first).isSuperset(of: [.bassSwap, .longBlend, .quickSwap, .filterSweep]))
        #expect(AutoMixRecipe.seed(outgoing: "a", incoming: "b") != AutoMixRecipe.seed(outgoing: "b", incoming: "a"))
        #expect(AutoMixRecipe.choose(features(), seed: nil) == .bassSwap)
    }

    @Test func recipesThatDoNotFitAreNeverChosen() {
        for seed in UInt64(0)..<300 {
            // No steady beat: nothing that relies on one.
            #expect(AutoMixRecipe.choose(features(spread: 0.2), seed: seed) == .smooth)
            // Too few bars, or a voice: no long blend.
            #expect(AutoMixRecipe.choose(features(bars: 5), seed: seed) != .longBlend)
            #expect(AutoMixRecipe.choose(features(sungIn: true), seed: seed) != .longBlend)
            // Quiet passages are not cut across quickly.
            #expect(AutoMixRecipe.choose(features(quieter: -26), seed: seed) != .quickSwap)
        }
    }

    @Test func everyRecipeReachesTheEngineWithItsOwnTreatment() throws {
        for recipe in AutoMixRecipe.allCases {
            let plan = AutoMixPlan(kind: .overlap, startRemaining: 8, overlapDuration: 8, incomingStart: 0, tempoRate: 1,
                                   confidence: 1, reason: "overlap-downbeat", fallback: nil, recipe: recipe)
            let mix = try #require(AutoMixPlanner.execution(for: plan, trackDurations: [200, 200]).transition)
            #expect(mix.outgoingSweep == (recipe == .filterSweep))
            #expect(mix.bassHandover == (recipe != .smooth && recipe != .filterSweep))
        }
    }

    @Test func musicRunningThroughAnAlbumJoinStaysGaplessEvenWhenItCouldBeMixed() {
        let joined = AutoMixPlanner.plan(request(outgoing: analysis(bpm: 120), incoming: analysis(bpm: 120),
                                                 gapless: true, albumPair: true))
        #expect(joined.kind == .gapless && joined.reason == "album-continuous")
        let fading = AutoMixPlanner.plan(request(
            outgoing: fadingOut(analysis(bpm: 120), seconds: 10, to: -48), incoming: analysis(bpm: 120),
            remaining: 20, gapless: true, albumPair: true))
        #expect(fading.kind != .gapless)
    }

    /// An analysis that stops before the end of the song cannot shorten its end.
    @Test func aPartialAnalysisNeverTrims() {
        let partial = withSilence(analysis(bpm: 120, analyzeSeconds: 150), tail: 4)
        #expect(AutoMixPlanner.outgoingTrim(partial) > 0)
        #expect(AutoMixPlanner.plan(request(outgoing: partial, incoming: analysis(bpm: 120), remaining: 60,
                                            trackDuration: 200)).outgoingTrim == 0)
    }
}
