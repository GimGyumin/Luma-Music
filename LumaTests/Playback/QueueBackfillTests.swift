// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

/// Covers the two pure helpers behind queue backfill: picking similarity seeds
/// from listening history, and assembling a de-duplicated batch from a pool.
@Suite("Queue backfill — pure selection logic")
struct QueueBackfillTests {

    /// Fixed "now" for history fixtures, as seconds since the reference date.
    private static let historyNow: TimeInterval = 1_000_000

    /// A minimal three-minute song whose only distinguishing data is its id.
    private func track(_ id: String) -> DisplayableSong {
        DisplayableSong(id: id, title: "Track \(id)", duration: 180)
    }

    private func tracks(_ numbers: ClosedRange<Int>, prefix: String = "") -> [DisplayableSong] {
        numbers.map { track(prefix + String($0)) }
    }

    /// A completed 60 s listen of a 180 s track that happened `age` seconds before `historyNow`.
    private func listen(_ trackId: String, by artist: String?, genre: String?, age: TimeInterval) -> PlaybackEventDTO {
        PlaybackEventDTO(
            trackId: trackId,
            trackTitle: "T",
            albumId: nil,
            albumTitle: nil,
            artistId: artist,
            artistName: artist ?? "",
            genre: genre,
            timestamp: Date(timeIntervalSinceReferenceDate: Self.historyNow - age),
            durationListened: 60,
            trackDuration: 180,
            wasCompleted: true,
            serverId: "server"
        )
    }

    private func ids(of songs: [DisplayableSong]) -> Set<String> {
        Set(songs.map(\.id))
    }

    // MARK: - similaritySeeds

    @Test("seeds are distinct, newest first, and capped")
    func seedsDistinctAndCapped() {
        let history = [
            listen("1", by: "a1", genre: "Rock", age: 0),
            listen("2", by: "a1", genre: "Rock", age: 10),
            listen("3", by: "a2", genre: "Jazz", age: 20),
            listen("4", by: "a3", genre: "Pop", age: 30),
            listen("5", by: "a4", genre: "Metal", age: 40),
        ]
        let picked = LibraryService.similaritySeeds(from: history, maxArtists: 3, maxGenres: 2)
        #expect(picked.artistIds == ["a1", "a2", "a3"])
        #expect(picked.genres == ["Rock", "Jazz"])
    }

    @Test("nil and empty artist/genre values are skipped")
    func seedsSkipNilAndEmpty() {
        let history = [
            listen("1", by: nil, genre: nil, age: 0),
            listen("2", by: "", genre: "", age: 10),
            listen("3", by: "a1", genre: "Rock", age: 20),
        ]
        let picked = LibraryService.similaritySeeds(from: history)
        #expect(picked.artistIds == ["a1"])
        #expect(picked.genres == ["Rock"])
    }

    @Test("empty history yields empty seeds (caller degrades to pure random)")
    func emptyHistoryEmptySeeds() {
        let picked = LibraryService.similaritySeeds(from: [])
        #expect(picked.artistIds.isEmpty)
        #expect(picked.genres.isEmpty)
    }

    // MARK: - assembleBackfill

    @Test("excluded ids (current queue + recent plays) never appear in the result")
    func dedupesAgainstExcluded() {
        let blocked: Set<String> = ["1", "2", "3", "10"]
        let batch = LibraryService.assembleBackfill(pool: tracks(1...20), excludedIds: blocked, targetSize: 50)
        #expect(batch.count == 16)
        #expect(ids(of: batch).isDisjoint(with: blocked))
    }

    @Test("duplicate pool entries (artist ∩ genre overlap) appear only once")
    func dedupesWithinPool() {
        let overlapping = tracks(1...10) + tracks(1...10)
        let batch = LibraryService.assembleBackfill(pool: overlapping, excludedIds: [], targetSize: 50)
        #expect(batch.count == 10)
        #expect(ids(of: batch).count == 10)
    }

    @Test("result is capped at targetSize")
    func capsAtTargetSize() {
        let batch = LibraryService.assembleBackfill(pool: tracks(1...200), excludedIds: [], targetSize: 50)
        #expect(batch.count == 50)
        #expect(ids(of: batch).count == 50)
    }

    @Test("empty pool returns empty (caller tops up with random fill)")
    func emptyPoolReturnsEmpty() {
        #expect(LibraryService.assembleBackfill(pool: [], excludedIds: ["1"], targetSize: 50).isEmpty)
    }

    @Test("thin pool returns everything available, leaving the remainder to random fill")
    func thinPoolReturnsAllAvailable() {
        let similar = LibraryService.assembleBackfill(pool: tracks(1...7), excludedIds: ["7"], targetSize: 50)
        #expect(similar.count == 6)

        // The random top-up must skip whatever the similar pass already chose,
        // using the same exclusion mechanism.
        let alreadyChosen = ids(of: similar)
        let randomFill = LibraryService.assembleBackfill(
            pool: tracks(1...60, prefix: "r"),
            excludedIds: alreadyChosen.union(["7"]),
            targetSize: 50 - similar.count
        )
        #expect(randomFill.count == 44)
        #expect(ids(of: randomFill).isDisjoint(with: alreadyChosen))
    }
}
