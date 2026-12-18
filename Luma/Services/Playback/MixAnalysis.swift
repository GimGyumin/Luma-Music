// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Tempo and beat phase measured from an onset envelope.
///
/// This is the smallest useful part of an AutoMix analysis: a transition can be placed on a
/// musical boundary instead of a wall-clock offset. It is deliberately not a "detect the
/// genre" model — nothing here is trained, and an unreliable estimate is reported as such
/// rather than guessed at.
nonisolated struct TempoEstimate: Sendable, Equatable, Codable {
    /// Beats per minute.
    let bpm: Double
    /// Rhythm evidence mapped to 0…1 by the analysis path that produced it.
    let confidence: Double
    /// Time from the first analysed sample to the first beat.
    let beatPhaseSeconds: Double

    var beatPeriod: Double { bpm > 0 ? 60 / bpm : 0 }

    /// Only a clear pulse in the playback range can influence a transition.
    var isReliable: Bool { confidence >= 0.4 && bpm >= 60 && bpm <= 200 }
}

/// Onset / tempo analysis over decoded mono samples.
///
/// Method (no model, no third-party dependency):
/// 1. log-energy per hop → half-wave-rectified flux. A log difference is used instead of a
///    linear one so a quiet passage contributes on the same scale as a loud one.
/// 2. comb score over fractional periods in the 70…180 BPM range: the onset envelope is
///    linearly interpolated at each period, because a 174 BPM beat (344.8 ms) is not a whole
///    number of 10 ms hops. An integer-lag autocorrelation misreports such tempos by an octave.
/// 3. the fastest period within 8 % of the best score wins (octave preference), matching what
///    a DJ means by "the pulse": a 174 BPM track is not an 87 BPM track.
/// 4. confidence is the peak's prominence above the mean score, not the raw autocorrelation:
///    smoothed noise correlates with itself at every lag, but has no peak.
/// 5. beat phase = the fractional comb offset with the largest onset mass.
nonisolated enum MixAnalysis {
    /// Onset envelope hop. 10 ms resolves a 16th note at 180 BPM.
    static let hopSeconds: Double = 0.01
    static let minimumBPM: Double = 70
    static let maximumBPM: Double = 180
    /// Period scan resolution, in seconds.
    static let periodStepSeconds: Double = 0.002

    /// Half-wave-rectified log-energy flux, one value per hop, normalised to its own peak.
    static func onsetEnvelope(
        samples: [Float],
        sampleRate: Double,
        hopSeconds: Double = MixAnalysis.hopSeconds
    ) -> [Float] {
        var previousLogEnergy: Double?
        let flux = rawOnsetEnvelope(
            samples: samples,
            sampleRate: sampleRate,
            hopSeconds: hopSeconds,
            previousLogEnergy: &previousLogEnergy
        )
        return normalizedOnsets(flux)
    }

    /// Un-normalised flux for one decode block, continuing from the previous block's last
    /// hop energy.
    ///
    /// `TrackEnvelopeAnalyzer` reads a file in 0.5 s buffers. Normalising each buffer on its
    /// own made every quiet half-second as loud as a chorus and inserted a 2 Hz amplitude
    /// pattern that is not in the music: a 174 BPM click track fragmented into 0.5 s blocks
    /// measured 180 BPM with full confidence, and that value is used to snap crossfades to a
    /// beat grid. Flux is therefore accumulated raw across the whole segment and normalised
    /// once at the end.
    ///
    /// `previousLogEnergy` carries the last hop of the previous block into this one, so the
    /// first hop of a continuation is compared with real audio instead of being dropped. The
    /// old block-boundary holes were themselves periodic at the block rate.
    static func rawOnsetEnvelope(
        samples: [Float],
        sampleRate: Double,
        hopSeconds: Double = MixAnalysis.hopSeconds,
        previousLogEnergy: inout Double?
    ) -> [Float] {
        guard sampleRate.isFinite, sampleRate > 0, !samples.isEmpty,
              hopSeconds.isFinite, hopSeconds > 0 else { return [] }
        let hop = hopFrames(sampleRate: sampleRate, hopSeconds: hopSeconds)
        let hopCount = samples.count / hop
        guard hopCount >= 1 else { return [] }

        var flux = [Float](repeating: 0, count: hopCount)
        for index in 0..<hopCount {
            let start = index * hop
            let end = min(samples.count, start + hop)
            var sum = 0.0
            for i in start..<end {
                let value = Double(samples[i])
                guard value.isFinite else { continue }
                sum += value * value
            }
            let logEnergy = log(sum / Double(max(1, end - start)) + 1e-12)
            if let previousLogEnergy {
                flux[index] = Float(max(0, logEnergy - previousLogEnergy))
            }
            previousLogEnergy = logEnergy
        }
        return flux
    }

    /// Samples per onset hop. The one definition every block reader uses, so a decode block
    /// boundary can never land on a different grid than the signal it continues.
    static func hopFrames(sampleRate: Double, hopSeconds: Double = MixAnalysis.hopSeconds) -> Int {
        guard sampleRate.isFinite, sampleRate > 0,
              hopSeconds.isFinite, hopSeconds > 0 else { return 1 }
        return max(1, Int((sampleRate * hopSeconds).rounded()))
    }

    /// Scale a flux series by its own peak. Empty or silent input is returned unchanged.
    static func normalizedOnsets(_ values: [Float]) -> [Float] {
        var peak: Float = 0
        for value in values where value.isFinite { peak = max(peak, value) }
        guard peak > 0 else { return values }
        var flux = values
        for index in flux.indices { flux[index] /= peak }
        return flux
    }

    /// Tempo and beat phase from an onset envelope produced by ``onsetEnvelope(samples:sampleRate:hopSeconds:)``.
    static func estimateTempo(
        onset: [Float],
        hopSeconds: Double = MixAnalysis.hopSeconds,
        minimumBPM: Double = MixAnalysis.minimumBPM,
        maximumBPM: Double = MixAnalysis.maximumBPM
    ) -> TempoEstimate? {
        guard onset.count >= 32, hopSeconds > 0, maximumBPM > minimumBPM else { return nil }
        let minimumPeriod = 60 / maximumBPM
        let maximumPeriod = 60 / minimumBPM
        guard maximumPeriod > minimumPeriod else { return nil }

        // A 10 ms hop cannot represent a 5 ms onset offset, so a fractional period drifts
        // between neighbouring bins. A 3-tap kernel spreads each onset over both, which keeps
        // the true period competitive with its integer-ish multiples (a 174 BPM pulse otherwise
        // scores higher at 2× its period).
        let raw = onset.map { $0.isFinite ? Double($0) : 0 }
        var values = raw
        if raw.count > 2 {
            for index in raw.indices {
                let left = raw[max(0, index - 1)]
                let right = raw[min(raw.count - 1, index + 1)]
                values[index] = 0.25 * left + 0.5 * raw[index] + 0.25 * right
            }
        }
        var periods: [Double] = []
        var scores: [Double] = []
        periods.reserveCapacity(Int((maximumPeriod - minimumPeriod) / periodStepSeconds) + 1)
        scores.reserveCapacity(periods.capacity)

        var period = minimumPeriod
        while period <= maximumPeriod {
            defer { period += periodStepSeconds }
            let lag = period / hopSeconds
            let firstIndex = Int(lag.rounded(.up)) + 1
            guard firstIndex < values.count else { continue }

            var dot = 0.0
            var left = 0.0
            var right = 0.0
            var index = firstIndex
            while index < values.count {
                let position = Double(index) - lag
                let lower = Int(position)
                let fraction = position - Double(lower)
                let upper = min(values.count - 1, lower + 1)
                let shifted = values[lower] * (1 - fraction) + values[upper] * fraction
                dot += values[index] * shifted
                left += values[index] * values[index]
                right += shifted * shifted
                index += 1
            }
            guard left > 0, right > 0 else { continue }
            periods.append(period)
            scores.append(dot / (left * right).squareRoot())
        }

        guard let maximumScore = scores.max(), maximumScore > 0.2 else { return nil }

        // Fastest period within 8 % of the best: resolves a 174 BPM pulse that also fits
        // every second beat at 87 BPM.
        let chosenIndex = scores.firstIndex(where: { $0 >= maximumScore * 0.92 }) ?? 0
        var chosenScore = scores[chosenIndex]
        var chosenPeriod = periods[chosenIndex]

        // Parabolic refinement in period space.
        if chosenIndex > 0, chosenIndex + 1 < scores.count {
            let left = scores[chosenIndex - 1]
            let centre = scores[chosenIndex]
            let right = scores[chosenIndex + 1]
            let denominator = left - 2 * centre + right
            if abs(denominator) > 1e-9 {
                let offset = 0.5 * (left - right) / denominator
                if abs(offset) <= 1 {
                    let step = periods[chosenIndex + 1] - periods[chosenIndex]
                    chosenPeriod += offset * step
                    chosenScore = max(chosenScore, centre - abs(offset) * 0.05)
                }
            }
        }

        guard chosenPeriod > 0 else { return nil }
        let bpm = min(max(60 / chosenPeriod, minimumBPM), maximumBPM)

        // Beat phase: fractional comb offset with the largest onset mass.
        let lag = chosenPeriod / hopSeconds
        let phaseCount = max(1, Int(lag.rounded()))
        let step = max(1, Int(lag.rounded()))
        var bestPhase = 0
        var bestMass = -1.0
        for phase in 0..<phaseCount {
            var mass = 0.0
            var index = phase
            while index < values.count {
                mass += values[index]
                index += step
            }
            if mass > bestMass {
                bestMass = mass
                bestPhase = phase
            }
        }

        var scoreSum = 0.0
        for score in scores { scoreSum += score }
        let meanScore = scores.isEmpty ? 0 : scoreSum / Double(scores.count)
        let prominence = chosenScore - meanScore
        let confidence = min(1, max(0, (prominence - 0.05) / 0.35))

        return TempoEstimate(
            bpm: bpm,
            confidence: confidence,
            beatPhaseSeconds: Double(bestPhase) * hopSeconds
        )
    }

    /// Whole-beat length closest to a requested fade, when that is musically exact enough.
    ///
    /// Rockbox treats the crossfade duration as a fixed number of milliseconds; DJ practice is
    /// to blend over whole beats. Snapping is only allowed inside `tolerance` so the user's
    /// setting is never meaningfully changed, and a missing or unreliable estimate returns the
    /// requested value untouched.
    static func beatAlignedDuration(
        _ requested: Double,
        tempo: TempoEstimate?,
        minimum: Double,
        tolerance: Double = 0.25
    ) -> Double {
        guard let tempo, tempo.isReliable, requested >= minimum else { return requested }
        let period = tempo.beatPeriod
        guard period > 0 else { return requested }
        let beats = max(1, (requested / period).rounded())
        let snapped = beats * period
        guard snapped >= minimum, abs(snapped - requested) <= tolerance else { return requested }
        return snapped
    }
}
