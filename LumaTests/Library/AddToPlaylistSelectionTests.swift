// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import SwiftSonic
import Testing
@testable import Luma

/// Answers playlist reads from a fixed table; every mutation is refused so a test notices an unexpected write.
private final class FixedPlaylistService: PlaylistServiceProtocol, @unchecked Sendable {
    let contents: [String: [Song]]
    init(contents: [String: [Song]]) { self.contents = contents }

    func listPlaylists() async throws -> [Playlist] { [] }
    func getPlaylist(id: String) async throws -> PlaylistWithSongs {
        PlaylistWithSongs(id: id, name: id, songCount: contents[id]?.count ?? 0, duration: 0, entry: contents[id])
    }
    func createPlaylist(name: String, description: String?) async throws -> PlaylistWithSongs { throw LumaError.notImplemented }
    func renamePlaylist(id: String, newName: String) async throws { throw LumaError.notImplemented }
    func updateDescription(id: String, description: String) async throws { throw LumaError.notImplemented }
    func addTracks(playlistId: String, songs: [Song]) async throws { throw LumaError.notImplemented }
    func removeTracks(playlistId: String, indices: [Int]) async throws { throw LumaError.notImplemented }
    func reorderTracks(playlistId: String, orderedSongIds: [String]) async throws { throw LumaError.notImplemented }
    func deletePlaylist(id: String, purgeDownloads: Bool) async throws { throw LumaError.notImplemented }
}

@MainActor
@Suite("Add to playlist selection")
struct AddToPlaylistSelectionTests {
    private func playlist(_ id: String, songCount: Int) -> Playlist {
        Playlist(id: id, name: id, songCount: songCount, duration: 0)
    }

    private func model(selecting songs: [DisplayableSong], service: FixedPlaylistService) -> AddToPlaylistViewModel {
        AddToPlaylistViewModel(songs: songs, playlistService: service, toastService: ToastService(),
                               defaults: UserDefaults(suiteName: "AddToPlaylistSelectionTests-\(UUID().uuidString)")!)
    }

    @Test func emptySelectionIsNeverMarkedAsAlreadyInAPlaylist() async {
        let service = FixedPlaylistService(contents: [:])
        let subject = model(selecting: [], service: service)

        await subject.checkMembership(of: playlist("full", songCount: 3))

        #expect(subject.alreadyContains["full"] == nil)
    }

    @Test func emptySelectionIsNotReportedAsADuplicate() async {
        let service = FixedPlaylistService(contents: [:])
        let subject = model(selecting: [], service: service)

        let result = await subject.checkAndAdd(to: playlist("any", songCount: 0))

        #expect(result == .failed)
    }

    @Test func aSongThatIsInThePlaylistIsMarkedAsAlreadyThere() async {
        let held = DisplayableSong(id: "held", title: "Held", duration: 100)
        let service = FixedPlaylistService(contents: ["has": [Song(id: "held", title: "Held")]])
        let subject = model(selecting: [held], service: service)

        await subject.checkMembership(of: playlist("has", songCount: 1))

        #expect(subject.alreadyContains["has"] == true)
    }
}
