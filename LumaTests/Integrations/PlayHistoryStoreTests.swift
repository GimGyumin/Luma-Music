// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import SwiftData
import Testing
@testable import Luma

/// Phase 2: queue history is durable, per account, idempotent per playback
/// occurrence, and independent of the queue.
@MainActor
@Suite("Play history store", .serialized)
struct PlayHistoryStoreTests {
    private func song(_ id: String) -> DisplayableSong {
        DisplayableSong(id: id, title: "Title \(id)", artist: "Artist", albumId: "album", albumName: "Album",
                        duration: 200, coverArtId: "cover")
    }

    private func makeStore() throws -> (PlayHistoryStore, PlayHistoryFeed, ModelContainer) {
        let container = try ModelContainer.luma(inMemory: true)
        let feed = PlayHistoryFeed()
        return (PlayHistoryStore(modelContainer: container, feed: feed), feed, container)
    }

    @Test func sameOccurrenceIsRecordedOnce() async throws {
        let (store, _, _) = try makeStore()
        let account = UUID(), session = UUID()
        // Seek, pause, reconnect or a duplicate engine callback re-enter with the same session.
        for _ in 0..<3 {
            await store.recordStart(sessionID: session, serverId: account, song: song("1"),
                                    playedTrackId: nil, playedAt: Date(timeIntervalSince1970: 100))
        }
        #expect(await store.recent(serverId: account).count == 1)
    }

    @Test func repeatedRealPlaysAreSeparateEntriesNewestFirst() async throws {
        let (store, _, _) = try makeStore()
        let account = UUID()
        for (index, id) in ["1", "2", "1"].enumerated() {
            await store.recordStart(sessionID: UUID(), serverId: account, song: song(id), playedTrackId: nil,
                                    playedAt: Date(timeIntervalSince1970: Double(100 + index)))
        }
        #expect(await store.recent(serverId: account).map(\.song.id) == ["1", "2", "1"])
    }

    @Test func historyIsScopedPerAccountAndClearedOnlyForThatAccount() async throws {
        let (store, feed, _) = try makeStore()
        let first = UUID(), second = UUID()
        await store.recordStart(sessionID: UUID(), serverId: first, song: song("a"), playedTrackId: nil, playedAt: Date())
        await store.recordStart(sessionID: UUID(), serverId: second, song: song("b"), playedTrackId: nil, playedAt: Date())
        #expect(await store.recent(serverId: first).map(\.song.id) == ["a"])
        let before = feed.revision[first] ?? 0
        await store.clear(serverId: first)
        #expect(await store.recent(serverId: first).isEmpty)
        #expect(await store.recent(serverId: second).map(\.song.id) == ["b"])
        #expect((feed.revision[first] ?? 0) > before)
    }

    @Test func finishRecordsOutcomeAndPlayedVariantIsKept() async throws {
        let (store, _, container) = try makeStore()
        let account = UUID(), session = UUID()
        await store.recordStart(sessionID: session, serverId: account, song: song("s"), playedTrackId: "atmos",
                                playedAt: Date())
        await store.finish(sessionID: session, listenedSeconds: 42, completed: false)
        let entry = try #require(try ModelContext(container).fetch(FetchDescriptor<PlayHistoryEntry>()).first)
        #expect(entry.playedTrackId == "atmos")
        #expect(entry.listenedSeconds == 42)
        #expect(await store.recent(serverId: account).first?.state == .skipped)
    }

    @Test func pagingReturnsOlderRows() async throws {
        let (store, _, _) = try makeStore()
        let account = UUID()
        for index in 0..<5 {
            await store.recordStart(sessionID: UUID(), serverId: account, song: song("\(index)"), playedTrackId: nil,
                                    playedAt: Date(timeIntervalSince1970: Double(index)))
        }
        let firstPage = await store.recent(serverId: account, limit: 2)
        #expect(firstPage.map(\.song.id) == ["4", "3"])
        let next = await store.recent(serverId: account, limit: 2, before: firstPage.last?.playedAt)
        #expect(next.map(\.song.id) == ["2", "1"])
    }

    @Test func queueModelShowsOldestFirstAndHidesTheOccurrenceStillPlaying() async throws {
        let (store, _, _) = try makeStore()
        let account = UUID()
        await store.recordStart(sessionID: UUID(), serverId: account, song: song("old"), playedTrackId: nil,
                                playedAt: Date(timeIntervalSince1970: 1))
        await store.recordStart(sessionID: UUID(), serverId: account, song: song("now"), playedTrackId: nil,
                                playedAt: Date(timeIntervalSince1970: 2))
        let model = QueueHistoryModel()
        await model.reload(store: store, serverId: account)
        #expect(model.items.map(\.song.id) == ["old", "now"])
        #expect(model.visibleItems(currentTrackID: "now").map(\.song.id) == ["old"])
    }
}
