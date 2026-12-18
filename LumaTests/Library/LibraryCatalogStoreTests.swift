// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
import SwiftSonic
@testable import Luma

@MainActor
struct LibraryCatalogStoreTests {
    private func snapshot(_ songs: [DisplayableSong], date: Date = Date()) -> LibraryIndexService.Snapshot {
        .init(artists: [], albums: [], playlists: [], songs: songs, date: date)
    }

    @Test func durableSearchReconcilesRenamesDeletesAndShortHangulQueries() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("catalog.sqlite")
        let first = snapshot([.init(id: "1", title: "사랑 노래"), .init(id: "2", title: "Instrumental")])
        try LibraryCatalogStore.save(first, to: file)
        #expect(try LibraryCatalogStore.search("사랑", limit: 10, at: file).songs.map(\.id) == ["1"])
        #expect(try LibraryCatalogStore.search("strument", limit: 10, at: file).songs.map(\.id) == ["2"])
        // OR is a literal token: it matches the romanized "norae", never an FTS operator.
        #expect(try LibraryCatalogStore.search("\" OR *", limit: 10, at: file).songs.map(\.id) == ["1"])
        // Same count, different tags and membership: old FTS entries must disappear.
        let next = snapshot([.init(id: "1", title: "새로운 제목"), .init(id: "3", title: "Piano")])
        try LibraryCatalogStore.save(next, to: file)
        #expect(try LibraryCatalogStore.search("사랑", limit: 10, at: file).songs.isEmpty)
        #expect(try LibraryCatalogStore.search("Instrumental", limit: 10, at: file).songs.isEmpty)
        #expect(try LibraryCatalogStore.search("제목", limit: 10, at: file).songs.map(\.id) == ["1"])
        #expect(try LibraryCatalogStore.load(from: file)?.songs.map(\.id) == ["1", "3"])
    }

    @Test func romanizedAndInitialConsonantQueriesReachHangulEntries() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("catalog.sqlite")
        let songs = [DisplayableSong(id: "1", title: "봄날", artist: "방탄소년단"),
                     DisplayableSong(id: "2", title: "좋은 날", artist: "아이유"),
                     DisplayableSong(id: "3", title: "육아일기", artist: "김규민")]
        try LibraryCatalogStore.save(snapshot(songs), to: file)
        // Surname spelling that neither romanization system produces.
        #expect(try LibraryCatalogStore.search("kim", limit: 10, at: file).songs.map(\.id) == ["3"])
        #expect(try LibraryCatalogStore.search("kim gyumin", limit: 10, at: file).songs.map(\.id) == ["3"])
        // McCune–Reischauer of 김규민.
        #expect(try LibraryCatalogStore.search("kyumin", limit: 10, at: file).songs.map(\.id) == ["3"])
        // Revised Romanization and a typed 초성 query.
        #expect(try LibraryCatalogStore.search("aiyu", limit: 10, at: file).songs.map(\.id) == ["2"])
        #expect(try LibraryCatalogStore.search("ㅂㅌㅅㄴㄷ", limit: 10, at: file).songs.map(\.id) == ["1"])
        // A second save must not lose or re-tokenize anything.
        try LibraryCatalogStore.save(snapshot(songs), to: file)
        #expect(try LibraryCatalogStore.search("kim", limit: 10, at: file).songs.map(\.id) == ["3"])
    }

    @Test func titleKeyOrdersExactTitlesFirst() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("order.sqlite")
        let songs = [DisplayableSong(id: "substring", title: "Rainy Day"),
                     DisplayableSong(id: "exact", title: "Rain")]
        try LibraryCatalogStore.save(snapshot(songs), to: file)
        #expect(try LibraryCatalogStore.search("rain", limit: 10, at: file).songs.map(\.id) == ["exact", "substring"])
        // Case, width and diacritic folding happen in the stored key, not per query row.
        #expect(try LibraryCatalogStore.search("RAIN", limit: 10, at: file).songs.map(\.id) == ["exact", "substring"])
    }

    @Test func largeCatalogReopensWithIndexedSubstringSearch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("large.sqlite")
        let songs = (0..<10000).map { DisplayableSong(id: "\($0)", title: "Catalog track \($0)") }
        try LibraryCatalogStore.save(snapshot(songs), to: file)
        #expect(try LibraryCatalogStore.load(from: file)?.songs.count == 10000)
        let start = ContinuousClock.now
        let hits = try LibraryCatalogStore.search("9999", limit: 81, at: file)
        print("SQLite FTS, 10,000 tracks: \(start.duration(to: .now))")
        #expect(hits.songs.map(\.id) == ["9999"])
        #expect(try LibraryCatalogStore.search("track", limit: 81, at: file).songs.count == 81)
    }

    @Test func shortQueryCapsEachKindAndKeepsRankTieBreaks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("limited.sqlite")
        var data = snapshot([.init(id: "prefix", title: "Rainy"), .init(id: "exact", title: "Ra"),
                             .init(id: "substring", title: "Brazen")])
        data.artists = [.init(id: "artist-prefix", name: "Rainy", coverArtId: nil),
                        .init(id: "artist-exact", name: "Ra", coverArtId: nil)]
        data.albums = [.init(id: "album-prefix", name: "Rainy", artist: nil, coverArtId: nil),
                       .init(id: "album-exact", name: "Ra", artist: nil, coverArtId: nil)]
        data.playlists = [.init(id: "playlist-prefix", name: "Rainy", coverArtId: nil),
                          .init(id: "playlist-exact", name: "Ra", coverArtId: nil)]
        try LibraryCatalogStore.save(data, to: file)
        let hits = try LibraryCatalogStore.search("ra", limit: 1, at: file)
        #expect(hits.artists.map(\.id) == ["artist-exact"])
        #expect(hits.albums.map(\.id) == ["album-exact"])
        #expect(hits.playlists.map(\.id) == ["playlist-exact"])
        #expect(hits.songs.map(\.id) == ["exact"])
        #expect(hits.ftsRelevance["song:exact"] == 1)
        #expect(try LibraryCatalogStore.search("ra", limit: 3, at: file).songs.map(\.id) == ["exact", "prefix", "substring"])
    }

    @Test func legacyJSONMigratesOfflineWithoutServerRequests() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let server = UUID()
        try JSONEncoder().encode(snapshot([.init(id: "saved", title: "Saved")]))
            .write(to: dir.appendingPathComponent("\(server).json"))
        let index = LibraryIndexService(serverID: { server }, networkAvailable: { false }, directory: dir)
        let library = SearchLibraryStub()
        #expect(await index.ensureIndexedAndWait(using: library))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(server).sqlite").path))
        #expect(await index.searchInBackground(query: "saved").songs.map(\.id) == ["saved"])
        #expect(library.songOffsets.isEmpty)
    }

    @Test func bulkArtworkDoesNotInventPerTrackRequestsForAlbumFallbacks() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let server = UUID()
        let songs = [DisplayableSong(id: "album-fallback", title: "Fallback", albumId: "album"),
                     DisplayableSong(id: "alternate", title: "Alternate", albumId: "album", coverArtId: "alternate-cover"),
                     DisplayableSong(id: "single", title: "Single")]
        try JSONEncoder().encode(snapshot(songs)).write(to: dir.appendingPathComponent("\(server).json"))
        let index = LibraryIndexService(serverID: { server }, networkAvailable: { false }, directory: dir)
        #expect(await index.ensureIndexedAndWait(using: SearchLibraryStub()))
        #expect(index.songArtworkSnapshot["song:album-fallback"] == nil)
        #expect(index.songArtworkSnapshot["song:alternate"] == "alternate-cover")
        #expect(index.songArtworkSnapshot["song:single"] == "single")
    }

    @Test func metadataRevalidationDoesNotDependOnServerScanTimestamps() {
        let now = Date()
        #expect(!LibraryChangeDetector.needsMetadataRefresh(lastIndexedAt: now, now: now))
        #expect(!LibraryChangeDetector.needsMetadataRefresh(
            lastIndexedAt: now.addingTimeInterval(-3_600), now: now))
        #expect(LibraryChangeDetector.needsMetadataRefresh(
            lastIndexedAt: now.addingTimeInterval(-LibraryChangeDetector.revalidationInterval), now: now))
        #expect(LibraryChangeDetector.needsMetadataRefresh(lastIndexedAt: nil, now: now))
    }

    @Test("Exactly full local pages have no phantom More", arguments: [80, 160])
    func exactLocalPage(count: Int) async {
        let library = SearchLibraryStub()
        library.songPageCap = 500
        library.indexedSongs = (0..<count).map { DisplayableSong(id: "\($0)", title: "Match \($0)").asSong() }
        let index = LibraryIndexService()
        #expect(await index.rebuildAndWait(using: library))
        let vm = SearchViewModel(libraryService: library, libraryIndex: index)
        await vm.search(query: "Match")
        if count > 80 { #expect(vm.canLoadMore(.songs)); await vm.loadMore(category: .songs) }
        #expect(vm.songs.count == count)
        #expect(!vm.canLoadMore(.all))
    }

    @Test func finalRemotePageStopsPagingAfterExplicitLoadMore() async {
        let library = SearchLibraryStub()
        library.pageHandler = { _, page in
            .init(song: page.songOffset == 0 ? [DisplayableSong(id: "1", title: "Only").asSong()] : [])
        }
        let vm = SearchViewModel(libraryService: library)
        await vm.search(query: "Only")
        #expect(vm.songs.count == 1)
        // The first page no longer waits on a speculative request. A short page
        // may be a server cap; an explicit next page establishes end-of-results.
        #expect(vm.canLoadMore(.songs))
        await vm.loadMore(category: .songs)
        #expect(vm.songs.count == 1)
        #expect(!vm.canLoadMore(.all))
    }

    @Test func automaticCellularPrefersHLSButLosslessAndExplicitRoutesWin() {
        var input = PlaybackDecisionPolicy.Inputs(supportsDirectPlay: true, supportsTranscoding: true,
            supportsHLSTranscoding: true, container: "mp3", codec: "mp3", isCellular: true)
        #expect(PlaybackDecisionPolicy.decide(input).route == .hls)
        input.preferLossless = true
        input.container = "flac"; input.codec = "flac"
        #expect(PlaybackDecisionPolicy.decide(input).route == .directPlay)
        input.requestedRoute = .universal
        #expect(PlaybackDecisionPolicy.decide(input).route == .universal)
        let flac = DisplayableSong(id: "flac", title: "FLAC", audioFormat: "flac")
        #expect(PlaybackDecisionPolicy.preservesLosslessOriginal(song: flac))
    }
}
