// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import AudioStreaming

/// Inputs for one transition. Everything is a value so the planner can be exercised on the
/// host without an audio engine, a server, or a device.
nonisolated struct AutoMixRequest: Sendable, Equatable {
    let outgoing: AutoMixAnalysis?
    let incoming: AutoMixAnalysis?
    let fadeDuration: Double
    let remaining: Double
    let trackDuration: Double
    let hasNext: Bool
    let repeatOne: Bool
    let autoMixEnabled: Bool
    let supportsOverlap: Bool
    let isLocal: Bool
    let isWireless: Bool
    let gaplessEnabled: Bool
    let isGaplessAlbumPair: Bool
    /// The two songs are consecutive tracks of one album. AutoMix still mixes them, but
    /// keeps the album's own join when it is continuous (no silence to remove, no mix
    /// worth making).
    var isAlbumPair: Bool = false
    /// Absolute origin of decoded tail features. Nil denotes whole-track
    /// analysis, whose beat and section coordinates already start at zero.
    var outgoingWindowStart: Double? = nil
    /// Picks one of the fitting recipes (`AutoMixRecipe.seed`). Nil keeps the standard one.
    var recipeSeed: UInt64? = nil
}

/// The planner's decision, with the sequential plan it fell back to.
///
/// `overlap` is only a proposal: the engine must still acquire and start a second decode path.
/// When that acquisition fails, `fallback` is the plan that keeps playback working.
nonisolated struct AutoMixPlan: Sendable, Equatable {
    enum Kind: String, Sendable {
        case gapless
        case hardCut
        case sequentialFade
        case overlap
        case disabled
    }

    let kind: Kind
    /// Seconds of audible audio left when the transition starts.
    let startRemaining: Double
    /// Length of the gain blend. Zero for gapless/disabled.
    let overlapDuration: Double
    /// Offset into the incoming track at the first overlapped sample.
    let incomingStart: Double
    /// Incoming playback rate used only during the overlap; 1.0 means no time-stretch.
    let tempoRate: Double
    let confidence: Double
    let reason: String
    /// Sequential plan computed from the same request. Never nil for an enabled transition.
    let fallback: CrossfadePlan?
    /// Seconds left out at the end of the outgoing track. Every other time in the plan is
    /// relative to where the music ends after that.
    var outgoingTrim: Double = 0
    var recipe: AutoMixRecipe = .bassSwap

    var isOverlap: Bool { kind == .overlap }
}

