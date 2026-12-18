// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import Testing
@testable import Luma

@Suite("Replay milestones")
struct ReplayMilestoneTests {
    private func listen(_ day: Int, minutes: Double = 3, artist: String) -> ReplayMilestone.Listen {
        .init(date: Date(timeIntervalSince1970: Double(day) * 86_400), seconds: minutes * 60, artistID: artist)
    }

    @Test func recordsTheDayEachThresholdWasCrossed() {
        // 100 plays of 12 minutes by 25 artists, one a day, given out of order.
        let listens = (1...100).map { listen($0, minutes: 12, artist: "a\($0 % 25)") }.shuffled()
        let reached = ReplayMilestone.reached(by: listens)
        func day(_ id: String) -> Int? {
            reached.first { $0.id == id }.map { Int($0.achieved.timeIntervalSince1970 / 86_400) }
        }
        #expect(day("artists-25") == 25)
        #expect(day("minutes-1000") == 84) // 84 × 12 = 1008 minutes
        #expect(day("plays-100") == 100)
        #expect(day("minutes-5000") == nil)
        // Newest first.
        #expect(reached.map(\.achieved) == reached.map(\.achieved).sorted(by: >))
    }

    @Test func oneListenCanCrossSeveralThresholdsAtOnce() {
        let reached = ReplayMilestone.reached(by: [listen(1, minutes: 6_000, artist: "a")])
        #expect(reached.map(\.id).sorted() == ["minutes-1000", "minutes-5000"])
    }

    @Test func nothingWithoutListening() {
        #expect(ReplayMilestone.reached(by: []).isEmpty)
    }
}
