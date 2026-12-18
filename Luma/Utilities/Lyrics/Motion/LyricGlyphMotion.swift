// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
// Independent implementation from docs/clean-room/LYRIC_MOTION_SPEC.md.

import Foundation

/// Per-glyph lift and emphasis for word-synced lyrics.
nonisolated struct LyricGlyphMotion: Equatable, Sendable {
    /// Upward offset in points.
    var lift: Double = 0
    /// Horizontal offset in points.
    var shiftX: Double = 0
    /// Glyph scale; 1 is rest.
    var scale: Double = 1
    /// Glow intensity, 0…1.
    var glow: Double = 0
    /// Glow radius in points.
    var glowRadius: Double = 0

    static let rest = LyricGlyphMotion()

    // MARK: Base lift

    /// Shortest rise duration (ms), so very short words still lift smoothly.
    static let minimumRiseSpan: Double = 800
    /// Lead-vocal rise as a fraction of the font size.
    static let leadRiseFraction: Double = 0.06
    /// Background-vocal rise as a fraction of the font size; smaller text lifts more.
    static let backgroundRiseFraction: Double = 0.09

    // MARK: Emphasis eligibility

    /// Shortest word duration (ms) that earns emphasis.
    static let emphasisMinimumDuration: Double = 1100
    /// Fewest non-whitespace characters for a non-CJK word to earn emphasis.
    static let emphasisMinimumLength = 2
    /// Most non-whitespace characters for a non-CJK word to earn emphasis.
    static let emphasisMaximumLength = 8

    // MARK: Emphasis envelope

    /// Shortest emphasis envelope span (ms).
    static let emphasisMinimumSpan: Double = 1100
    /// Span (ms) at which the strength coefficient reaches its base value.
    static let strengthReferenceSpan: Double = 1500
    /// Strength coefficient at the reference span.
    static let strengthBase: Double = 0.5
    /// Upper bound of the emphasis strength.
    static let strengthCap: Double = 1.1
    /// Strength multiplier for the last word of a line.
    static let lastWordStrengthBoost: Double = 1.35
    /// Envelope length multiplier for the last word of a line.
    static let lastWordLengthBoost: Double = 1.15
    /// Fraction of the envelope used to stagger glyphs left to right.
    static let glyphStaggerFraction: Double = 0.35
    /// Peak extra scale per unit of strength.
    static let scaleGain: Double = 0.08
    /// Horizontal fan-out per glyph, per unit of strength, as a fraction of font size.
    static let spreadGain: Double = 0.025
    /// Extra lift per unit of strength, as a fraction of font size.
    static let liftGain: Double = 0.02
    /// Span (ms) at which the glow coefficient reaches its base value.
    static let glowReferenceSpan: Double = 2500
    /// Glow coefficient at the reference span.
    static let glowBase: Double = 0.4
    /// Upper bound of the glow intensity.
    static let glowCap: Double = 0.75
    /// Glow radius per unit of glow, as a fraction of font size.
    static let glowRadiusGain: Double = 0.35
    /// Upper bound of the glow radius, as a fraction of font size.
    static let glowRadiusCap: Double = 0.28

    // MARK: Rest time

    /// Shortest word duration (ms) used when computing the rest time.
    static let restMinimumSpan: Double = 1000
    /// Multiple of the word span after its end before motion is guaranteed settled.
    static let restSpanMultiplier: Double = 1.5
    /// Extra settle margin (ms).
    static let restMargin: Double = 800

    // MARK: - API

    /// Time after which every sample equals its final rest value.
    static func restTime(start: Double, end: Double) -> Double {
        end + restSpanMultiplier * max(restMinimumSpan, end - start) + restMargin
    }

    static func qualifiesForEmphasis(text: String, duration: Double) -> Bool {
        guard duration.isFinite, duration >= emphasisMinimumDuration else { return false }
        if containsCJK(text) { return true }
        let length = text.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) }
        return (emphasisMinimumLength...emphasisMaximumLength).contains(length)
    }

    /// True if any scalar is a CJK ideograph (incl. Extension A), Hangul syllable, Hiragana or Katakana.
    static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040...0x30FF, // Hiragana, Katakana
                 0x3400...0x9FFF, // CJK Unified Ideographs Extension A … CJK Unified Ideographs
                 0xAC00...0xD7AF: // Hangul Syllables
                return true
            default:
                return false
            }
        }
    }

    static func sample(
        time: Double,
        start: Double,
        end: Double,
        fontSize: Double,
        glyphIndex: Int,
        glyphCount: Int,
        emphasized: Bool,
        isLastWord: Bool,
        isBackgroundVocal: Bool,
        allowsMotion: Bool,
        emphasisStart: Double? = nil,
        emphasisEnd: Double? = nil
    ) -> LyricGlyphMotion {
        guard allowsMotion,
              time.isFinite, start.isFinite, end.isFinite, fontSize.isFinite,
              emphasisStart?.isFinite ?? true, emphasisEnd?.isFinite ?? true
        else { return .rest }

        var motion = LyricGlyphMotion()
        let riseSpan = max(minimumRiseSpan, end - start)
        let riseHeight = (isBackgroundVocal ? backgroundRiseFraction : leadRiseFraction) * fontSize
        motion.lift = riseHeight * LyricMotionEasing.easeOutCubic((time - start) / riseSpan)

        guard emphasized else { return motion }

        let eStart = emphasisStart ?? start
        let eSpan = max(emphasisMinimumSpan, (emphasisEnd ?? end) - eStart)
        let baseStrength = min(strengthCap, strengthBase * (eSpan / strengthReferenceSpan).squareRoot())
        let strength = min(strengthCap, baseStrength * (isLastWord ? lastWordStrengthBoost : 1))
        let envelopeLength = eSpan * (isLastWord ? lastWordLengthBoost : 1)
        let delay = glyphStaggerFraction * envelopeLength * Double(glyphIndex) / Double(max(1, glyphCount))
        let progress = LyricMotionEasing.clamp01((time - eStart - delay) / envelopeLength)
        let envelope: Double
        if progress <= 0 || progress >= 1 {
            envelope = 0
        } else {
            let s = sin(Double.pi * progress)
            envelope = s * s
        }

        motion.scale = 1 + scaleGain * strength * envelope
        motion.shiftX = -(Double(glyphCount) / 2 - Double(glyphIndex)) * spreadGain * strength * envelope * fontSize
        motion.lift += liftGain * strength * envelope * fontSize
        motion.glow = envelope * min(glowCap, glowBase * (eSpan / glowReferenceSpan).squareRoot())
        motion.glowRadius = min(glowRadiusCap, motion.glow * glowRadiusGain) * fontSize
        return motion
    }
}
