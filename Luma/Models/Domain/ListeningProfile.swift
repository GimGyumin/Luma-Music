// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// What local playback history says about one recording.
///
/// Built from `PlaybackEvent` rows already recorded on device: how often the track was
/// started, how often it reached the end, how often it was abandoned early, and when it
/// was last heard. Nothing leaves the device and no server field is required — a library
/// without play counts still gets useful weighting from the events Luma records itself.
nonisolated struct TrackListenHistory: Sendable, Equatable {
    var plays = 0
    var completions = 0
    var skips = 0
    var seconds: TimeInterval = 0
    var lastPlayed: Date?

    var completionRate: Double { plays > 0 ? Double(completions) / Double(plays) : 0 }
    var skipRate: Double { plays > 0 ? Double(skips) / Double(plays) : 0 }
    var hasHistory: Bool { plays > 0 }

    mutating func record(completion: Double, skipped: Bool, seconds: TimeInterval, at date: Date) {
        plays += 1
        if completion >= 0.9 { completions += 1 }
        if skipped { skips += 1 }
        self.seconds += max(0, seconds)
        lastPlayed = max(lastPlayed ?? date, date)
    }
}

/// Turns local listening history into shuffle weights.
///
/// Luma's online shuffle stays uniformly random by product decision. Offline shuffle
/// draws from the downloads only, where a plain `shuffled()` repeats the same few tracks
/// round after round; weighting by completion and skip records, with a recency decay that
/// favours what has not been heard for a while, keeps that shelf useful without changing
/// what is offline.
nonisolated enum ListeningProfile {
    /// Fraction of a track actually heard. Falls back to the completion flag when the
    /// server never reported a duration.
    static func completion(durationListened: TimeInterval, trackDuration: TimeInterval,
                           wasCompleted: Bool) -> Double {
        guard trackDuration > 0 else { return wasCompleted ? 1 : 0 }
        return min(1, max(0, durationListened / trackDuration))
    }

    /// Playback counted as a skip: abandoned before half of the track played.
    static func isSkip(completion: Double, wasCompleted: Bool) -> Bool {
        !wasCompleted && completion < 0.5
    }

    /// Weight for one track. A track with no history keeps the neutral weight, so a new
    /// library shuffles exactly as before.
    static func weight(_ history: TrackListenHistory?, now: Date = Date()) -> Double {
        guard let history, history.hasHistory else { return 1 }
        let plays = 1 + min(2.5, log2(1 + Double(history.plays)))
        let completion = 0.25 + 1.5 * history.completionRate
        let skips = 1 - min(0.75, 0.9 * history.skipRate)
        let freshness: Double
        if let last = history.lastPlayed {
            // Recency runs downward: a track heard today sits at the floor (0.35) and climbs
            // with every day it has been left alone, reaching 0.675 at three weeks and 0.9 at
            // about two months. The previous curve did the opposite — 1.0 for today and 0.567
            // at six weeks — which pulled the same songs forward on every shuffle.
            let days = max(0, now.timeIntervalSince(last)) / 86_400
            freshness = 0.35 + 0.65 * (days / (days + 21))
        } else {
            freshness = 1
        }
        return min(6, max(0.05, plays * completion * skips * freshness))
    }

    /// Ordered copy of `items` by weighted sampling without replacement
    /// (Efraimidis–Spirakis keys): every item still appears, favourites simply surface
    /// earlier. Stable for a fixed generator, which is what the tests rely on.
    static func weightedOrder<T, G: RandomNumberGenerator>(
        _ items: [T], using generator: inout G, weight: (T) -> Double
    ) -> [T] {
        let keyed = items.enumerated().map { index, item -> (key: Double, index: Int, item: T) in
            let value = max(0.000_001, weight(item))
            let draw = Double.random(in: Double.leastNonzeroMagnitude..<1, using: &generator)
            return (pow(draw, 1 / value), index, item)
        }
        return keyed.sorted { lhs, rhs in
            lhs.key == rhs.key ? lhs.index < rhs.index : lhs.key > rhs.key
        }.map(\.item)
    }

    static func weightedOrder<T>(_ items: [T], weight: (T) -> Double) -> [T] {
        var generator = SystemRandomNumberGenerator()
        return weightedOrder(items, using: &generator, weight: weight)
    }
}
