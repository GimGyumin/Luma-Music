// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
import SwiftSonic
@testable import Luma

/// A real `DownloadService` backed by a fresh in-memory SwiftData store and its own
/// scratch storage folder. Every playlist it creates is "pl-1" on `serverId`.
@MainActor
private struct DownloadFixture {
    let store: ModelContainer
    let root: URL
    let service: DownloadService
    let serverId = UUID()

    init() throws {
        store = try ModelContainer.luma(inMemory: true)
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        service = DownloadService(
            serverService: MockServerService(),
            modelContainer: store,
            toastService: ToastService(),
            journal: BackgroundDownloadJournal(directory: root.appendingPathComponent("journal")),
            storageDirectory: root
        )
    }

    /// Puts a 1234-byte placeholder audio file on disk and records it as downloaded.
    /// `owner` defaults to the fixture's own server.
    func addDownloadedTrack(_ songId: String, number: Int, owner: UUID? = nil) throws {
        let server = owner ?? serverId
        let relativePath = "\(server.uuidString)/\(songId).mp3"
        let audioFile = root.appendingPathComponent("downloads/" + relativePath)
        try FileManager.default.createDirectory(
            at: audioFile.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 1, count: 1234).write(to: audioFile)

        let record = DownloadedTrack(
            songId: songId,
            serverId: server,
            albumId: "album-1",
            filePath: relativePath,
            fileSize: 1234,
            mimeType: "audio/mpeg",
            title: "Track \(songId)",
            artist: "Artist",
            album: "Album",
            trackNumber: number
        )
        store.mainContext.insert(record)
    }

    /// Records the two-track "Road Trip" playlist with the given stored order and saves.
    func addRoadTripPlaylist(songIds: [String]) throws {
        let playlist = DownloadedPlaylist(
            playlistId: "pl-1",
            serverId: serverId,
            name: "Road Trip",
            tracksCount: 2,
            totalTracksCount: 2,
            songIds: songIds
        )
        store.mainContext.insert(playlist)
        try store.mainContext.save()
    }

    func reconstruct(_ playlistId: String = "pl-1") async -> LocalPlaylistData? {
        await service.localPlaylistData(playlistId: playlistId, serverId: serverId)
    }

    func backfill(_ orderedSongIds: [String]) async {
        await service.backfillPlaylistSongIds(playlistId: "pl-1", serverId: serverId, orderedSongIds: orderedSongIds)
    }

    func removeScratchFiles() {
        try? FileManager.default.removeItem(at: root)
    }
}

/// Drives the real `DownloadService.localPlaylistData` rebuild over an actual in-memory
/// SwiftData store instead of a hand-made `LocalPlaylistData`. View-model tests that only
/// stub the service never reach this code, which is where offline playlists used to break.
@Suite("Offline downloads — real localPlaylistData round-trip")
@MainActor
struct OfflineDownloadRoundTripTests {

    @Test("real localPlaylistData reconstructs tracks in stored playlist order")
    func reconstructsInOrder() async throws {
        let fixture = try DownloadFixture()
        defer { fixture.removeScratchFiles() }
        // Tracks go in reversed on purpose: only the stored songIds may decide the order,
        // never insertion order or track numbers.
        try fixture.addDownloadedTrack("s2", number: 2)
        try fixture.addDownloadedTrack("s1", number: 1)
        try fixture.addRoadTripPlaylist(songIds: ["s1", "s2"])

        let rebuilt = await fixture.reconstruct()
        #expect(rebuilt?.songs.map(\.id) == ["s1", "s2"])
        #expect(rebuilt?.name == "Road Trip")
    }

    @Test("localPlaylistData returns nil when there is no downloaded playlist record")
    func nilWhenNoRecord() async throws {
        let fixture = try DownloadFixture()
        defer { fixture.removeScratchFiles() }
        let rebuilt = await fixture.reconstruct("missing")
        #expect(rebuilt == nil)
    }

    @Test("localPlaylistData ignores tracks from a different server")
    func ignoresOtherServerTracks() async throws {
        let fixture = try DownloadFixture()
        defer { fixture.removeScratchFiles() }
        try fixture.addDownloadedTrack("s1", number: 1)
        try fixture.addDownloadedTrack("s2", number: 2, owner: UUID()) // someone else's server
        try fixture.addRoadTripPlaylist(songIds: ["s1", "s2"])

        let rebuilt = await fixture.reconstruct()
        // Only the track that belongs to this server survives.
        #expect(rebuilt?.songs.map(\.id) == ["s1"])
    }

    @Test("backfillPlaylistSongIds repairs an empty songIds from on-disk tracks, in order")
    func backfillRepairsEmptySongIds() async throws {
        let fixture = try DownloadFixture()
        defer { fixture.removeScratchFiles() }
        try fixture.addDownloadedTrack("s1", number: 1)
        try fixture.addDownloadedTrack("s2", number: 2)
        // A record written before songIds existed.
        try fixture.addRoadTripPlaylist(songIds: [])

        let beforeRepair = await fixture.reconstruct()
        #expect(beforeRepair?.songs.isEmpty == true)

        // "s3" was never downloaded, so the repaired order must leave it out.
        await fixture.backfill(["s2", "s1", "s3"])

        let afterRepair = await fixture.reconstruct()
        #expect(afterRepair?.songs.map(\.id) == ["s2", "s1"])
    }

    @Test("backfillPlaylistSongIds does not overwrite an already-populated songIds")
    func backfillLeavesPopulatedAlone() async throws {
        let fixture = try DownloadFixture()
        defer { fixture.removeScratchFiles() }
        try fixture.addDownloadedTrack("s1", number: 1)
        try fixture.addDownloadedTrack("s2", number: 2)
        try fixture.addRoadTripPlaylist(songIds: ["s1", "s2"])

        await fixture.backfill(["s2", "s1"])

        let rebuilt = await fixture.reconstruct()
        // The existing order wins over the backfill request.
        #expect(rebuilt?.songs.map(\.id) == ["s1", "s2"])
    }
}
