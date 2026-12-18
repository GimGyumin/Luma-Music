// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Where a track's applied gain came from. Reported instead of guessing: a track with only
/// OpenSubsonic `replaygain_fallback_gain` is not the same measurement as a tag written by a
/// ReplayGain scanner, and an album-mode gain that fell back to the track tags is not album gain.
nonisolated enum ReplayGainSource: String, Sendable, Equatable {
    case none = "None"
    case track = "Track"
    case album = "Album"
    case fallback = "Fallback"
}

/// Result of a loudness-normalisation calculation: the gain actually sent to the audio unit, plus
/// what produced it.
nonisolated struct ReplayGainPlan: Sendable, Equatable {
    let gainDB: Float
    let source: ReplayGainSource
    /// True when the peak limit reduced the gain to keep the output below full scale.
    let clippingPrevented: Bool
    /// The peak the limit used, as a fraction of full scale (ReplayGain or iTunNORM scale).
    let peak: Double?
}

/// ReplayGain calculation, kept apart from the audio graph so it can be reasoned about and tested
/// without an `AVAudioEngine`.
///
/// The formula and the peak rule follow the original ReplayGain proposal and Rockbox's
/// implementation: the tag is the gain that brings the track to the reference level, and when
/// clipping prevention is on, the applied gain may never lift the loudest sample above full scale,
/// so `gain ≤ 1/peak`. Album mode exists so a record keeps its internal dynamics; falling back to
/// track gain when album tags are missing is therefore reported as `fallback`, not as `album`.
nonisolated enum ReplayGainNormalization {
    /// Reference level assumed by the tags themselves; no re-referencing is applied here.
    static let maximumGainDB: Float = 24
    static let minimumGainDB: Float = -96

    static func plan(
        enabled: Bool,
        mode: ReplayGainMode,
        preAmp: Double,
        preventClipping: Bool,
        trackGain: Double?,
        trackPeak: Double?,
        albumGain: Double?,
        albumPeak: Double?,
        baseGain: Double?,
        fallbackGain: Double?
    ) -> ReplayGainPlan {
        guard enabled else {
            return ReplayGainPlan(gainDB: 0, source: .none, clippingPrevented: false, peak: nil)
        }

        let selectedGain: Double?
        let selectedPeak: Double?
        let otherPeak: Double?
        let source: ReplayGainSource
        switch mode {
        case .track:
            selectedGain = trackGain
            selectedPeak = trackPeak
            otherPeak = albumPeak
            source = .track
        case .album:
            selectedGain = albumGain
            selectedPeak = albumPeak
            otherPeak = trackPeak
            source = .album
        }

        let gainDB: Double
        let effectiveSource: ReplayGainSource
        let peak: Double?
        if let selectedGain {
            gainDB = selectedGain
            effectiveSource = source
            // Either peak is a real measurement of the same master; when the selected mode's peak
            // is missing, the other mode's peak still bounds the output better than no bound.
            peak = [selectedPeak, otherPeak].compactMap { $0 }.first { $0.isFinite && $0 > 0 }
        } else if let fallbackGain {
            gainDB = fallbackGain
            effectiveSource = .fallback
            // No peak is published alongside `replaygain_fallback_gain`; limiting on a guessed
            // peak would attenuate tracks for no measured reason.
            peak = nil
        } else {
            // No gain data at all — play untouched. Pre-amp is NOT applied.
            return ReplayGainPlan(gainDB: 0, source: .none, clippingPrevented: false, peak: nil)
        }

        let totalDB = gainDB + (baseGain ?? 0.0) + preAmp
        let linear = pow(10.0, totalDB / 20.0)
        guard linear.isFinite, linear > 0 else {
            return ReplayGainPlan(gainDB: 0, source: .none, clippingPrevented: false, peak: nil)
        }

        var finalLinear = linear
        var clippingPrevented = false
        if preventClipping, let peak {
            let limit = 1.0 / peak
            if linear > limit {
                finalLinear = limit
                clippingPrevented = true
            }
        }

        let finalDB = 20.0 * log10(max(finalLinear, 0.0001))
        let clamped = Float(min(max(finalDB, Double(minimumGainDB)), Double(maximumGainDB)))
        return ReplayGainPlan(gainDB: clamped, source: effectiveSource,
                              clippingPrevented: clippingPrevented, peak: peak)
    }
}
