// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// How a beat-compatible pair is blended.
///
/// The thresholds and scores are Luma's own. The idea of scoring the styles that fit and
/// picking one from a seed derived from the pair is described in `docs/AUTOMIX_REPORT.md`.
nonisolated enum AutoMixRecipe: String, Sendable, CaseIterable {
    /// Four bars; the bass changes hands at the midpoint.
    case bassSwap
    /// As many whole bars as the engine allows, for two steady, similar, unsung passages.
    case longBlend
    /// Two bars between two loud passages.
    case quickSwap
    /// Four bars; the outgoing track is thinned from the bass up.
    case filterSweep
    /// A plain equal-power blend, for a beat that is not steady enough to swap basses on.
    case smooth

    /// Whole bars longer than this would not leave room in the engine's reservoir.
    static let longestBlend: Double = 11
    /// Bars both sides must have for a long blend.
    static let longBlendBars = 8.0
    /// Largest spread of beat intervals (relative to the beat) that still counts as steady.
    static let steadyBeat = 0.06
    static let verySteadyBeat = 0.04
    static let sungLikelihood: Float = 0.5
    /// Scores this far below the best are not considered.
    static let shortlistShare = 0.6

    struct Features: Sendable, Equatable {
        var beatSpread: Double
        var energyDifference: Double
        /// The quieter of the two sides, dBFS.
        var quieterSide: Float
        var outgoingSung: Bool
        var incomingSung: Bool
        var tempoDifference: Double
        var keyDistance: Int?
        /// Bars available on the side that has fewer.
        var bars: Double
    }

    func score(_ features: Features) -> Double? {
        let steady = features.beatSpread <= Self.steadyBeat
        let sung = features.outgoingSung || features.incomingSung
        switch self {
        case .smooth:
            return steady ? 0.5 : 1
        case .bassSwap:
            return steady ? 1 : nil
        case .longBlend:
            guard features.beatSpread <= Self.verySteadyBeat, features.bars >= Self.longBlendBars, !sung,
                  features.energyDifference <= 6, features.tempoDifference <= 0.04,
                  (features.keyDistance ?? 2) <= 1 else { return nil }
            return 1.2 - features.energyDifference * 0.05
        case .quickSwap:
            guard steady, features.quieterSide > -18 else { return nil }
            return 0.7 + (sung ? 0.4 : 0) + features.tempoDifference * 2
        case .filterSweep:
            guard steady else { return nil }
            return 0.75 + Double(features.keyDistance ?? 0) * 0.1 + (features.outgoingSung ? 0.2 : 0)
        }
    }

    /// Blend length before the planner shortens it. `standard` is the usual four bars.
    func duration(standard: Double, barSeconds: Double) -> Double {
        guard barSeconds.isFinite, barSeconds > 0 else { return standard }
        switch self {
        case .bassSwap, .filterSweep, .smooth: return standard
        case .longBlend: return max(standard, (Self.longestBlend / barSeconds).rounded(.down) * barSeconds)
        case .quickSwap: return min(standard, max(AutoMixPlanner.minimumOverlap, barSeconds * 2))
        }
    }

    /// The recipe for a pair. Without a seed, the standard one that fits.
    static func choose(_ features: Features, seed: UInt64?) -> AutoMixRecipe {
        let scored = allCases.compactMap { recipe in recipe.score(features).map { (recipe, $0) } }
        guard let seed else { return bassSwap.score(features) == nil ? .smooth : .bassSwap }
        let best = scored.map(\.1).max() ?? 0
        let shortlist = scored.filter { $0.1 >= best * shortlistShare }
        // Seeded roulette: better fits are picked more often, and a pair always sounds the same.
        var point = Double(seed % 10_007) / 10_007 * shortlist.reduce(0) { $0 + $1.1 }
        for (recipe, score) in shortlist {
            if point < score { return recipe }
            point -= score
        }
        return shortlist.last?.0 ?? .smooth
    }

    /// DJB2 over both ids: stable across launches, unlike `Hasher`.
    static func seed(outgoing: String, incoming: String) -> UInt64 {
        "\(outgoing)|\(incoming)".utf8.reduce(UInt64(5381)) { ($0 &<< 5) &+ $0 &+ UInt64($1) }
    }
}

// MARK: - Where the music starts and ends

nonisolated extension AutoMixPlanner {
    /// A tail under this level that keeps falling is a fade-out already handing over.
    static let fadeOutDB: Float = -30
    /// How fast a tail must fall, in dB per second, to count as a fade-out.
    static let fadeOutSlope: Double = 1
    /// Analysis left after a trim, so a blend can still be planned on it.
    static let minimumMusicAfterTrim: Double = 4

    /// Seconds to leave out at the end of the outgoing track: silence, plus the faint end
    /// of a fade-out. A quiet ending that holds its level is music and stays.
    static func outgoingTrim(_ analysis: AutoMixAnalysis?) -> Double {
        guard let analysis else { return 0 }
        let silence = trailingSilence(analysis)
        let levels = analysis.energyDB.prefix(analysis.energyDB.count - silentTailWindows(analysis))
        let faint = Array(levels.reversed().prefix { $0 < fadeOutDB }.reversed())
        var trim = silence
        if faint.count >= 4, let first = faint.first, let last = faint.last,
           Double(first - last) / (Double(faint.count - 1) * 0.5) >= fadeOutSlope {
            trim += Double(faint.count) * 0.5
        }
        return min(trim, maximumOutgoingTrim, max(0, analysis.analyzedSeconds - minimumMusicAfterTrim))
    }

    static func silentTailWindows(_ analysis: AutoMixAnalysis) -> Int {
        analysis.energyDB.reversed().prefix { $0 < silenceDB }.count
    }

    /// Largest blend that still fits in the engine's 30 s reservoir beside the trimmed
    /// tail and the skipped head; both tracks' halves of the blend are held at once.
    static func longestOverlap(trim: Double, skip: Double) -> Double {
        min(maximumOverlap, max(0, (28 - trim - skip) / 2.1))
    }
}

