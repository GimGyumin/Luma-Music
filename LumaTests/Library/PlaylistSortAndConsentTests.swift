// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import Testing
@testable import Luma

@Suite("Playlist page sort")
struct PlaylistSongSortTests {
    private func song(_ id: String, title: String, artist: String, album: String, track: Int,
                      year: Int?) -> DisplayableSong {
        DisplayableSong(id: id, title: title, artist: artist, albumId: album, albumName: album,
                        year: year, duration: 200, trackNumber: track)
    }

    private var songs: [DisplayableSong] {
        [song("1", title: "B", artist: "Z", album: "Two", track: 2, year: 2020),
         song("2", title: "C", artist: "A", album: "One", track: 1, year: nil),
         song("3", title: "A", artist: "A", album: "Two", track: 1, year: 1999)]
    }

    @Test(arguments: [(PlaylistSongSort.Field.playlistOrder, ["1", "2", "3"]), (.title, ["3", "1", "2"]),
                      (.artist, ["2", "3", "1"]), (.album, ["2", "3", "1"]), (.releaseDate, ["3", "1", "2"])])
    func ordersByField(_ field: PlaylistSongSort.Field, _ expected: [String]) {
        #expect(PlaylistSongSort(field: field).apply(to: songs).map(\.id) == expected)
    }

    @Test func choosingTheSelectedOrderReversesIt() {
        let title = PlaylistSongSort().choosing(.title)
        #expect(title == PlaylistSongSort(field: .title))
        let reversed = title.choosing(.title)
        #expect(reversed.apply(to: songs).map(\.id) == ["2", "1", "3"])
        #expect(reversed.choosing(.album) == PlaylistSongSort(field: .album))
        #expect(PlaylistSongSort().choosing(.playlistOrder).apply(to: songs).map(\.id) == ["3", "2", "1"])
    }

    @Test func orderIsRememberedPerPlaylist() throws {
        let suite = "playlist-sort-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        PlaylistSongSort(field: .album, reversed: true).save(playlistID: "a", defaults: defaults)
        #expect(PlaylistSongSort.load(playlistID: "a", defaults: defaults) == PlaylistSongSort(field: .album, reversed: true))
        #expect(PlaylistSongSort.load(playlistID: "b", defaults: defaults).isPlaylistOrder)
    }
}

@Suite("Playlist search reveal")
struct PlaylistSearchZoneTests {
    @Test func zonesChangeOnlyAtTheThresholds() {
        #expect(PlaylistSearchModel.zone(offset: -65) == .pulled)
        #expect(PlaylistSearchModel.zone(offset: -64) == .top)
        #expect(PlaylistSearchModel.zone(offset: 120) == .top)
        #expect(PlaylistSearchModel.zone(offset: 121) == .scrolled)
    }
}

@Suite("Privacy consent")
struct PrivacyConsentTests {
    @Test func asksUntilAgreed() {
        let account = UUID()
        #expect(!PrivacyConsent.needsPrompt(accountID: nil, acceptedVersion: 0))
        #expect(PrivacyConsent.needsPrompt(accountID: account, acceptedVersion: 0))
        #expect(!PrivacyConsent.needsPrompt(accountID: account, acceptedVersion: PrivacyConsent.version))
    }
}
