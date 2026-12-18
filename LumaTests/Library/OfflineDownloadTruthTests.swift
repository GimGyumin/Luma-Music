// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import SwiftSonic
import Testing
import Synchronization
@testable import Luma


@Suite("Offline state follows the files on disk", .serialized)
@MainActor
struct OfflineDownloadTruthTests: OfflineAccountSuite {
    @Test func missingTruncatedAndEmptyFilesDoNotCountAsOfflineDownloads() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let sid = try #require(f.server.state.activeServer?.id)
        let cases: [(String, Data?, Int64)] = [("valid", Data([1, 2]), 2), ("missing", nil, 2), ("empty", Data(), 2), ("truncated", Data([1]), 2), ("legacy", Data([1]), 0)]
        for (id, data, size) in cases {
            if let data { try data.write(to: f.root.appendingPathComponent("downloads/" + id)) }
            f.model.mainContext.insert(DownloadedTrack(songId: id, serverId: sid, albumId: "album", filePath: id, fileSize: size, mimeType: "audio/mpeg", title: id))
        }
        f.model.mainContext.insert(DownloadedAlbum(albumId: "album", serverId: sid, name: "Album", tracksCount: 5, totalTracksCount: 5))
        f.model.mainContext.insert(DownloadedPlaylist(playlistId: "list", serverId: sid, name: "List", tracksCount: 6, totalTracksCount: 6, songIds: ["missing", "valid", "valid", "empty", "truncated", "legacy"]))
        try f.model.mainContext.save()
        #expect(await f.downloads.downloadedSongIds(serverId: sid) == Set(["valid", "legacy"]))
        #expect(await f.downloads.localPlaylistData(playlistId: "list", serverId: sid)?.songs.map(\.id) == ["valid", "valid", "legacy"])
        #expect(await f.downloads.localAlbumData(albumId: "album", serverId: sid)?.songs.count == 2)
        let songs = SongsListViewModel(libraryService: f.library, modelContainer: f.model,
            serverState: f.server.state, downloadService: f.downloads)
        await songs.setFilter(.downloads)
        #expect(Set(songs.allSongs.map(\.id)) == Set(["valid", "legacy"]))
        let context = ModelContext(f.model)
        #expect(try context.fetch(FetchDescriptor<DownloadedAlbum>()).first?.tracksCount == 2)
        #expect(try context.fetch(FetchDescriptor<DownloadedPlaylist>()).first?.tracksCount == 3)
    }

    @Test func aThousandTrackPlaylistPreservesOrderDuplicatesAndAliasMappings() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let sid = try #require(f.server.state.activeServer?.id)
        for i in 0..<1_000 {
            let id = "track-\(i)"
            try Data([1]).write(to: f.root.appendingPathComponent("downloads/" + id))
            f.model.mainContext.insert(DownloadedTrack(songId: id, serverId: sid, albumId: "album", filePath: id, fileSize: 1, mimeType: "audio/mpeg", title: id))
        }
        let ordered = ["old-zero"] + (0..<1_000).reversed().map { "track-\($0)" } + ["track-999"]
        f.model.mainContext.insert(DownloadedPlaylist(playlistId: "large", serverId: sid, name: "Large", tracksCount: ordered.count, totalTracksCount: ordered.count, songIds: ordered))
        try f.model.mainContext.save()
        #expect(f.identity.registerAlias(oldID: "old-zero", newID: "track-0", serverId: sid, entityType: .song, verificationSource: .serverResponse, confidence: 1))
        let start = ContinuousClock.now
        let result = await f.downloads.localPlaylistData(playlistId: "large", serverId: sid)
        print("1,000-track offline playlist lookup: \(start.duration(to: .now))")
        let expected = ["track-0"] + (0..<1_000).reversed().map { "track-\($0)" } + ["track-999"]
        #expect(result?.songs.map(\.id) == expected)
    }

    @Test func albumCompletionCountsFollowVerifiedAliasesAndCoversDisappearOnLogout() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let sid = try #require(f.server.state.activeServer?.id)
        try Data([1]).write(to: f.root.appendingPathComponent("downloads/track"))
        f.model.mainContext.insert(DownloadedTrack(songId: "track", serverId: sid, albumId: "current-album",
            filePath: "track", fileSize: 1, mimeType: "audio/mpeg", title: "Track"))
        f.model.mainContext.insert(DownloadedAlbum(albumId: "old-album", serverId: sid, name: "Album", tracksCount: 0, totalTracksCount: 1))
        try f.model.mainContext.save()
        #expect(f.identity.registerAlias(oldID: "old-album", newID: "current-album", serverId: sid,
            entityType: .album, verificationSource: .serverResponse, confidence: 1))
        #expect(await f.downloads.downloadedSongIds(serverId: sid) == ["track"])
        #expect(try ModelContext(f.model).fetch(FetchDescriptor<DownloadedAlbum>()).first?.isComplete == true)
        #expect(await f.downloads.localAlbumData(albumId: "old-album", serverId: sid)?.songs.map(\.id) == ["track"])
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        await f.downloads.persistCover(png, forId: "cover")
        let cache = ArtworkImageCache(downloadService: f.downloads, libraryService: f.library, serverService: f.server)
        #expect(await cache.load(coverArtId: "cover", allowNetwork: false) != nil)
        f.server.state.activeServer = nil
        #expect(cache.cached(for: "cover") == nil)
        #expect(await cache.load(coverArtId: "cover", allowNetwork: false) == nil)
    }

    @Test func clearingDownloadsDrainsOldWorkAndRemovesOrphanPlaylistRecords() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let sid = try #require(f.server.state.activeServer?.id)
        try Data([1]).write(to: f.root.appendingPathComponent("downloads/old"))
        f.model.mainContext.insert(DownloadedTrack(songId: "old", serverId: sid, filePath: "old", fileSize: 1, mimeType: "audio/mpeg", title: "Old"))
        f.model.mainContext.insert(DownloadedAlbum(albumId: "album", serverId: sid, name: "Album", tracksCount: 1, totalTracksCount: 1))
        f.model.mainContext.insert(DownloadedPlaylist(playlistId: "orphan", serverId: sid, name: "Orphan", tracksCount: 0, totalTracksCount: 1, songIds: []))
        try f.model.mainContext.save()
        var pending: CheckedContinuation<ServerCredentials, any Error>?
        f.server.credentialsOperation = { try await withCheckedThrowingContinuation { pending = $0 } }
        let song = try JSONDecoder().decode(Song.self, from: Data(#"{"id":"new","title":"New"}"#.utf8))
        let old = Task { try await f.downloads.download(song: song, serverId: sid) }
        try await waitUntil { pending != nil }
        let generation = await f.downloads.currentDownloadGeneration()
        let storage = storage(f)
        let clear = Task { await storage.clear(.downloads) }
        try await waitUntil { await f.downloads.currentDownloadGeneration() != generation }
        await #expect(throws: CancellationError.self) { try await f.downloads.download(song: song, serverId: sid) }
        pending?.resume(throwing: URLError(.cancelled))
        _ = await old.result
        await clear.value
        let context = ModelContext(f.model)
        #expect(try context.fetchCount(FetchDescriptor<DownloadedTrack>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<DownloadedAlbum>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<DownloadedPlaylist>()) == 0)
        #expect(await f.downloads.downloadedSongIds(serverId: sid).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("downloads/old").path))
    }
}