nonisolated extension AutoMixAnalysis {
    /// The same features with `head` and `tail` seconds left out. Times restart at the new
    /// beginning. `head` is a whole number of 0.5 s windows.
    func trimmed(head: Double = 0, tail: Double = 0) -> AutoMixAnalysis {
        guard head > 0 || tail > 0 else { return self }
        let first = min(energyDB.count, Int((head / 0.5).rounded()))
        let kept = max(0, analyzedSeconds - head - tail)
        let count = max(0, min(energyDB.count - first, Int((kept / 0.5).rounded())))
        func window(_ values: [Float]) -> [Float] { Array(values.dropFirst(first).prefix(count)) }
        func shift(_ times: [Double]?) -> [Double]? {
            times?.compactMap { $0 >= head && $0 - head <= kept ? $0 - head : nil }
        }
        func phase(_ value: Double, period: Double) -> Double {
            guard head > 0, period > 0 else { return value }
            let moved = (value - head).truncatingRemainder(dividingBy: period)
            return moved < 0 ? moved + period : moved
        }
        let barPeriod = (tempo?.beatPeriod ?? 0) * Double(downbeat?.beatsPerBar ?? 0)
        return AutoMixAnalysis(
            duration: max(0, duration - head - tail), analyzedSeconds: kept, sampleRate: sampleRate,
            tempo: tempo.map { TempoEstimate(bpm: $0.bpm, confidence: $0.confidence,
                                             beatPhaseSeconds: phase($0.beatPhaseSeconds, period: $0.beatPeriod)) },
            downbeat: downbeat.map { AutoMixDownbeat(phaseSeconds: phase($0.phaseSeconds, period: barPeriod),
                                                     beatsPerBar: $0.beatsPerBar, confidence: $0.confidence) },
            key: key, energyDB: window(energyDB), vocalLikelihood: vocalLikelihood.map(window),
            sections: sections.compactMap { section in
                let start = max(0, section.start - head), end = min(kept, section.end - head)
                return end > start ? AutoMixSection(start: start, end: end, kind: section.kind,
                                                    energyDB: section.energyDB) : nil
            },
            beatGrid: shift(beatGrid), barGrid: shift(barGrid), integratedLUFS: integratedLUFS, peakDB: peakDB)
    }

    /// Spread of the beat intervals relative to the beat, over the first or last `seconds`.
    /// Nil without enough tracked beats.
    func beatSpread(seconds: Double, atEnd: Bool) -> Double? {
        guard let beatGrid, beatGrid.count >= 5 else { return nil }
        let near = atEnd ? beatGrid.filter { $0 >= analyzedSeconds - seconds } : beatGrid.filter { $0 <= seconds }
        let intervals = zip(near.dropFirst(), near).map { $0 - $1 }
        guard intervals.count >= 4 else { return nil }
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        guard mean > 0 else { return nil }
        let variance = intervals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(intervals.count)
        return variance.squareRoot() / mean
    }
}

// MARK: - Final check

nonisolated extension AutoMixPlanner {
    /// Beats this far apart are heard as a flam, so the beat-matched blend is dropped.
    static let maximumPhaseError: Double = 0.06

    /// Mean distance between the beats of both tracks while the incoming one is stretched.
    /// Nil when fewer than three beats can be compared.
    ///
    /// The sparser set is measured against the denser one, so a half-time pair passes.
    static func phaseError(outgoingBeats: [Double], incomingBeats: [Double], blendStart: Double,
                           overlap: Double, incomingStart: Double, rate: Double) -> Double? {
        guard rate > 0, let gridEnd = outgoingBeats.last else { return nil }
        // TempoStretch starts easing back to the original tempo at 70 %.
        let end = min(blendStart + overlap * 0.7, gridEnd)
        let incoming = incomingBeats.filter { $0 >= incomingStart }
            .map { blendStart + ($0 - incomingStart) / rate }
        guard let incomingEnd = incoming.last else { return nil }
        let span = blendStart...max(blendStart, min(end, incomingEnd))
        let a = outgoingBeats.filter(span.contains), b = incoming.filter(span.contains)
        let (sparse, dense) = a.count <= b.count ? (a, incoming) : (b, outgoingBeats)
        guard sparse.count >= 3 else { return nil }
        let total = sparse.reduce(0) { sum, beat in sum + (dense.map { abs($0 - beat) }.min() ?? 0) }
        return total / Double(sparse.count)
    }
}
