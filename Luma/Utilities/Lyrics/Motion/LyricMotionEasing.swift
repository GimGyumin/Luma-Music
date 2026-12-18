// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
// Independent implementation from docs/clean-room/LYRIC_MOTION_SPEC.md.

import Foundation

/// Shared public-domain easing curves used by the lyric motion types.
nonisolated enum LyricMotionEasing {
    /// Clamps `x` to 0…1. Non-finite input yields 0.
    static func clamp01(_ x: Double) -> Double {
        guard x.isFinite else { return 0 }
        return min(1, max(0, x))
    }

    /// Hermite smoothstep: 0 at `edge0`, 1 at `edge1`, 3t² − 2t³ in between.
    static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        guard edge1 != edge0 else { return x < edge0 ? 0 : 1 }
        let t = clamp01((x - edge0) / (edge1 - edge0))
        return t * t * (3 - 2 * t)
    }

    /// Cubic ease-out: 1 − (1 − t)³ on clamped `t`.
    static func easeOutCubic(_ t: Double) -> Double {
        let u = 1 - clamp01(t)
        return 1 - u * u * u
    }

    /// Cubic ease-in: t³ on clamped `t`.
    static func easeInCubic(_ t: Double) -> Double {
        let c = clamp01(t)
        return c * c * c
    }
}
