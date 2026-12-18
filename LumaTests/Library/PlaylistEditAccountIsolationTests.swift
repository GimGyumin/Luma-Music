// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import SwiftSonic
import AudioStreaming
import Testing
@testable import Luma


@Suite("Playlist edits stay inside their account and session", .serialized)
@MainActor
struct PlaylistEditAccountIsolationTests: AccountScopedSuite {
    @Test func failedDeletionRestoresBeforeTheNextSelectedOccurrenceIsRemoved() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        _ = try await f.playlists.getPlaylist(id: "shared")
        let vm = viewModel(f)
        vm.songs = ["a", "b"].map { DisplayableSong(id: $0, title: $0) }
        await f.transport.hold("updatePlaylist", failing: true)
        let first = Task { await vm.removeTrack(at: 1) }
        try await waitUntil { await f.transport.isHeld }
        let second = Task { await vm.removeTrack(at: 0) }
        await Task.yield()
        await f.transport.release()
        await first.value
        await second.value
        #expect(vm.songs.map(\.id) == ["b"])
        #expect(await f.transport.removedIndices == [[1], [0]])
    }

    @Test func queuedReorderRetainsDuplicateOccurrencesAfterDeletionRollback() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        _ = try await f.playlists.getPlaylist(id: "shared")
        let vm = viewModel(f)
        vm.songs = ["a", "b", "b"].map { DisplayableSong(id: $0, title: $0) }
        await f.transport.hold("updatePlaylist", failing: true)
        let first = Task { await vm.removeTrack(at: 0) }
        try await waitUntil { await f.transport.isHeld }
        let move = Task { await vm.moveTracks(from: IndexSet(integer: 1), to: 0) }
        await Task.yield()
        await f.transport.release()
        await first.value
        await move.value
        #expect(vm.songs.map(\.id) == ["a", "b", "b"])
        #expect(await f.transport.reorderedIDs == [["a", "b", "b"]])
    }

    @Test func detailDownloadRemovalPreservesPlaylistAndAlbumSharedFiles() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let sid = try #require(f.server.state.activeServer?.id)
        let ids = ["playlist-shared", "album-shared", "exclusive"]
        for id in ids {
            let name = id + ".mp3"
            try Data([1, 2, 3]).write(to: f.root.appendingPathComponent("downloads").appendingPathComponent(name))
            f.model.mainContext.insert(DownloadedTrack(songId: id, serverId: sid,
                albumId: id == "album-shared" ? "album" : nil, filePath: name,
                fileSize: 3, mimeType: "audio/mpeg", title: id))
        }
        insertPlaylist(f, sid: sid, songs: ids)
        insertPlaylist(f, sid: sid, id: "other", songs: ["playlist-shared"])
        f.model.mainContext.insert(DownloadedAlbum(albumId: "album", serverId: sid, name: "Album", tracksCount: 1, totalTracksCount: 1))
        try f.model.mainContext.save()
        let vm = viewModel(f)
        vm.songs = ids.map { DisplayableSong(id: $0, title: $0, isDownloaded: true) }
        await vm.deleteDownload()
        #expect(await f.downloads.downloadedSongIds(serverId: sid) == Set(ids.prefix(2)))
        #expect(vm.songs.map(\.isDownloaded) == [true, true, false])
        #expect(FileManager.default.fileExists(atPath: f.root.appendingPathComponent("downloads/playlist-shared.mp3").path))
        #expect(FileManager.default.fileExists(atPath: f.root.appendingPathComponent("downloads/album-shared.mp3").path))
        #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("downloads/exclusive.mp3").path))
    }

    @Test(arguments: [false, true])
    func delayedDeletionCannotPurgeAnotherAccountOrAReopenedSession(switchBack: Bool) async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let original = try #require(f.server.state.activeServer)
        let other = account("b")
        insertPlaylist(f, sid: original.id, songs: ["a"])
        insertPlaylist(f, sid: other.id, songs: ["b"])
        try f.model.mainContext.save()
        await f.transport.hold("deletePlaylist")
        let deletion = Task { try await f.playlists.deletePlaylist(id: "shared", purgeDownloads: true) }
        try await waitUntil { await f.transport.isHeld }
        f.server.state.activeServer = other
        if switchBack { f.server.state.activeServer = original }
        await f.transport.release()
        await #expect(throws: CancellationError.self) { try await deletion.value }
        #expect(try ModelContext(f.model).fetchCount(FetchDescriptor<DownloadedPlaylist>()) == 2)
    }

    @Test func creationDoesNotSendTheDescriptionToANewAccount() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        await f.transport.hold("createPlaylist")
        let creation = Task { try await f.playlists.createPlaylist(name: "New", description: "Description") }
        try await waitUntil { await f.transport.isHeld }
        f.server.state.activeServer = account("b")
        f.server.musicClient = client("b", transport: f.transport)
        await f.transport.release()
        await #expect(throws: CancellationError.self) { try await creation.value }
        #expect(await f.transport.endpoints == ["createPlaylist"])
    }

    @Test func staleReadCannotCacheADeletedPlaylist() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        // Warm the client so this test isolates content revision from client initialization.
        _ = try await f.playlists.listPlaylists()
        await f.transport.hold("getPlaylist")
        let read = Task { try await f.playlists.getPlaylist(id: "shared") }
        try await waitUntil { await f.transport.isHeld }
        try await f.playlists.deletePlaylist(id: "shared", purgeDownloads: false)
        await f.transport.release()
        await #expect(throws: CancellationError.self) { try await read.value }
    }
}
