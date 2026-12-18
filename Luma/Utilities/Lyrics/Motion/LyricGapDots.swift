// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
// Independent implementation from docs/clean-room/LYRIC_MOTION_SPEC.md.

import Foundation

/// The three-dot indicator shown during an instrumental gap.
nonisolated struct LyricGapDots: Equatable, Sendable {
    /// Opacity of each dot, exactly `dotCount` values in 0…1.
    var dotLevels: [Double]
    /// Scale of the whole dot group; 1 is rest.
    var groupScale: Double
    /// Opacity of the whole dot group, 0…1.
    var groupOpacity: Double

    /// Number of dots; one per third of the visible window.
    static let dotCount = 3
    /// Delay (ms) after a non-intro gap starts, so the previous line can finish releasing.
    static let leadIn: Double = 400
    /// Delay (ms) for an intro gap; nothing needs to release first.
    static let introLeadIn: Double = 0
    /// Length (ms) of the closing pulse at the end of the gap.
    static let finale: Double = 900
    /// Shortest visible window (ms) worth showing; anything shorter stays at rest.
    static let minimumVisible: Double = 1200
    /// Duration (ms) of the group fade-in.
    static let fadeInDuration: Double = 350
    /// Opacity of a dot that has entered but not started filling.
    static let dotFloor = 0.25
    /// Per-dot delay (ms) of the staggered entrance.
    static let entranceStagger: Double = 120
    /// Duration (ms) of each dot's entrance.
    static let entranceDuration: Double = 500
    /// Peak extra scale of the breathing motion (10 %).
    static let breathAmplitude = 0.10
    /// Target breathing period (ms); adjusted so whole cycles fit the visible window.
    static let breathPeriod: Double = 3000
    /// Group scale at the top of the finale pulse.
    static let finalePeakScale = 1.18
    /// Fraction of the finale spent rising to the peak.
    static let finalePeakFraction = 0.6
    /// Group scale at the very end of the finale.
    static let finaleEndScale = 0.4

    /// Hidden, unscaled, all dots empty.
    static let rest = LyricGapDots(
        dotLevels: Array(repeating: 0, count: dotCount),
        groupScale: 1,
        groupOpacity: 0
    )

    static func sample(
        elapsed: Double,
        duration: Double,
        isIntro: Bool,
        allowsMotion: Bool = true
    ) -> LyricGapDots {
        guard elapsed.isFinite, duration.isFinite else { return .rest }
        let lead = isIntro ? introLeadIn : leadIn
        let visible = duration - lead - finale
        guard elapsed >= lead, elapsed < duration, visible >= minimumVisible else { return .rest }

        let t = elapsed - lead
        let fade = LyricMotionEasing.smoothstep(0, fadeInDuration, t)

        if t >= visible {
            return finaleSample(progress: (t - visible) / finale, fade: fade, allowsMotion: allowsMotion)
        }

        let third = visible / Double(dotCount)
        var levels: [Double] = []
        levels.reserveCapacity(dotCount)
        for k in 0..<dotCount {
            let entranceStart = Double(k) * entranceStagger
            let entrance = LyricMotionEasing.smoothstep(entranceStart, entranceStart + entranceDuration, t)
            let floor = dotFloor * entrance
            let thirdStart = Double(k) * third
            if t < thirdStart {
                levels.append(floor)
            } else {
                let fill = LyricMotionEasing.smoothstep(thirdStart, thirdStart + third, t)
                levels.append(floor + (1 - floor) * fill)
            }
        }

        var scale = 1.0
        if allowsMotion {
            let cycles = max(1, (visible / breathPeriod).rounded())
            let period = visible / cycles
            scale = 1 + breathAmplitude * (1 - cos(2 * Double.pi * t / period)) / 2
        }

        return LyricGapDots(dotLevels: levels, groupScale: scale, groupOpacity: fade)
    }

    private static func finaleSample(progress f: Double, fade: Double, allowsMotion: Bool) -> LyricGapDots {
        let levels = Array(repeating: 1.0, count: dotCount)
        if f < finalePeakFraction {
            let rise = LyricMotionEasing.easeOutCubic(f / finalePeakFraction)
            let scale = allowsMotion ? 1 + (finalePeakScale - 1) * rise : 1
            return LyricGapDots(dotLevels: levels, groupScale: scale, groupOpacity: fade)
        }
        let fall = LyricMotionEasing.easeInCubic((f - finalePeakFraction) / (1 - finalePeakFraction))
        let scale = allowsMotion ? finalePeakScale + (finaleEndScale - finalePeakScale) * fall : 1
        return LyricGapDots(dotLevels: levels, groupScale: scale, groupOpacity: fade * (1 - fall))
    }
}
