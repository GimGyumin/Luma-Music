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
@testable import Luma

@Suite("Offline playlist mutations", .serialized)
@MainActor
struct OfflinePlaylistMutationTests {
    @Test func offlinePlaylistMutationsPreserveOccurrencesOrderAndServerScope() async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (model, server, _, downloads, playlists) = try libraryServices(at: directory)
        let sid = try #require(server.state.activeServer?.id)
        let row = DownloadedPlaylist(playlistId: "shared", serverId: sid, name: "Own", tracksCount: 2,
            totalTracksCount: 2, songIds: ["track", "track"])
        let foreign = DownloadedPlaylist(playlistId: "shared", serverId: UUID(), name: "Foreign", tracksCount: 1,
            totalTracksCount: 1, songIds: ["foreign-track"])
        model.mainContext.insert(row)
        model.mainContext.insert(foreign)
        try model.mainContext.save()
        try await playlists.removeTracks(playlistId: "shared", indices: [0])
        var context = ModelContext(model)
        #expect(try context.fetch(FetchDescriptor<DownloadedPlaylist>()).first { $0.serverId == sid }?.songIds == ["track"])
        #expect(row.songIds == ["track"])
        row.songIds = ["track", "other"]
        try model.mainContext.save()
        try await playlists.reorderTracks(playlistId: "shared", orderedSongIds: ["other", "track"])
        context = ModelContext(model)
        let updated = try #require(context.fetch(FetchDescriptor<DownloadedPlaylist>()).first { $0.serverId == sid })
        #expect(updated.songIds == ["other", "track"])
        #expect(row.songIds == ["other", "track"])
        model.mainContext.delete(row)
        try model.mainContext.save()
        try await playlists.addTracks(playlistId: "shared", songs: try starredTrack().song ?? [])
        #expect(try ModelContext(model).fetch(FetchDescriptor<DownloadedPlaylist>()).first?.songIds == ["foreign-track"])
        await downloads.cancelAllDownloads()
    }
}
