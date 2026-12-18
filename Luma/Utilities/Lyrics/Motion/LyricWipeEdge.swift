// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
// Independent implementation from docs/clean-room/LYRIC_MOTION_SPEC.md.

import Foundation

/// Position of the karaoke fill edge across a word.
nonisolated enum LyricWipeEdge {
    /// Smallest divisor (ms), so a zero-length word fills instantly instead of dividing by zero.
    static let minimumDuration: Double = 1

    /// Linear sweep from 0 to `width`, clamped to `[−feather, width + feather]`.
    /// Non-finite input returns the unfilled edge `−feather`.
    static func position(time: Double, start: Double, end: Double, width: Double, feather: Double) -> Double {
        guard time.isFinite, start.isFinite, end.isFinite, width.isFinite, feather.isFinite else {
            return feather.isFinite ? -feather : 0
        }
        let raw = (time - start) / max(minimumDuration, abs(end - start)) * width
        return min(width + feather, max(-feather, raw))
    }
}
