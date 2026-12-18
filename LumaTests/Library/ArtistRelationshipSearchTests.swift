// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SQLite3
import Testing
import SwiftSonic
@testable import Luma

@Suite("Artist relationship search")
struct ArtistRelationshipSearchTests {
    @Test func concurrentSearchOpensUpgradeALegacyCatalog() async throws {
        let url = catalogURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let snapshot = LibraryIndexService.Snapshot(artists: [], albums: [], playlists: [],
            songs: [.init(id: "retained", title: "Legacy Track")], date: .now)
        try LibraryCatalogStore.save(snapshot, to: url)
        do {
            var connection: OpaquePointer?
            let status = sqlite3_open(url.path, &connection)
            defer { sqlite3_close(connection) }
            try #require(status == SQLITE_OK)
            try #require(sqlite3_exec(connection, "ALTER TABLE entries DROP COLUMN title_key", nil, nil, nil) == SQLITE_OK)
        }

        try await withThrowingTaskGroup(of: [String].self) { group in
            for _ in 0..<16 {
                group.addTask {
                    try LibraryCatalogStore.search("Legacy Track", limit: 5, at: url).songs.map(\.id)
                }
            }
            for try await ids in group {
                #expect(ids == ["retained"])
            }
        }
        #expect(try LibraryCatalogStore.load(from: url)?.songs.map(\.id) == ["retained"])
    }

    @Test func songOnlyNativeSeedCannotCrowdOutExactSQLiteRows() throws {
        let url = catalogURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let early = (0..<100).map { DisplayableSong(id: "track-\($0)", title: "Cut \($0)", artist: "Pulse") }
        let exact = DisplayableSong(id: "exact", title: "Pulse", artist: "Other")
        let snapshot = LibraryIndexService.Snapshot(
            artists: [.init(id: "artist", name: "Pulse", coverArtId: nil)],
            albums: [.init(id: "release", name: "Pulse", artist: "Other", coverArtId: nil)],
            playlists: [.init(id: "mix", name: "Pulse", coverArtId: nil)], songs: early + [exact], date: .now)
        try LibraryCatalogStore.save(snapshot, to: url)
        let seed = LibraryIndexService.LocalHits(artists: [], albums: [], playlists: [], songs: Array(early.prefix(5)))
        let hits = try LibraryCatalogStore.search("Pulse", limit: 5, at: url, seed: seed)
        #expect(hits.artists.first?.id == "artist")
        #expect(hits.albums.first?.id == "release")
        #expect(hits.playlists.first?.id == "mix")
        #expect(hits.songs.first?.id == "exact")
    }

