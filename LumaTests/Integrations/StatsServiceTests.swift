// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
@testable import Luma

@Suite("StatsService")
struct StatsServiceTests {

    /// A stats service over a throwaway in-memory store.
    private func emptyService() throws -> StatsService {
        try StatsService(modelContainer: ModelContainer.luma(inMemory: true))
    }

    /// A listen stamped "now"; only the track id and server vary between tests.
    private func play(
        _ trackId: String = "track-1",
        on server: String = "server-A",
        title: String = "Test Track",
        artist: String = "Test Artist",
        heard: TimeInterval = 180,
        length: TimeInterval = 200,
        finished: Bool = true
    ) -> PlaybackEventDTO {
        PlaybackEventDTO(
            trackId: trackId, trackTitle: title,
            albumId: nil, albumTitle: nil,
            artistId: nil, artistName: artist,
            genre: nil, timestamp: Date(),
            durationListened: heard, trackDuration: length,
            wasCompleted: finished, serverId: server
        )
    }

    /// Records a listen for each `(trackId, server)` pair, in order.
    private func record(_ plays: [(String, String)], into stats: StatsService) async {
        for (trackId, server) in plays {
            await stats.recordPlayback(play(trackId, on: server))
        }
    }

    // MARK: recordPlayback

    @Test func recordingOneListen_storesOneEvent() async throws {
        let stats = try emptyService()

        await stats.recordPlayback(play(on: "srv-1"))

        let stored = await stats.eventCount(forServer: "srv-1")
        #expect(stored == 1)
    }

    @Test func recordingThreeListens_storesThreeEvents() async throws {
        let stats = try emptyService()

        await record([("t1", "srv-1"), ("t2", "srv-1"), ("t3", "srv-1")], into: stats)

        let stored = await stats.eventCount(forServer: "srv-1")
        #expect(stored == 3)
    }

    // MARK: eventCount

    @Test func countForUnknownServer_isZero() async throws {
        let stats = try emptyService()

        let stored = await stats.eventCount(forServer: "nonexistent")
        #expect(stored == 0)
    }

    // MARK: deleteAllEvents

    @Test func deletingAServer_emptiesOnlyThatServer() async throws {
        let stats = try emptyService()
        await record([("t1", "srv-A"), ("t2", "srv-A"), ("t3", "srv-B")], into: stats)

        await stats.deleteAllEvents(forServer: "srv-A")

        let remainingA = await stats.eventCount(forServer: "srv-A")
        let remainingB = await stats.eventCount(forServer: "srv-B")
        #expect(remainingA == 0)
        #expect(remainingB == 1)
    }

    @Test func deletingAnEmptyServer_changesNothing() async throws {
        let stats = try emptyService()

        await stats.deleteAllEvents(forServer: "nonexistent")

        let stored = await stats.eventCount(forServer: "nonexistent")
        #expect(stored == 0)
    }

    // MARK: Multi-server isolation

    @Test func countsAreKeptPerServer() async throws {
        let stats = try emptyService()
        await record([
            ("t1", "srv-A"), ("t2", "srv-A"),
            ("t3", "srv-B"), ("t4", "srv-B"), ("t5", "srv-B"),
        ], into: stats)

        let storedA = await stats.eventCount(forServer: "srv-A")
        let storedB = await stats.eventCount(forServer: "srv-B")
        #expect(storedA == 2)
        #expect(storedB == 3)
    }

    @Test func deletingOneServer_keepsTheOther() async throws {
        let stats = try emptyService()
        await stats.recordPlayback(play(on: "srv-A"))
        await stats.recordPlayback(play(on: "srv-B"))

        await stats.deleteAllEvents(forServer: "srv-A")

        let remainingA = await stats.eventCount(forServer: "srv-A")
        let remainingB = await stats.eventCount(forServer: "srv-B")
        #expect(remainingA == 0)
        #expect(remainingB == 1)
    }
}