/// Combines full-track features with the existing crossfade rules.
///
/// Precedence:
/// 1. Gapless wins for a gapless album pair; AutoMix never mixes original album audio.
/// 2. AutoMix overlap requires whole-track analyses or a complete decoded
///    boundary on an eligible route, plus compatible musical features.
/// 3. Otherwise the existing `CrossfadePlanner` plan is returned unchanged. Its hard-cut
///    and quiet-tail rules are not duplicated here.
nonisolated enum AutoMixPlanner {
    static let minimumOverlap: Double = 1.5
    static let maximumOverlap: Double = 12
    /// Tempo difference accepted for a beat-matched overlap. The incoming track is
    /// time-stretched (pitch preserved) to the outgoing tempo, within ±8 %, which
    /// is the classic DJ pitch-fader range and keeps WSOLA artefacts inaudible.
    static let maximumTempoDifference: Double = 0.08
    static let minimumConfidence: Double = 0.35
    static let highVocalLikelihood: Float = 0.70

    /// AutoMix chooses its own length (the Crossfade slider does not apply): four
    /// bars at the outgoing tempo, which is the shortest blend that reads as a
    /// phrase, clamped to 4…12 s. Without a reliable tempo: 6 s. The planner then
    /// shortens it for short intros/outros, energy gaps and tempo drift.
    static func preferredDuration(outgoing: AutoMixAnalysis?) -> Double {
        guard let tempo = outgoing?.tempo, tempo.isReliable else { return 6 }
        let beats = Double(max(2, outgoing?.downbeat?.beatsPerBar ?? 4)) * 4
        return min(12, max(4, beats * tempo.beatPeriod))
    }

    /// Below this a 0.5 s analysis frame counts as silence.
    static let silenceDB: Float = -50
    /// An outgoing tail or incoming head must hold this much silence before an
    /// album join is worth treating as a gap.
    static let albumSilenceThreshold: Double = 0.5
    /// The engine skips at most this much of the incoming head (`PCMTransition`).
    static let maximumIncomingSkip: Double = 6
    /// The engine drops at most this much of the outgoing tail.
    static let maximumOutgoingTrim: Double = PCMTransition.maximumOutgoingTrim
    /// Head silence removed before planning a blend. Beat alignment may skip up to 2 s more.
    static let maximumPlannedSkip: Double = maximumIncomingSkip - 2
    /// A streamed pair is analysed with under 25 s left. Blend and trimmed tail together
    /// stay below this, so the analysis still finishes in time.
    static let maximumStreamedLead: Double = 16
    /// Length of the short hand-over used to skip silence when no blend is planned.
    static let silenceHandoverSeconds: Double = 0.25

    /// Seconds of digital or near silence at the end of the track.
    static func trailingSilence(_ analysis: AutoMixAnalysis?) -> Double {
        guard let analysis else { return 0 }
        let silent = silentTailWindows(analysis)
        guard silent > 0 else { return 0 }
        // The last window can be shorter than 0.5 s.
        return max(0, analysis.analyzedSeconds - Double(analysis.energyDB.count - silent) * 0.5)
    }

    /// Seconds of silence at the start of the track, capped at what the engine can skip.
    static func leadingSilence(_ analysis: AutoMixAnalysis?) -> Double {
        guard let analysis else { return 0 }
        let seconds = Double(analysis.energyDB.prefix(while: { $0 < silenceDB }).count) * 0.5
        return min(maximumIncomingSkip, seconds)
    }

    static func plan(_ request: AutoMixRequest) -> AutoMixPlan {
        let result = trimmedPlan(request)
        // Music that runs straight through an album join was made that way: segues, live
        // sets and medleys. Only a gap or a fade-out between the songs is mixed over.
        guard request.isAlbumPair, request.gaplessEnabled, request.hasNext, !request.repeatOne,
              result.kind != .gapless else { return result }
        if outgoingTrim(request.outgoing) >= albumSilenceThreshold
            || leadingSilence(request.incoming) >= albumSilenceThreshold { return result }
        return AutoMixPlan(kind: .gapless, startRemaining: 0, overlapDuration: 0,
                           incomingStart: 0, tempoRate: 1, confidence: 1,
                           reason: "album-continuous", fallback: nil)
    }

    /// Plans on the music alone: silence at the join and the faint end of a fade-out are
    /// taken out first, so the blend meets two sounding passages instead of a gap.
    private static func trimmedPlan(_ request: AutoMixRequest) -> AutoMixPlan {
        let mixes = request.autoMixEnabled && request.supportsOverlap && !request.isWireless
            && request.hasNext && !request.repeatOne && !(request.gaplessEnabled && request.isGaplessAlbumPair)
        // Silence at the end of a partial analysis says nothing about the end of the song.
        let covered = (request.outgoingWindowStart ?? 0) + (request.outgoing?.analyzedSeconds ?? 0)
        let reachesEnd = abs(request.trackDuration - covered) <= 1
        let trim = mixes && reachesEnd ? min(outgoingTrim(request.outgoing), max(0, request.remaining - minimumOverlap)) : 0
        let skip = mixes ? min(maximumPlannedSkip, leadingSilence(request.incoming)) : 0
        let music = AutoMixRequest(
            outgoing: request.outgoing?.trimmed(tail: trim), incoming: request.incoming?.trimmed(head: skip),
            fadeDuration: request.fadeDuration, remaining: request.remaining - trim,
            trackDuration: request.trackDuration - trim, hasNext: request.hasNext, repeatOne: request.repeatOne,
            autoMixEnabled: request.autoMixEnabled, supportsOverlap: request.supportsOverlap,
            isLocal: request.isLocal, isWireless: request.isWireless, gaplessEnabled: request.gaplessEnabled,
            isGaplessAlbumPair: request.isGaplessAlbumPair, isAlbumPair: request.isAlbumPair,
            outgoingWindowStart: request.outgoingWindowStart, recipeSeed: request.recipeSeed)
        var limit = longestOverlap(trim: trim, skip: skip + 2)
        if !request.isLocal { limit = min(limit, maximumStreamedLead - trim) }
        let plan = basePlan(music, overlapLimit: limit)
        return AutoMixPlan(
            kind: plan.kind, startRemaining: plan.startRemaining, overlapDuration: plan.overlapDuration,
            incomingStart: plan.isOverlap ? plan.incomingStart + skip : plan.incomingStart,
            tempoRate: plan.tempoRate, confidence: plan.confidence, reason: plan.reason, fallback: plan.fallback,
            outgoingTrim: plan.kind == .gapless ? 0 : trim, recipe: plan.recipe)
    }

    /// The incoming tempo as the listener would count it against the outgoing one: half and
    /// double time share every beat (87 and 174 BPM).
    static func foldedTempo(_ incoming: Double, against outgoing: Double) -> Double {
        [incoming, incoming * 2, incoming / 2].min { abs($0 / outgoing - 1) < abs($1 / outgoing - 1) } ?? incoming
    }

    private static func basePlan(_ request: AutoMixRequest, overlapLimit: Double) -> AutoMixPlan {
        let sequentialRequest = CrossfadeRequest(
            fadeDuration: request.fadeDuration,
            remaining: request.remaining,
            trackDuration: request.trackDuration,
            hasNext: request.hasNext,
            repeatOne: request.repeatOne,
            outgoingTailDB: request.outgoing.flatMap { tailLevels($0, seconds: max(4, request.fadeDuration * 2)) },
            outgoingTempo: request.outgoing?.tempo,
            incomingHeadDB: request.incoming.flatMap { headLevels($0, seconds: max(4, request.fadeDuration * 2)) }
        )
        let fallback = CrossfadePlanner.plan(sequentialRequest)

        guard request.hasNext, !request.repeatOne else {
            return plan(from: fallback, reason: fallback.reason)
        }
        if request.gaplessEnabled, request.isGaplessAlbumPair {
            return AutoMixPlan(kind: .gapless, startRemaining: 0, overlapDuration: 0,
                               incomingStart: 0, tempoRate: 1, confidence: 1,
                               reason: "gapless-album-pair", fallback: nil)
        }

        let unavailable = !request.autoMixEnabled || !request.supportsOverlap || request.isWireless
            || (!request.isLocal && request.outgoingWindowStart == nil)
        guard !unavailable else {
            return plan(from: fallback, reason: fallback.reason)
        }
        guard let outgoing = request.outgoing, let incoming = request.incoming else {
            return plan(from: fallback, reason: "analysis-missing")
        }
        // A decoder window carries its actual timeline origin. Array length
        // alone only measures the window, never the original track duration.
        let windowStart = request.outgoingWindowStart ?? 0
        let coveredUntil = windowStart + outgoing.analyzedSeconds
        guard coveredUntil.isFinite, windowStart >= 0,
              request.outgoingWindowStart == nil ? request.trackDuration <= coveredUntil + 1
                : abs(request.trackDuration - coveredUntil) <= 0.02 else {
            return plan(from: fallback, reason: "analysis-truncated")
        }
        guard let outgoingTempo = outgoing.tempo, outgoingTempo.isReliable,
              let incomingTempo = incoming.tempo, incomingTempo.isReliable else {
            return plan(from: fallback, reason: "tempo-unreliable")
        }

        let incomingBPM = foldedTempo(incomingTempo.bpm, against: outgoingTempo.bpm)
        let ratio = incomingBPM / outgoingTempo.bpm
        /// Incoming source frames per output frame while matched.
        let stretchRate = outgoingTempo.bpm / incomingBPM
        guard ratio.isFinite, ratio >= 1 - maximumTempoDifference,
              ratio <= 1 + maximumTempoDifference else {
            return plan(from: fallback, reason: "tempo-mismatch")
        }

        let keyDistance = AutoMixKey.camelotDistance(
            outgoing.key ?? AutoMixKey(tonic: 0, isMinor: false, confidence: 0),
            incoming.key ?? AutoMixKey(tonic: 0, isMinor: false, confidence: 0))
        if let keyDistance, keyDistance > 2 {
            return plan(from: fallback, reason: "key-clash")
        }

        // Energy is compared in the planner's own dB scale. Whether either analysis
        // also carries an integrated LUFS (system analyzer) must not veto the pair.
        guard let tailEnergy = outgoing.tailEnergyDB(seconds: max(4, request.fadeDuration)),
              let headEnergy = incoming.headEnergyDB(seconds: max(4, request.fadeDuration)) else {
            return plan(from: fallback, reason: "energy-missing")
        }
        guard tailEnergy > -55, headEnergy > -55, abs(tailEnergy - headEnergy) <= 20 else {
            return plan(from: fallback, reason: "energy-incompatible")
        }
        let barSeconds = outgoingTempo.beatPeriod * Double(max(2, outgoing.downbeat?.beatsPerBar ?? 4))
        let recipe = AutoMixRecipe.choose(.init(
            beatSpread: max(outgoing.beatSpread(seconds: maximumOverlap, atEnd: true) ?? 0,
                            incoming.beatSpread(seconds: maximumOverlap, atEnd: false) ?? 0),
            energyDifference: Double(abs(tailEnergy - headEnergy)), quieterSide: min(tailEnergy, headEnergy),
            outgoingSung: sungLevels(outgoing: outgoing, incoming: incoming, overlap: request.fadeDuration)
                .map { $0.tail >= AutoMixRecipe.sungLikelihood } ?? false,
            incomingSung: sungLevels(outgoing: outgoing, incoming: incoming, overlap: request.fadeDuration)
                .map { $0.head >= AutoMixRecipe.sungLikelihood } ?? false,
            tempoDifference: abs(ratio - 1), keyDistance: keyDistance,
            bars: min(outgoing.analyzedSeconds, incoming.analyzedSeconds) / barSeconds), seed: request.recipeSeed)
        let blend = recipe.duration(standard: request.fadeDuration, barSeconds: barSeconds)

        // A vocal at the boundary used to reject the overlap outright. A shorter blend that
        // ends before the outgoing vocal tail (or before the incoming vocal starts) is still a
        // clean mix, so search the beat grid downwards for the longest clear window first.
        // Failing that, one voice over an instrumental passage still works when it is brief;
        // two voices never do.
        var vocalCap: Double?
        var oneVoice = false
        if vocalCollides(outgoing: outgoing, incoming: incoming, overlap: blend) {
            if let clear = longestVocalClearOverlap(
                outgoing: outgoing, incoming: incoming,
                upperBound: min(maximumOverlap, blend),
                step: outgoingTempo.beatPeriod
            ) {
                vocalCap = clear
            } else if !bothSung(outgoing: outgoing, incoming: incoming, overlap: oneVoiceOverlap) {
                vocalCap = oneVoiceOverlap
                oneVoice = true
            } else {
                return plan(from: fallback, reason: "vocal-overlap")
            }
        }

        var overlap = min(overlapLimit, max(minimumOverlap, blend))
        if let vocalCap { overlap = min(overlap, vocalCap) }
        if let outro = outgoing.sections.last, outro.kind == .outro {
            overlap = min(overlap, max(minimumOverlap, outro.end - outro.start))
        }
        if let intro = incoming.sections.first, intro.kind == .intro {
            overlap = min(overlap, max(minimumOverlap, intro.end - intro.start))
        }
        let energyDifference = Double(abs(tailEnergy - headEnergy))
        overlap *= max(0.55, 1 - energyDifference * 0.023)
        // The incoming track is stretched to the outgoing tempo and eases back to
        // its own tempo over the last 30 % of the blend (see TempoStretch). Beat
        // drift only accumulates during that ease: ≈ 0.125 · overlap · |rate − 1|.
        // Keep it under 80 ms, while the outgoing track is already ≤ −8 dB.
        let driftLimit = 0.64 / max(abs(stretchRate - 1), 0.0001)
        overlap = min(overlap, driftLimit, outgoing.analyzedSeconds / 2, incoming.analyzedSeconds / 2)
        guard overlap >= minimumOverlap, request.remaining > minimumOverlap else {
            return plan(from: fallback, reason: "too-short")
        }

        // Align the first supported incoming event against the outgoing grid.
        // A pickup is preserved by moving the blend earlier by its lead-in.
        var startRemaining = min(request.remaining, overlap)
        var phraseConfidence: Double?
        var offset = 0.0
        var alignment = "overlap"
        let quietHeadSeconds = Double(incoming.energyDB.prefix(while: { $0.isFinite && $0 < -42 }).count) * 0.5
        let skipLimit = min(2, max(0.08, quietHeadSeconds))
        func align(grid: [Double]?, origin: Double, period: Double, incomingEvent: Double) -> Bool {
            guard period.isFinite, period > 0, origin.isFinite, incomingEvent.isFinite,
                  incomingEvent >= 0, incomingEvent < period * 1.1 else { return false }
            let trim = incomingEvent <= skipLimit ? incomingEvent : 0
            // Source seconds → output seconds while the incoming track is stretched.
            let lead = (incomingEvent - trim) / stretchRate
            let target = request.trackDuration - startRemaining + lead - windowStart
            let steps = ((target - origin) / period).rounded()
            let candidate = grid?.min(by: { abs($0 - target) < abs($1 - target) }) ?? origin + steps * period
            let blendStart = windowStart + candidate - lead
            let remainingCandidate = request.trackDuration - blendStart
            guard blendStart >= windowStart,
                  abs(remainingCandidate - startRemaining) <= period / 2,
                  remainingCandidate >= max(minimumOverlap, lead + 0.25),
                  remainingCandidate <= min(request.remaining, overlapLimit, driftLimit),
                  trim + remainingCandidate * stretchRate <= incoming.analyzedSeconds else { return false }
            startRemaining = remainingCandidate
            offset = trim
            return true
        }
        if let outgoingBar = outgoing.downbeat, let incomingBar = incoming.downbeat,
           outgoingBar.beatsPerBar == incomingBar.beatsPerBar, outgoingBar.beatsPerBar > 1,
           min(outgoingBar.confidence, incomingBar.confidence) >= minimumConfidence,
           align(grid: outgoing.barGrid, origin: outgoingBar.phaseSeconds,
                 period: outgoingTempo.beatPeriod * Double(outgoingBar.beatsPerBar),
                 incomingEvent: incoming.barGrid?.first ?? incomingBar.phaseSeconds) {
            phraseConfidence = min(outgoingBar.confidence, incomingBar.confidence)
            alignment = "overlap-downbeat"
        } else if let outgoingGrid = outgoing.beatGrid,
                  align(grid: outgoingGrid, origin: outgoingTempo.beatPhaseSeconds,
                        period: outgoingTempo.beatPeriod,
                        incomingEvent: incoming.beatGrid?.first ?? incomingTempo.beatPhaseSeconds) {
            alignment = "overlap-beat"
        }
        guard startRemaining >= minimumOverlap else {
            return plan(from: fallback, reason: "phrase-too-late")
        }
        // Grid alignment may lengthen the blend by up to half a period; re-check the window
        // that will actually play so alignment cannot reintroduce a vocal collision.
        if vocalCap != nil, oneVoice
            ? bothSung(outgoing: outgoing, incoming: incoming, overlap: startRemaining)
            : vocalCollides(outgoing: outgoing, incoming: incoming, overlap: startRemaining) {
            return plan(from: fallback, reason: "vocal-overlap")
        }
        // Last check on the blend as it will play: beats that miss each other sound worse
        // than a plain fade.
        if alignment != "overlap", let outgoingBeats = outgoing.beatGrid, let incomingBeats = incoming.beatGrid,
           let error = phaseError(outgoingBeats: outgoingBeats, incomingBeats: incomingBeats,
                                  blendStart: request.trackDuration - startRemaining - windowStart,
                                  overlap: startRemaining, incomingStart: offset, rate: stretchRate),
           error > maximumPhaseError {
            return plan(from: fallback, reason: "phase-drift")
        }

        let keyConfidence = min(outgoing.key?.confidence ?? 0.5, incoming.key?.confidence ?? 0.5)
        let tempoConfidence = min(outgoingTempo.confidence, incomingTempo.confidence)
        let confidence = min(tempoConfidence, keyConfidence, phraseConfidence ?? 1)
        guard confidence >= minimumConfidence else {
            return plan(from: fallback, reason: "confidence-too-low")
        }

        let rate = stretchRate
        return AutoMixPlan(
            kind: .overlap,
            startRemaining: startRemaining,
            overlapDuration: startRemaining,
            incomingStart: offset,
            tempoRate: rate.isFinite ? rate : 1,
            confidence: confidence,
            reason: alignment,
            fallback: fallback,
            recipe: recipe
        )
    }

    // MARK: - Execution

    /// What the listener hears. Every planner outcome maps to one deliberate style;
    /// a rejected overlap is never silently dropped to a plain cut.
    enum Style: String, Sendable {
        /// A: original album join preserved (continuous albums, live sets, medleys).
        case gapless
        /// B: straight hand-over; used for segues and when there is no analysis.
        case direct
        /// C: quiet or silent tail; the fade starts earlier and runs longer.
        case silenceAware
        /// D: equal-power fade sized from the measured tail/head energy.
        case adaptiveCrossfade
        /// E: overlap that starts on the outgoing beat grid, with a bass handover.
        case beatMatched
        /// F: overlap that starts on a bar (downbeat) boundary, with a bass handover.
        case phraseAligned
        /// Beat-matched variants chosen by `AutoMixRecipe`.
        case longBlend
        case quickMix
        case filterMix

        /// Localization key shown in Current Playback.
        var displayKey: String {
            switch self {
            case .gapless: "Gapless"
            case .direct: "Direct"
            case .silenceAware: "Silence-aware fade"
            case .adaptiveCrossfade: "Adaptive crossfade"
            case .beatMatched: "Beat-matched mix"
            case .phraseAligned: "Phrase-aligned mix"
            case .longBlend: "Long mix"
            case .quickMix: "Quick mix"
            case .filterMix: "Filter mix"
            }
        }
    }

    /// Records a decision for diagnostics.
    static func decision(for plan: AutoMixPlan, execution: (style: Style, transition: PCMTransition?)) -> AutoMixDecision {
        AutoMixDecision(style: execution.style, reason: plan.reason,
                        duration: execution.transition?.duration ?? 0,
                        incomingRate: execution.transition?.incomingRate ?? 1)
    }

    /// Reasons whose blend should be brief: clashing keys or two vocals.
    static let shortBlendReasons: Set<String> = ["key-clash", "vocal-overlap"]
    static let shortBlendSeconds: Double = 3
    /// Reasons with no usable analysis: a direct hand-over is safer than guessing.
    static let directReasons: Set<String> = ["analysis-missing", "analysis-truncated", "energy-missing"]

    /// Maps a plan to the transition the engine executes, plus its style for logs and tests.
    /// Time left to analyse a pair before its successor has to be queued anyway.
    /// Near the end a short budget remains so a cached analysis is still used.
    static func analysisBudget(remaining: Double) -> Double? {
        let queueLead = 12.0
        guard remaining.isFinite, remaining > 0 else { return nil }
        return max(1, remaining - queueLead)
    }

    static func execution(for plan: AutoMixPlan, trackDurations: [Double],
                          incomingLeadingSilence: Double = 0) -> (style: Style, transition: PCMTransition?) {
        let skip = min(maximumIncomingSkip, max(0, incomingLeadingSilence.isFinite ? incomingLeadingSilence : 0))
        // A hand-over with no blend would play the incoming track's silent head; a short
        // blend that starts the song at its first sound takes it out.
        func direct() -> (style: Style, transition: PCMTransition?) {
            guard max(skip, plan.outgoingTrim) >= albumSilenceThreshold else { return (.direct, nil) }
            return (.direct, PCMTransition(duration: silenceHandoverSeconds, incomingOffset: skip,
                                           allowsShorterOverlap: true, outgoingTrim: plan.outgoingTrim))
        }
        let trackLimit = trackDurations.filter { $0.isFinite && $0 > 0 }.map { $0 * 0.4 }.min() ?? maximumOverlap
        switch plan.kind {
        case .gapless:
            return (.gapless, nil)
        case .disabled, .hardCut:
            return direct()
        case .overlap:
            guard plan.reason != "overlap" else {
                return (.adaptiveCrossfade, PCMTransition(duration: plan.overlapDuration, incomingOffset: plan.incomingStart,
                                                          outgoingTrim: plan.outgoingTrim))
            }
            let style: Style = switch plan.recipe {
            case .longBlend: .longBlend
            case .quickSwap: .quickMix
            case .filterSweep: .filterMix
            case .bassSwap, .smooth: plan.reason == "overlap-downbeat" ? .phraseAligned : .beatMatched
            }
            return (style, PCMTransition(
                duration: plan.overlapDuration, incomingOffset: plan.incomingStart,
                bassHandover: plan.recipe != .smooth && plan.recipe != .filterSweep, incomingRate: plan.tempoRate,
                outgoingTrim: plan.outgoingTrim, outgoingSweep: plan.recipe == .filterSweep))
        case .sequentialFade:
            if directReasons.contains(plan.reason) { return direct() }
            guard let fallback = plan.fallback, fallback.kind == .fade else { return direct() }
            var duration = min(fallback.fadeOutDuration, trackLimit, longestOverlap(trim: plan.outgoingTrim, skip: skip))
            if shortBlendReasons.contains(plan.reason) { duration = min(duration, shortBlendSeconds) }
            guard duration >= CrossfadePlanner.minimumFadeDuration else { return direct() }
            let style: Style = fallback.reason == "quiet-tail" ? .silenceAware : .adaptiveCrossfade
            return (style, PCMTransition(duration: duration, incomingOffset: skip, allowsShorterOverlap: true,
                                         outgoingTrim: plan.outgoingTrim))
        }
    }

    private static func plan(from fallback: CrossfadePlan, reason: String) -> AutoMixPlan {
        let kind: AutoMixPlan.Kind
        switch fallback.kind {
        case .hardCut: kind = .hardCut
        case .fade: kind = .sequentialFade
        case .disabled: kind = .disabled
        }
        return AutoMixPlan(kind: kind, startRemaining: fallback.startRemaining,
                           overlapDuration: 0, incomingStart: 0, tempoRate: 1,
                           confidence: 0, reason: reason, fallback: fallback)
    }

    // MARK: - Vocal window

    /// Whether either side of an `overlap`-second blend is likely sung. The analysis frames
    /// are 0.5 s; this is the same test the planner always applied, for a given length.
    static func vocalCollides(outgoing: AutoMixAnalysis, incoming: AutoMixAnalysis, overlap: Double) -> Bool {
        guard let sung = sungLevels(outgoing: outgoing, incoming: incoming, overlap: overlap) else { return false }
        return max(sung.tail, sung.head) >= highVocalLikelihood
    }

    /// Longest blend of one voice over an instrumental passage.
    static let oneVoiceOverlap: Double = 4

    /// Whether both tracks are likely sung during an `overlap`-second blend.
    static func bothSung(outgoing: AutoMixAnalysis, incoming: AutoMixAnalysis, overlap: Double) -> Bool {
        guard let sung = sungLevels(outgoing: outgoing, incoming: incoming, overlap: overlap) else { return false }
        return min(sung.tail, sung.head) >= AutoMixRecipe.sungLikelihood
    }

    /// Mean vocal likelihood on each side of an `overlap`-second blend.
    static func sungLevels(outgoing: AutoMixAnalysis, incoming: AutoMixAnalysis,
                           overlap: Double) -> (tail: Float, head: Float)? {
        let frames = Int(max(1, (overlap / 0.5).rounded(.up)))
        guard let tail = outgoing.vocalLikelihood.flatMap({ mean($0.suffix(frames)) }),
              let head = incoming.vocalLikelihood.flatMap({ mean($0.prefix(frames)) }) else { return nil }
        return (tail, head)
    }

    /// Longest blend, stepping down the outgoing beat grid from `upperBound`, whose window
    /// is free of vocals on both sides. Nil when even the minimum overlap collides.
    static func longestVocalClearOverlap(outgoing: AutoMixAnalysis, incoming: AutoMixAnalysis,
                                         upperBound: Double, step: Double) -> Double? {
        guard upperBound.isFinite, upperBound >= minimumOverlap else { return nil }
        let stride = step.isFinite && step >= 0.25 ? step : 0.5
        var candidate = upperBound
        while candidate >= minimumOverlap {
            if !vocalCollides(outgoing: outgoing, incoming: incoming, overlap: candidate) { return candidate }
            candidate -= stride
        }
        return nil
    }

    private static func tailLevels(_ analysis: AutoMixAnalysis, seconds: Double) -> [Float]? {
        guard !analysis.energyDB.isEmpty else { return nil }
        let count = max(1, Int((seconds / 0.5).rounded()))
        return Array(analysis.energyDB.suffix(count))
    }

    private static func headLevels(_ analysis: AutoMixAnalysis, seconds: Double) -> [Float]? {
        guard !analysis.energyDB.isEmpty else { return nil }
        let count = max(1, Int((seconds / 0.5).rounded()))
        return Array(analysis.energyDB.prefix(count))
    }

    private static func mean(_ values: some Sequence<Float>) -> Float? {
        var total: Float = 0
        var count = 0
        for value in values where value.isFinite {
            total += value
            count += 1
        }
        return count > 0 ? total / Float(count) : nil
    }
}

/// What the last AutoMix transition did (Current Playback diagnostics).
nonisolated struct AutoMixDecision: Equatable, Sendable {
    let style: AutoMixPlanner.Style
    let reason: String
    let duration: Double
    let incomingRate: Double
}