    @Test func coAlbumArtistOwnsAlbumButGuestCreditDoesNot() throws {
        let url = catalogURL(); defer { try? FileManager.default.removeItem(at: url) }
        let snapshot = LibraryIndexService.Snapshot(
            artists: [.init(id: "second", name: "Second Artist", coverArtId: nil)],
            albums: [.init(id: "duo", name: "Joint Album", artist: "First & Second", artistId: "first",
                albumArtistIDs: ["first", "second"], coverArtId: nil)], playlists: [],
            songs: [.init(id: "solo", title: "Solo Track", albumId: "duo", artistId: "first")], date: Date())
        try LibraryCatalogStore.save(snapshot, to: url)
        let hits = try LibraryCatalogStore.search("Second Artist", limit: 20, at: url)
        #expect(hits.albums.map(\.id) == ["duo"])
        #expect(hits.songs.map(\.id) == ["solo"])
    }
    @Test func changedTrackCreditRefreshesUnchangedAlbumSearchTerms() throws {
        let url = catalogURL(); defer { try? FileManager.default.removeItem(at: url) }
        let album = LibraryIndexService.IndexedAlbum(id: "comp", name: "Compilation", artist: "Various", coverArtId: nil)
        var snapshot = LibraryIndexService.Snapshot(artists: [], albums: [album], playlists: [],
            songs: [.init(id: "track", title: "Duet", artist: "ObsoleteSinger", albumId: "comp")], date: Date())
        try LibraryCatalogStore.save(snapshot, to: url)
        #expect(try LibraryCatalogStore.search("ObsoleteSinger", limit: 20, at: url).albums.count == 1)
        snapshot.songs = [.init(id: "track", title: "Duet", artist: "ReplacementSinger", albumId: "comp")]
        try LibraryCatalogStore.save(snapshot, to: url)
        #expect(try LibraryCatalogStore.search("ObsoleteSinger", limit: 20, at: url).isEmpty)
        #expect(try LibraryCatalogStore.search("ReplacementSinger", limit: 20, at: url).albums.count == 1)
    }
    @Test func IDsFindAlbumsAndTracksWhoseCreditsUseAnotherDisplayName() throws {
        let url = catalogURL(); defer { try? FileManager.default.removeItem(at: url) }
        let snapshot = LibraryIndexService.Snapshot(
            artists: [.init(id: "mj", name: "Michael Jackson", coverArtId: nil)],
            albums: [.init(id: "bad", name: "Bad", artist: "MJ", artistId: "mj", coverArtId: nil)],
            playlists: [], songs: [.init(id: "smooth", title: "Smooth Criminal", artist: "Guest credit",
                albumId: "bad", artistId: "guest")], date: Date())
        try LibraryCatalogStore.save(snapshot, to: url)
        let hits = try LibraryCatalogStore.search("Michael Jackson", limit: 20, at: url)
        #expect(hits.albums.map(\.id) == ["bad"])
        #expect(hits.songs.map(\.id) == ["smooth"])
        #expect(hits.relatedIDs == ["album:bad", "song:smooth"])
    }

    @Test func featuredArtistDoesNotClaimOtherCompilationTracks() throws {
        let url = catalogURL(); defer { try? FileManager.default.removeItem(at: url) }
        let guest = ArtistID3(id: "guest", name: "Guest Singer")
        let songs = [
            DisplayableSong(id: "duet", title: "Duet", artist: "Lead", albumId: "collection", artistId: "lead",
                contributingArtists: [guest]),
            DisplayableSong(id: "unrelated", title: "Other Track", artist: "Other", albumId: "collection", artistId: "other")
        ]
        let snapshot = LibraryIndexService.Snapshot(
            artists: [.init(id: "guest", name: guest.name, coverArtId: nil)],
            albums: [.init(id: "collection", name: "Summer", artist: "Various Artists", artistId: "various", coverArtId: nil)],
            playlists: [], songs: songs, date: Date())
        try LibraryCatalogStore.save(snapshot, to: url)
        let hits = try LibraryCatalogStore.search("Guest Singer", limit: 20, at: url)
        #expect(hits.albums.map(\.id) == ["collection"])
        #expect(hits.songs.map(\.id) == ["duet"])
        let albumHits = try LibraryCatalogStore.search("Summer", limit: 20, at: url)
        #expect(Set(albumHits.songs.map(\.id)) == ["duet", "unrelated"])
    }

