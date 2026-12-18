// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

nonisolated enum LyricPresentationClock {
    /// Small transport quantization corrections settle across frames instead of snapping glyphs.
    static func reconcile(sampleMs: Int, expectedMs: Int, seeking: Bool) -> Int {
        let correction = sampleMs - expectedMs
        guard !seeking, abs(correction) <= 100 else { return sampleMs }
        // Running behind the audio reads as late lyrics, so catch up faster than
        // an early clock is pulled back.
        return expectedMs + min(max(2, correction / 4), max(-2, correction))
    }

    /// When the transport read this position. A published position is already old
    /// by the time a view sees it; extrapolating from "now" left lyrics behind.
    static func sampledAt(positionMs: Int, samplePositionMs: Int?, sampleTime: Double?,
                          now: Double) -> Double {
        guard let sampleTime, samplePositionMs == positionMs, now - sampleTime >= 0,
              now - sampleTime <= 1 else { return now }
        return sampleTime
    }

    static func time(sampleMs: Int, sampledAt: Double, now: Double, advancing: Bool,
                     previousMs: Int? = nil, predictionLimitMs: Int = 80) -> Int {
        let predictionMs = advancing && now.isFinite && sampledAt.isFinite
            ? Int(min(Double(predictionLimitMs), max(0, (now - sampledAt) * 1000))) : 0
        return max(sampleMs + predictionMs, previousMs ?? sampleMs)
    }
}
