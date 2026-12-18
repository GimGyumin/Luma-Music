// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
// Independent implementation from docs/clean-room/LYRIC_MOTION_SPEC.md.

import Foundation

/// Spring parameters for scrolling the lyric list to the anchor line.
nonisolated enum LyricScrollSpring {
    /// Stiffness for a soft settle after a seek or inside a gap.
    static let settleStiffness: Double = 100
    /// Damping for a soft settle after a seek or inside a gap.
    static let settleDamping: Double = 20
    /// Stiffness for the final move at the end of the song.
    static let endStiffness: Double = 150
    /// Damping for the final move at the end of the song.
    static let endDamping: Double = 24
    /// Line interval (ms) at or below which lines get the snappiest spring.
    static let fastInterval: Double = 150
    /// Line interval (ms) at or above which lines get the calmest spring.
    static let slowInterval: Double = 900
    /// Stiffness for slow lines.
    static let baseStiffness: Double = 160
    /// Extra stiffness added for the fastest lines.
    static let extraStiffness: Double = 80
    /// Damping ratio factor; 2·√k is critical, 1.9 is slightly under-damped.
    static let dampingFactor: Double = 1.9

    static func parameters(
        seeking: Bool,
        inGap: Bool = false,
        lineIntervalMs: Double?,
        atEnd: Bool = false
    ) -> (stiffness: Double, damping: Double) {
        if seeking || inGap { return (settleStiffness, settleDamping) }
        if atEnd { return (endStiffness, endDamping) }
        guard let interval = lineIntervalMs, interval.isFinite else {
            return (settleStiffness, settleDamping)
        }
        let clamped = min(slowInterval, max(fastInterval, interval))
        let u = LyricMotionEasing.smoothstep(slowInterval, fastInterval, clamped)
        let stiffness = baseStiffness + extraStiffness * u
        return (stiffness, dampingFactor * stiffness.squareRoot())
    }
}