    @Test func artistPageIncludesOnlyConfirmedGuestCreditsInFeaturing() throws {
        let url = catalogURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let artist = ArtistID3(id: "guest", name: "Guest Singer")
        let songs: [DisplayableSong] = [
            .init(id: "duet", title: "Duet", albumId: "collection", artistId: "lead", contributingArtists: [artist]),
            .init(id: "lead", title: "Lead", albumId: "collection", artistId: artist.id, contributingArtists: [artist]),
            .init(id: "own", title: "Own Album", albumId: "owned", artistId: "lead", contributingArtists: [artist]),
            .init(id: "album-credit", title: "Album Credit", albumId: "joint", artistId: "lead",
                  contributingArtists: [artist], albumArtists: [artist]),
            .init(id: "unrelated", title: "Duet (feat. Guest Singer)", albumId: "collection", artistId: "lead"),
            .init(id: "owned-track", title: "An Album Track", albumId: "owned", artistId: "lead")
        ]
        let snapshot = LibraryIndexService.Snapshot(artists: [], albums: [
            .init(id: "collection", name: "Various", artist: "Various", coverArtId: nil),
            .init(id: "owned", name: "Own Album", artist: artist.name, artistId: artist.id, coverArtId: nil)
        ], playlists: [], songs: songs, date: .now)
        try LibraryCatalogStore.save(snapshot, to: url)
        let related = try LibraryCatalogStore.songs(creditedTo: artist.id, at: url)
        #expect(Set(related.map(\.id)) == ["duet", "lead", "own", "album-credit", "owned-track"])
        let featuring = related.filter {
            LibraryIndexService.ArtistPageLibrary.isGuest($0, artistID: artist.id, ownedAlbums: ["owned"])
        }
        #expect(featuring.map(\.id) == ["duet"])
    }

    @Test func artistEntityIDsRemainPairedWithNames() throws {
        let snapshot = LibraryIndexService.Snapshot(artists: [],
            albums: [.init(id: "comp", name: "Compilation", artist: "Various", coverArtId: nil)],
            playlists: [], songs: [
                .init(id: "a", title: "A", artist: "Zulu", albumId: "comp", artistId: "1"),
                .init(id: "b", title: "B", artist: "Alpha", albumId: "comp", artistId: "2")
            ], date: Date())
        let records = try SpotlightRecord.records(from: snapshot, serverID: UUID())
        let album = try #require(records.first { $0.kind == .album })
        #expect(Dictionary(uniqueKeysWithValues: zip(album.relatedArtistIDs, album.relatedArtistNames)) == ["1": "Zulu", "2": "Alpha"])
        let firstSong = try #require(records.first { $0.localID == "a" && $0.kind == .song })
        #expect(!firstSong.relatedArtistIDs.contains("2"))
    }

    @Test @MainActor func relationshipResultsSurviveUIRanking() async {
        let album = LibraryIndexService.IndexedAlbum(id: "album", name: "Summer", artist: "Various", coverArtId: nil)
        let model = SearchViewModel(libraryService: SearchLibraryStub(), nativeSearch: { _, _ in
            .init(artists: [], albums: [album], playlists: [], relatedIDs: ["album:album"])
        })
        await model.search(query: "Guest Singer", serverReachable: false)
        #expect(model.rankedItems.map(\.id) == ["album:album"])
    }

