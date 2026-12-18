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

@MainActor
@Suite("Pinned songs loader")
struct PinnedSongsLoaderTests {
    private let state = ServerState()
    private let serverID: UUID
    private let library = SearchLibraryStub()
    private let downloads = PDDownloadStub()
    private let store: ModelContainer

    init() throws {
        store = try ModelContainer.luma(inMemory: true)
        let server = ServerSnapshot(from: ServerConfig(
            displayName: "Fixture", baseURL: "https://fixture.example.invalid", username: "fixture"))
        serverID = server.id
        state.activeServer = server
        state.isOnline = true
    }

    private func makeLoader() -> PinnedSongsLoader {
        PinnedSongsLoader(library: library, downloads: downloads, serverState: state,
                          dataContext: store.mainContext)
    }

    private func pin(_ type: PinnedItemType) -> PinnedItem {
        PinnedItem(itemType: type, itemId: "item", displayName: "Name", displaySubtitle: "Artist",
                   coverArtId: nil, serverId: serverID, sortOrder: 0)
    }

    private func album(_ ids: String...) throws -> AlbumID3 {
        let songs = ids.map { #"{"id":"\#($0)","title":"\#($0)"}"# }.joined(separator: ",")
        return try JSONDecoder().decode(AlbumID3.self, from: Data(#"{"id":"item","name":"A","songCount":1,"duration":1,"song":[\#(songs)]}"#.utf8))
    }

    @Test func anAlbumComesFromTheServerWhenItAnswers() async throws {
        let answer = try album("one", "two")
        library.albumOperation = { _ in answer }
        #expect(try await makeLoader().songs(for: pin(.album)).map(\.id) == ["one", "two"])
    }

    @Test func aPlaylistFallsBackToItsDownloadWhenTheServerFails() async throws {
        downloads.playlistData = LocalPlaylistData(
            playlistId: "item", name: "Name", coverArtId: nil, songs: [DisplayableSong(id: "local", title: "Local")])
        #expect(try await makeLoader().songs(for: pin(.playlist)).map(\.id) == ["local"])
    }

    @Test func aSongNeedsNoRequest() async throws {
        let songs = try await makeLoader().songs(for: pin(.song))
        #expect(songs.map(\.id) == ["item"])
        #expect(songs.first?.artist == "Artist")
    }

    private func artist(albums: Int) throws -> ArtistID3 {
        let list = (0..<albums).map { #"{"id":"al\#($0)","name":"A","songCount":1,"duration":1}"# }.joined(separator: ",")
        return try JSONDecoder().decode(ArtistID3.self, from: Data(#"{"id":"item","name":"N","albumCount":\#(albums),"album":[\#(list)]}"#.utf8))
    }

    @Test func anArtistReadsOnlyTheFirstFiveAlbums() async throws {
        let answer = try artist(albums: 8), detail = try album("song")
        var requested: [String] = []
        library.artistOperation = { _ in answer }
        library.albumOperation = { id in requested.append(id); return detail }
        #expect(try await makeLoader().songs(for: pin(.artist)).count == 5)
        #expect(requested == ["al0", "al1", "al2", "al3", "al4"])
    }

    @Test func anArtistStopsOnceThereAreEnoughSongs() async throws {
        let answer = try artist(albums: 5)
        let ids = (0..<25).map { "s\($0)" }
        let songs = ids.map { #"{"id":"\#($0)","title":"t"}"# }.joined(separator: ",")
        let detail = try JSONDecoder().decode(AlbumID3.self, from: Data(#"{"id":"a","name":"A","songCount":25,"duration":1,"song":[\#(songs)]}"#.utf8))
        var requests = 0
        library.artistOperation = { _ in answer }
        library.albumOperation = { _ in requests += 1; return detail }
        _ = try await makeLoader().songs(for: pin(.artist))
        #expect(requests == 2)
    }

    @Test func anOfflineArtistPlaysOnlyFilesThatExist() async throws {
        state.isOnline = false
        for id in ["kept", "missing"] {
            store.mainContext.insert(DownloadedTrack(
                songId: id, serverId: serverID, filePath: "\(id).flac", fileSize: 1, mimeType: "audio/flac",
                title: id, artistId: "item"))
        }
        downloads.downloadedIDs = ["kept"]
        #expect(try await makeLoader().songs(for: pin(.artist)).map(\.id) == ["kept"])
    }

    @Test func switchingAccountsDropsTheAnswer() async throws {
        let answer = try album("one")
        library.albumOperation = { [state] _ in
            state.activeServer = nil
            return answer
        }
        await #expect(throws: CancellationError.self) { try await makeLoader().songs(for: pin(.album)) }
    }
}
