// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Testing
@testable import Luma

@Suite("ListeningProfile")
struct ListeningProfileTests {
    /// Deterministic generator so ordering assertions do not depend on the system RNG.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private func history(plays: Int, completion: Double, skips: Int, daysAgo: Double) -> TrackListenHistory {
        var value = TrackListenHistory()
        let date = Date().addingTimeInterval(-daysAgo * 86_400)
        for _ in 0..<plays {
            value.record(completion: completion, skipped: skips > 0, seconds: 120, at: date)
        }
        return value
    }

    @Test func completionUsesListenedFractionAndFallsBackToTheFlag() {
        #expect(ListeningProfile.completion(durationListened: 150, trackDuration: 300, wasCompleted: false) == 0.5)
        #expect(ListeningProfile.completion(durationListened: 400, trackDuration: 300, wasCompleted: true) == 1)
        #expect(ListeningProfile.completion(durationListened: 30, trackDuration: 0, wasCompleted: true) == 1)
        #expect(ListeningProfile.completion(durationListened: 30, trackDuration: 0, wasCompleted: false) == 0)
    }

    @Test func skipNeedsEarlyAbandonment() {
        #expect(ListeningProfile.isSkip(completion: 0.2, wasCompleted: false))
        #expect(!ListeningProfile.isSkip(completion: 0.8, wasCompleted: false))
        #expect(!ListeningProfile.isSkip(completion: 0.1, wasCompleted: true))
    }

    @Test func unknownTracksKeepTheNeutralWeight() {
        #expect(ListeningProfile.weight(nil) == 1)
        #expect(ListeningProfile.weight(TrackListenHistory()) == 1)
    }

    @Test func recentlyPlayedTracksYieldToOnesLeftAloneForAWhile() {
        // Same play history, different last-heard date: the shelf must not keep re-offering what
        // was just played, so the long-unheard copy outweighs it.
        let today = history(plays: 4, completion: 1, skips: 0, daysAgo: 0)
        let threeDays = history(plays: 4, completion: 1, skips: 0, daysAgo: 3)
        let fiveWeeks = history(plays: 4, completion: 1, skips: 0, daysAgo: 35)
        #expect(ListeningProfile.weight(today) < ListeningProfile.weight(threeDays))
        #expect(ListeningProfile.weight(threeDays) < ListeningProfile.weight(fiveWeeks))
    }

    @Test func completedTracksOutweighSkippedOnes() {
        let loved = history(plays: 6, completion: 1, skips: 0, daysAgo: 20)
        let skipped = history(plays: 6, completion: 0.1, skips: 6, daysAgo: 1)
        #expect(ListeningProfile.weight(loved) > ListeningProfile.weight(skipped))
        #expect(ListeningProfile.weight(skipped) < 1)
    }

    @Test func weightedOrderKeepsEveryTrackExactlyOnce() {
        var generator = Seeded(state: 7)
        let items = (0..<40).map(String.init)
        let ordered = ListeningProfile.weightedOrder(items, using: &generator) { item in
            Double(item.count % 5) + 0.5
        }
        #expect(ordered.count == items.count)
        #expect(Set(ordered) == Set(items))
    }

    @Test func weightedOrderIsDeterministicForOneSeed() {
        var first = Seeded(state: 99)
        var second = Seeded(state: 99)
        let items = ["a", "b", "c", "d", "e"]
        let orderA = ListeningProfile.weightedOrder(items, using: &first) { $0 == "a" ? 4 : 1 }
        let orderB = ListeningProfile.weightedOrder(items, using: &second) { $0 == "a" ? 4 : 1 }
        #expect(orderA == orderB)
    }

    @Test func aStronglyFavouredTrackSurfacesFirst() {
        var generator = Seeded(state: 3)
        var hits = 0
        for _ in 0..<200 {
            let order = ListeningProfile.weightedOrder(["loved", "skipped"], using: &generator) {
                $0 == "loved" ? 6 : 0.3
            }
            if order.first == "loved" { hits += 1 }
        }
        #expect(hits > 150)
    }
}