    @Test func duplicateActivityDeliveryIsSuppressedButLaterTapIsAllowed() {
        let url = LumaDeepLink.url(kind: .song, id: .init(serverId: UUID(), localId: "song"))!
        let now = Date()
        var gate = NativeSearchActionGate()
        let first = gate.claim(url, now: now)
        let duplicate = gate.claim(url, now: now.addingTimeInterval(0.1))
        let later = gate.claim(url, now: now.addingTimeInterval(2))
        #expect(first)
        #expect(!duplicate)
        #expect(later)
    }
    private func catalogURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("artist-search-\(UUID()).sqlite")
    }

    @Test func participatingArtistFindsVariousArtistsAlbum() throws {
        let url = catalogURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let song = DisplayableSong(
            id: "track-1", title: "Featured Track", artist: "Michael Jackson",
            albumId: "various-1", albumName: "Summer Collection", artistId: "artist-mj"
        )
        let album = LibraryIndexService.IndexedAlbum(
            id: "various-1", name: "Summer Collection", artist: "Various Artists",
            artistId: "artist-various", coverArtId: nil
        )
        let snapshot = LibraryIndexService.Snapshot(
            artists: [
                .init(id: "artist-mj", name: "Michael Jackson", coverArtId: nil),
                .init(id: "artist-various", name: "Various Artists", coverArtId: nil)
            ],
            albums: [album], playlists: [], songs: [song], date: Date()
        )
        try LibraryCatalogStore.save(snapshot, to: url)

        let hits = try LibraryCatalogStore.search("Michael Jackson", limit: 20, at: url)
        #expect(hits.artists.map(\.id) == ["artist-mj"])
        #expect(hits.albums.map(\.id) == ["various-1"])
        #expect(hits.songs.map(\.id) == ["track-1"])
        #expect(hits.relatedIDs.contains("album:various-1"))
    }

    @Test func acronymInitialsReachSpacedKoreanTitlesAndArtists() throws {
        let url = catalogURL(); defer { try? FileManager.default.removeItem(at: url) }
        let snapshot = LibraryIndexService.Snapshot(
            artists: [.init(id: "artist-mj-ko", name: "마이클 잭슨", coverArtId: nil)],
            albums: [], playlists: [],
            songs: [.init(id: "song-bj-ko", title: "빌리 진", artist: "마이클 잭슨")], date: Date())
        try LibraryCatalogStore.save(snapshot, to: url)
        #expect(try LibraryCatalogStore.search("ㅁㅇㅋ ㅈㅅ", limit: 20, at: url).artists.map(\.id) == ["artist-mj-ko"])
        #expect(try LibraryCatalogStore.search("ㅂㄹㅈ", limit: 20, at: url).songs.map(\.id) == ["song-bj-ko"])
    }

    @Test func hiraganaAndKatakanaArtistQueriesMeetInTheCatalog() throws {
        let url = catalogURL(); defer { try? FileManager.default.removeItem(at: url) }
        let snapshot = LibraryIndexService.Snapshot(
            artists: [.init(id: "artist-sakura", name: "サクラ", coverArtId: nil)],
            albums: [], playlists: [], songs: [], date: Date())
        try LibraryCatalogStore.save(snapshot, to: url)
        #expect(try LibraryCatalogStore.search("さくら", limit: 20, at: url).artists.map(\.id) == ["artist-sakura"])
        #expect(try LibraryCatalogStore.search("ｻｸﾗ", limit: 20, at: url).artists.map(\.id) == ["artist-sakura"])
    }

    @Test func tokenRuleUpgradeRewritesUnchangedRows() throws {
        let url = catalogURL(); defer { try? FileManager.default.removeItem(at: url) }
        let snapshot = LibraryIndexService.Snapshot(
            artists: [.init(id: "artist-kim", name: "김규민", coverArtId: nil)],
            albums: [], playlists: [], songs: [], date: Date())
        try LibraryCatalogStore.save(snapshot, to: url)
        // Simulate a catalog written by an older token rule: its stored postings are empty,
        // and the version marker is behind the current one. The payload itself is unchanged.
        var db: OpaquePointer?
        #expect(sqlite3_open(url.path, &db) == SQLITE_OK)
        if let db {
            sqlite3_exec(db, """
                UPDATE entries SET terms='' WHERE kind='artist';
                UPDATE metadata SET payload='2' WHERE key='terms_version';
                """, nil, nil, nil)
            sqlite3_close(db)
        }
        #expect(try LibraryCatalogStore.search("김규민", limit: 20, at: url).artists.isEmpty)
        try LibraryCatalogStore.save(snapshot, to: url)
        let hits = try LibraryCatalogStore.search("김규민", limit: 20, at: url)
        #expect(hits.artists.map(\.id) == ["artist-kim"])
    }

    @Test func relationshipMetadataChangesSpotlightFingerprint() throws {
        let server = UUID()
        let base = SpotlightRecord(kind: .album, serverID: server, localID: "album",
            title: "Summer Collection", albumArtist: "Various Artists",
            albumArtistID: "artist-various")
        var related = base
        related.relatedArtistIDs = ["artist-mj"]
        related.relatedArtistNames = ["Michael Jackson"]
        #expect(try base.fingerprint() != related.fingerprint())
    }
}
