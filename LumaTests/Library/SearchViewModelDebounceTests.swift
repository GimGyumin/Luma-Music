// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
import SwiftData
import Observation
@testable import Luma

private actor SearchIndexGate {
    private var open = false
    private var waiter: CheckedContinuation<Void, Never>?
    func wait() async {
        if open { return }
        await withCheckedContinuation { waiter = $0 }
    }
    func release() { open = true; waiter?.resume(); waiter = nil }
}

struct LibraryBrowseCatalogTests {
    @Test func listsOnlyWhatTheLibraryHolds() throws {
        let songs = [
            DisplayableSong(id: "1", title: "First", albumId: "a", genre: "Pop", coverArtId: "c1"),
            DisplayableSong(id: "2", title: "Second (Live)", albumId: "a", genre: "pop"),
            DisplayableSong(id: "3", title: "Third", albumId: "a", genre: "Pop"),
            DisplayableSong(id: "4", title: "Blue (Dolby Atmos Mix)", albumId: "b", genre: "Jazz"),
            DisplayableSong(id: "5", title: "Blue (Club Remix)", albumId: "b", genre: "Jazz"),
        ]
        let albums = [
            AlbumID3(id: "a", name: "Hits", songCount: 3, duration: 600, year: 1987),
            AlbumID3(id: "b", name: "Night - Single", songCount: 2, duration: 400, year: 2004),
        ]
        let catalog = LibraryBrowseCatalog.build(songs: songs, albums: albums, currentYear: 2026)
        #expect(catalog.values(.genre).map(\.key) == ["Pop", "Jazz"])
        #expect(catalog.values(.genre).first?.songCount == 3)
        #expect(catalog.values(.era).map(\.key) == ["2000", "1980"])
        #expect(catalog.values(.mood).isEmpty && !catalog.availableFacets.contains(.mood))
        #expect(catalog.values(.type).map(\.key) == ["albums", "singles"])
        #expect(catalog.values(.sound).map(\.key) == ["live", "remix"])
        #expect(catalog.values(.sound).last?.songIDs == ["5"])
        #expect(LibraryBrowseCatalog.build(songs: [], albums: []).availableFacets.isEmpty)
    }
}

// MARK: - Counting stub

/// Records `search` calls and replays a configurable outcome.
/// Every other endpoint is unused by SearchViewModel and throws.
/// @MainActor (not an actor): the app module compiles with default MainActor
/// isolation, so its unannotated service protocols are MainActor-isolated.
@MainActor
final class SearchLibraryStub: LibraryServiceProtocol {
    /// What `search(_:)` does after recording the query.
    enum Behavior {
        case succeed, fail(any Error)
    }

    var songOperation: ((String) async throws -> Song)?
    func song(id: String) async throws -> Song {
        guard let songOperation else { throw URLError(.unknown) }
        return try await songOperation(id)
    }
    private(set) var searchCalls = [String]()
    var behavior = Behavior.succeed

    var pageHandler: ((String, SearchPageRequest) async throws -> SearchResult3)?
    func search(_ query: String, page: SearchPageRequest) async throws -> SearchResult3 {
        if let pageHandler { return try await pageHandler(query, page) }
        return try await search(query)
    }

    func search(_ query: String) async throws -> SearchResult3 {
        searchCalls.append(query)
        if case .fail(let failure) = behavior { throw failure }
        return try Self.emptyResult()
    }

    /// A result with nothing in it. Every field of SearchResult3 is optional, so "{}" decodes.
    static func emptyResult() throws -> SearchResult3 {
        try JSONDecoder().decode(SearchResult3.self, from: Data("{}".utf8))
    }

    var indexedPlaylists: [Playlist] = []
    var indexedSongs: [Song] = []
    var indexFailure: (any Error)?
    var indexGate: (() async -> Void)?
    var songPageCap = 20
    private(set) var songOffsets: [Int] = []
    var songsOperation: (() async throws -> [Song])?
    func librarySongs(offset: Int, count: Int) async throws -> [Song] {
        if let songsOperation { return try await songsOperation() }
        songOffsets.append(offset)
        return Array(indexedSongs.dropFirst(offset).prefix(min(count, songPageCap)))
    }
    var artistsOperation: (() async throws -> [ArtistIndex])?
    func artists() async throws -> [ArtistIndex] {
        if let artistsOperation { return try await artistsOperation() }
        await indexGate?()
        if let indexFailure { throw indexFailure }
        return []
    }
    var artistOperation: ((String) async throws -> ArtistID3)?
    func artist(id: String) async throws -> ArtistID3 {
        guard let artistOperation else { throw URLError(.unknown) }
        return try await artistOperation(id)
    }
    var albumOperation: ((String) async throws -> AlbumID3)?
    func album(id: String) async throws -> AlbumID3 {
        guard let albumOperation else { throw URLError(.unknown) }
        return try await albumOperation(id)
    }
    func fetchAllTracks(forArtistID artistID: String) async throws -> [DisplayableSong] { throw URLError(.unknown) }
    var playlistsOperation: (() async throws -> [Playlist])?
    private(set) var playlistListCalls = 0
    func playlists() async throws -> [Playlist] {
        playlistListCalls += 1
        if let playlistsOperation { return try await playlistsOperation() }
        return indexedPlaylists
    }
    func playlist(id: String) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    var coverURL: URL?
    var coverURLOperation: ((String, Int?) async -> URL?)?
    private(set) var coverSizes: [Int?] = []
    func coverArtURL(id: String, size: Int?) async -> URL? {
        coverSizes.append(size)
        if let coverURLOperation { return await coverURLOperation(id, size) }
        return coverURL
    }
    func streamURL(songId: String) async -> URL? { nil }
    var mutationOperation: ((Bool) async throws -> Void)?
    var starredOperation: (() async throws -> Starred2)?
    func star(songIds: [String], albumIds: [String], artistIds: [String]) async throws {
        guard let mutationOperation else { throw URLError(.unknown) }
        try await mutationOperation(true)
    }
    func unstar(songIds: [String], albumIds: [String], artistIds: [String]) async throws {
        guard let mutationOperation else { throw URLError(.unknown) }
        try await mutationOperation(false)
    }
    func getStarred2() async throws -> Starred2 {
        guard let starredOperation else { throw URLError(.unknown) }
        return try await starredOperation()
    }
    var recentAlbumsOperation: (() async throws -> [AlbumID3])?
    func recentlyAddedAlbums(size: Int) async throws -> [AlbumID3] {
        guard let recentAlbumsOperation else { throw URLError(.unknown) }
        return try await recentAlbumsOperation()
    }
    func allAlbums() async throws -> [AlbumID3] { [] }
    func scrobble(songId: String, submission: Bool) async {}
    func recentlyPlayedAlbums(size: Int) async throws -> [AlbumID3] { throw URLError(.unknown) }
    func mostPlayedAlbums(size: Int) async throws -> [AlbumID3] { throw URLError(.unknown) }
    func randomSongs(size: Int) async throws -> [Song] { throw URLError(.unknown) }
    var smartShuffleOperation: (() async throws -> [DisplayableSong])?
    var backfillOperation: (() async throws -> [DisplayableSong])?
    func smartShuffleQueue(targetSize: Int) async throws -> [DisplayableSong] {
        guard let smartShuffleOperation else { throw URLError(.unknown) }
        return try await smartShuffleOperation()
    }
    func similarBackfillQueue(targetSize: Int, excludedIds: Set<String>) async throws -> [DisplayableSong] {
        guard let backfillOperation else { throw URLError(.unknown) }
        return try await backfillOperation()
    }
    func savePlayQueue(songIds: [String], currentIndex: Int, positionSeconds: Double) async throws { throw URLError(.unknown) }
    func getPlayQueue() async throws -> SavedPlayQueue? { throw URLError(.unknown) }
    func getArtistInfo(forArtistID artistID: String, count: Int) async throws -> ArtistInfo { throw URLError(.unknown) }
    func getArtistMBID(forArtistID artistID: String) async throws -> String? { nil }
    func findArtist(byName name: String) async -> ArtistID3? { nil }
    func topSongs(artist: String, count: Int) async throws -> [DisplayableSong] { [] }
}

// MARK: - Tests

@Suite("SearchViewModel — debounce & cancellation")
@MainActor
struct SearchViewModelDebounceTests {
    @Test("indexed results appear while download lookup is still pending")
    func localIndexDoesNotWaitForDownloads() async {
        let library = SearchLibraryStub()
        library.indexedSongs = [DisplayableSong(id: "local", title: "Instrumental").asSong()]
        let index = LibraryIndexService()
        #expect(await index.rebuildAndWait(using: library))
        var pending: CheckedContinuation<[DisplayableSong], Never>?
        let vm = SearchViewModel(libraryService: library, libraryIndex: index, downloads: { _ in
            await withCheckedContinuation { pending = $0 }
        })
        let request = Task { await vm.search(query: "instrumental") }
        while pending == nil { await Task.yield() }
        // Bounded wait makes the old serial download→index pipeline fail without hanging.
        let deadline = ContinuousClock.now + .seconds(2)
        while vm.rankedItems.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(vm.rankedItems.map(\.id) == ["song:local"])
        pending?.resume(returning: [DisplayableSong(id: "local", title: "Instrumental", isDownloaded: true)])
        await request.value
        #expect(vm.songs.first?.isDownloaded == true)
        #expect(library.searchCalls.isEmpty)
    }

    @Test func rankingPreservesRelevanceAndStableTies() {
        let items: [SearchResultItem] = [
            .song(DisplayableSong(id: "contains", title: "My café")),
            .song(DisplayableSong(id: "prefix-1", title: "Cafe One")),
            .song(DisplayableSong(id: "exact", title: "CAFÉ")),
            .song(DisplayableSong(id: "prefix-2", title: "Cafe Two"))
        ]
        #expect(SearchResultItem.ranked(items, query: "cafe", locale: Locale(identifier: "en_US"))
            .map(\.id) == ["song:exact", "song:prefix-1", "song:prefix-2", "song:contains"])
    }

    @Test func rankingFiltersUnrelatedServerResultsAndMatchesSongArtist() {
        let items: [SearchResultItem] = [
            .song(DisplayableSong(id: "artist-match", title: "No Surprises", artist: "Radiohead")),
            .song(DisplayableSong(id: "unrelated", title: "Midnight City", artist: "M83")),
            .song(DisplayableSong(id: "title-match", title: "Radiohead Live", artist: "Various Artists"))
        ]

        #expect(SearchResultItem.ranked(items, query: "radiohead", locale: Locale(identifier: "en_US"))
            .map(\.id) == ["song:title-match", "song:artist-match"])
    }

    @Test func multiwordQueriesRequireEveryToken() {
        let items: [SearchResultItem] = [
            .song(DisplayableSong(id: "match", title: "No Surprises", artist: "Radiohead")),
            .song(DisplayableSong(id: "partial", title: "No Surprises", artist: "Cover Band"))
        ]

        #expect(SearchResultItem.ranked(items, query: "radiohead surprises", locale: Locale(identifier: "en_US"))
            .map(\.id) == ["song:match"])
    }

    @Test func downloadSearchReturnsSnapshotsFromItsOwnContext() async throws {
        let container = try ModelContainer(for: DownloadedTrack.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let server = UUID()
        let writer = ModelContext(container)
        writer.insert(DownloadedTrack(songId: "match", serverId: server, filePath: "match.flac",
            fileSize: 100, mimeType: "audio/flac", title: "Café", artist: "Pianist",
            album: "Quiet City", durationSeconds: 123, bitRate: 900))
        writer.insert(DownloadedTrack(songId: "other-server", serverId: UUID(), filePath: "other.flac",
            fileSize: 100, mimeType: "audio/flac", title: "Café"))
        try writer.save()
        let store = SearchDownloadStore(modelContainer: container)
        let results = await store.matching("cafe", serverId: server)
        #expect(results.map(\.id) == ["match"])
        #expect(results.first?.duration == 123)
        #expect(results.first?.bitRate == 900)
        #expect(results.first?.isDownloaded == true)
        #expect(await store.matching("pianist", serverId: server).map(\.id) == ["match"])
        #expect(await store.matching("quiet city", serverId: server).map(\.id) == ["match"])
        #expect(await store.downloadedSongs(serverId: server).map(\.id) == ["match"])
    }
    @Test func lateDownloadSearchCannotReplaceANewerQuery() async {
        var pending: CheckedContinuation<[DisplayableSong], Never>?
        let viewModel = SearchViewModel(libraryService: SearchLibraryStub(), downloads: { _ in
            await withCheckedContinuation { pending = $0 }
        })
        let old = Task { await viewModel.search(query: "old", downloadsOnly: true) }
        while pending == nil { await Task.yield() }
        // Clearing the field supersedes the download lookup that is still waiting.
        await viewModel.search(query: "")
        pending?.resume(returning: [DisplayableSong(id: "old", title: "Old song")])
        await old.value
        #expect(viewModel.songs.isEmpty)
        #expect(!viewModel.isSearching)
    }

    @Test func backgroundIndexSearchKeepsAllResultsAndHonorsCancellation() async {
        let library = SearchLibraryStub()
        library.songPageCap = 500
        library.indexedSongs = (0..<250).map { DisplayableSong(id: "song-\($0)", title: "Instrumental \($0)").asSong() }
        let index = LibraryIndexService()
        await index.rebuildAndWait(using: library)
        let results = await index.searchInBackground(query: "instrumental", limit: .max)
        #expect(results.songs.count == 250)
        #expect(results.songs.map(\.id) == index.search(query: "instrumental", limit: .max).songs.map(\.id))
        let cancelled = Task { await index.searchInBackground(query: "instrumental") }
        cancelled.cancel()
        #expect(await cancelled.value.songs.isEmpty)
    }

    @Test("rapid query changes call the service once, with the final query")
    func rapidTypingCoalescesToFinalQuery() async {
        let library = SearchLibraryStub()
        let viewModel = SearchViewModel(libraryService: library)

        // SwiftUI's .task(id:) cancels the previous run on every keystroke. Cancelling straight
        // after starting lands inside the debounce sleep, so nothing here depends on wall-clock time.
        let keystrokes = ["c", "ca", "cas", "cass"]
        for prefix in keystrokes {
            let typing = Task { await viewModel.search(query: prefix) }
            typing.cancel()
            await typing.value
        }
        await viewModel.search(query: "luma")

        #expect(library.searchCalls == ["luma"])
        #expect(viewModel.searchError == nil)
        #expect(!viewModel.isSearching)
        #expect(viewModel.searchResults != nil)
    }

    @Test("empty or whitespace query clears state without any request")
    func emptyQueryClearsWithoutRequest() async throws {
        let library = SearchLibraryStub()
        let viewModel = SearchViewModel(libraryService: library)
        // Start from a screen that shows results, an error and the spinner at once.
        viewModel.searchResults = try SearchLibraryStub.emptyResult()
        viewModel.searchError = .unexpected
        viewModel.isSearching = true

        await viewModel.search(query: "   ")

        #expect(viewModel.searchResults == nil)
        #expect(viewModel.searchError == nil)
        #expect(!viewModel.isSearching)
        #expect(library.searchCalls.isEmpty)
    }

    @Test("superseded in-flight request is swallowed silently")
    func cancelledRequestIsSilent() async {
        let cancellationErrors: [any Error] = [
            CancellationError(),
            URLError(.cancelled),
            SwiftSonicError.network(URLError(.cancelled)),
        ]
        for cancellation in cancellationErrors {
            let viewModel = Self.makeViewModel(failingWith: cancellation)

            await viewModel.search(query: "luma")

            #expect(viewModel.searchError == nil, "\(cancellation) must not surface to the UI")
            #expect(!viewModel.isSearching)
        }
    }

    @Test("a real failure still surfaces as a user-facing error")
    func realErrorSurfaces() async {
        let viewModel = Self.makeViewModel(failingWith: URLError(.timedOut))

        await viewModel.search(query: "luma")

        #expect(viewModel.searchError != nil)
        #expect(!viewModel.isSearching)
    }

    /// A view model whose catalog search always throws `error`.
    private static func makeViewModel(failingWith error: any Error) -> SearchViewModel {
        let library = SearchLibraryStub()
        library.behavior = .fail(error)
        return SearchViewModel(libraryService: library)
    }
}

@Suite("Search — paging and stale responses")
@MainActor
struct SearchPaginationTests {
    @Test("first server page is ranked without an extra page request")
    func firstPageDoesNotWaitForPrefetch() async {
        let library = SearchLibraryStub()
        var requests: [SearchPageRequest] = []
        library.pageHandler = { _, page in
            requests.append(page)
            return self.songs(page.songOffset..<min(page.songOffset + 20, 40))
        }
        let viewModel = SearchViewModel(libraryService: library)
        await viewModel.search(query: "inst")
        #expect(viewModel.rankedItems.count == 20)
        #expect(requests.map(\.songOffset) == [0])
        #expect(viewModel.canLoadMore(.songs))
        await viewModel.loadMore(category: .songs)
        #expect(requests.map(\.songOffset) == [0, 20])
        #expect(viewModel.rankedItems.count == 40)
    }

    private func songs(_ range: Range<Int>) -> SearchResult3 {
        SearchResult3(song: range.map { DisplayableSong(id: "song-\($0)", title: "Inst. \($0)").asSong() })
    }

    @Test("indexed playlists survive server results and have no twenty-item cap")
    func keepsAllLocalPlaylists() async throws {
        let library = SearchLibraryStub()
        let payload = (0..<25).map { ["id": "playlist-\($0)", "name": "Inst. \($0)", "songCount": 1, "duration": 60] as [String: Any] }
        library.indexedPlaylists = try JSONDecoder().decode([Playlist].self, from: JSONSerialization.data(withJSONObject: payload))
        library.indexedSongs = songs(0..<1).song ?? []
        let index = LibraryIndexService()
        await index.rebuildAndWait(using: library)
        let viewModel = SearchViewModel(libraryService: library, libraryIndex: index)
        await viewModel.search(query: "inst")
        #expect(viewModel.songs.count == 1)
        #expect(viewModel.localHits.playlists.count == 25)
    }

    @Test("server cap below requested size does not truncate at twenty songs")
    func followsIndependentOffsets() async {
        let library = SearchLibraryStub()
        var requests: [SearchPageRequest] = []
        library.pageHandler = { _, page in
            requests.append(page)
            return self.songs(page.songOffset..<min(page.songOffset + 20, 45))
        }
        let viewModel = SearchViewModel(libraryService: library)
        await viewModel.search(query: "inst")
        await viewModel.loadMore(category: .songs)
        await viewModel.loadMore(category: .songs)
        await viewModel.loadMore(category: .songs)
        #expect(viewModel.songs.count == 45)
        #expect(requests.map(\.songOffset) == [0, 20, 40, 45])
        #expect(requests.dropFirst().allSatisfy { $0.artistCount == 0 && $0.albumCount == 0 })
        #expect(!viewModel.canLoadMore(.songs))
    }

    @Test("overlapping pages deduplicate; a repeated page stops an offset-ignoring server")
    func repeatedPagesTerminate() async {
        let library = SearchLibraryStub()
        library.pageHandler = { _, page in self.songs(page.songOffset == 0 ? 0..<20 : 10..<30) }
        let viewModel = SearchViewModel(libraryService: library)
        await viewModel.search(query: "inst")
        await viewModel.loadMore()
        #expect(viewModel.songs.count == 30)
        await viewModel.loadMore()
        #expect(viewModel.songs.count == 30)
        #expect(!viewModel.canLoadMore(.all))
    }

    @Test("an old response cannot restore results after the query is cleared")
    func staleResponseDoesNotWin() async {
        let library = SearchLibraryStub()
        var continuation: CheckedContinuation<SearchResult3, Never>?
        library.pageHandler = { _, _ in
            await withCheckedContinuation { continuation = $0 }
        }
        let viewModel = SearchViewModel(libraryService: library)
        let request = Task { await viewModel.search(query: "old") }
        while continuation == nil { await Task.yield() }
        await viewModel.search(query: "")
        continuation?.resume(returning: songs(0..<20))
        await request.value
        #expect(viewModel.searchResults == nil)
        #expect(!viewModel.isSearching)
        #expect(viewModel.songs.isEmpty)
    }

    @Test("artists with no albumCount stay visible")
    func unknownAlbumCountIsNotFiltered() async throws {
        let artist = try JSONDecoder().decode(ArtistID3.self, from: Data(#"{"id":"artist","name":"Instrumental"}"#.utf8))
        let library = SearchLibraryStub()
        library.pageHandler = { _, _ in SearchResult3(artist: [artist]) }
        let viewModel = SearchViewModel(libraryService: library)
        await viewModel.search(query: "inst")
        #expect(viewModel.artists.map(\.id) == ["artist"])
    }

    @Test("downloads scope makes no catalog request and preserves local songs")
    func downloadsAreLocal() async {
        let library = SearchLibraryStub()
        let viewModel = SearchViewModel(libraryService: library, downloads: { _ in
            [DisplayableSong(id: "offline", title: "Instrumental", isDownloaded: true)]
        })
        await viewModel.search(query: "inst", downloadsOnly: true)
        #expect(library.searchCalls.isEmpty)
        #expect(viewModel.songs.map(\.id) == ["offline"])
        #expect(!viewModel.canLoadMore(.all))
    }

    @Test("failed next page preserves existing results and can be retried at the same offset")
    func nextPageRetry() async {
        let library = SearchLibraryStub()
        var shouldFail = true
        library.pageHandler = { _, page in
            if page.songOffset > 0 && shouldFail { throw URLError(.timedOut) }
            return self.songs(page.songOffset..<(page.songOffset + 20))
        }
        let viewModel = SearchViewModel(libraryService: library)
        await viewModel.search(query: "inst")
        await viewModel.loadMore(category: .songs)
        #expect(viewModel.songs.count == 20)
        #expect(viewModel.searchError != nil)
        shouldFail = false
        await viewModel.loadMore(category: .songs)
        #expect(viewModel.songs.count == 40)
        #expect(viewModel.searchError == nil)
    }
}


@Suite("Persistent library search index")
@MainActor
struct LibrarySearchIndexTests {
    @Test func firstSearchReturnsServerResultsBeforeIndexCompletes() async throws {
        let library = SearchLibraryStub()
        let gate = SearchIndexGate()
        library.indexGate = { await gate.wait() }
        library.pageHandler = { _, _ in
            SearchResult3(song: [DisplayableSong(id: "remote", title: "First song").asSong()])
        }
        let index = LibraryIndexService()
        let vm = SearchViewModel(libraryService: library, libraryIndex: index)
        await vm.search(query: "First")
        #expect(index.isPreparing)
        #expect(vm.songs.map(\.id) == ["remote"])
        #expect(!vm.isSearching)
        await gate.release()
        await index.ensureIndexedAndWait(using: library)
    }

    @Test func offlineFirstSearchDoesNotSendAServerRequest() async {
        let library = SearchLibraryStub()
        let index = LibraryIndexService(networkAvailable: { false })
        let vm = SearchViewModel(libraryService: library, libraryIndex: index)
        await vm.search(query: "First", serverReachable: false)
        #expect(library.searchCalls.isEmpty)
    }
    @Test func unchangedLaunchRestoresSilentlyAndExplicitRebuildStillRefreshes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = UUID()
        let library = SearchLibraryStub()
        library.indexedSongs = [DisplayableSong(id: "saved", title: "Saved track").asSong()]
        let first = LibraryIndexService(serverID: { server }, directory: directory)
        await first.rebuildAndWait(using: library)

        let nextLaunchLibrary = SearchLibraryStub()
        nextLaunchLibrary.indexedSongs = [DisplayableSong(id: "new", title: "New track").asSong()]
        let restored = LibraryIndexService(serverID: { server }, directory: directory)
        // A relaunch must not briefly publish true even while restoring a large snapshot.
        withObservationTracking { _ = restored.isIndexing } onChange: {
            Issue.record("Restoring an existing index must not publish an indexing state")
        }
        restored.ensureIndexed(using: nextLaunchLibrary)
        await restored.ensureIndexedAndWait(using: nextLaunchLibrary)
        #expect(nextLaunchLibrary.songOffsets.isEmpty)
        #expect(restored.search(query: "saved").songs.map(\.id) == ["saved"])
        #expect(restored.lastIndexedAt == first.lastIndexedAt)
        #expect(!restored.isIndexing)

        // Use another instance so the no-change observation above only covers the launch path.
        let changed = LibraryIndexService(serverID: { server }, directory: directory)
        await changed.rebuildAndWait(using: nextLaunchLibrary)
        #expect(!nextLaunchLibrary.songOffsets.isEmpty)
        #expect(changed.search(query: "new").songs.map(\.id) == ["new"])
    }

    @Test func missingOrCorruptIndexStillBuildsAndConcurrentEnsuresShareWork() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for corrupt in [false, true] {
            let server = UUID()
            if corrupt { try Data("invalid snapshot".utf8).write(to: directory.appendingPathComponent("\(server).json")) }
            let library = SearchLibraryStub()
            library.indexedSongs = [DisplayableSong(id: "new", title: "New track").asSong()]
            let index = LibraryIndexService(serverID: { server }, directory: directory)
            index.ensureIndexed(using: library)
            index.ensureIndexed(using: library)
            await index.ensureIndexedAndWait(using: library)
            #expect(library.songOffsets == [0, 1])
            #expect(index.search(query: "new").songs.map(\.id) == ["new"])
            #expect(!index.isIndexing)
        }
    }

    @Test func indexesAllShortPagesAndSearchDoesNotContactServer() async {
        let library = SearchLibraryStub()
        library.indexedSongs = (0..<65).map { DisplayableSong(id: "song-\($0)", title: "Instrumental \($0)").asSong() }
        let index = LibraryIndexService()
        await index.rebuildAndWait(using: library)
        #expect(library.songOffsets == [0, 20, 40, 60, 65])
        let vm = SearchViewModel(libraryService: library, libraryIndex: index)
        await vm.search(query: "instrumental")
        #expect(vm.songs.count == 65)
        #expect(library.searchCalls.isEmpty)
        #expect(!vm.canLoadMore(.songs))
    }

    @Test func failedIndexFallsBackToServerAndCanBeRetried() async {
        let library = SearchLibraryStub()
        library.indexFailure = URLError(.cannotConnectToHost)
        let index = LibraryIndexService()
        let built = await index.rebuildAndWait(using: library)
        #expect(!built)
        #expect(index.lastError != nil)

        let viewModel = SearchViewModel(libraryService: library, libraryIndex: index)
        await viewModel.search(query: "available")
        #expect(library.searchCalls == ["available"])
        #expect(viewModel.searchError == nil)

        await viewModel.search(query: "offline", serverReachable: false)
        #expect(viewModel.searchError?.id == UserFacingError.searchIndexUnavailable.id)

        library.indexFailure = nil
        library.indexedSongs = [DisplayableSong(id: "recovered", title: "Recovered").asSong()]
        await viewModel.retryLocalIndexIfNeeded()
        await viewModel.search(query: "recovered")
        #expect(viewModel.songs.map(\.id) == ["recovered"])
        #expect(library.searchCalls == ["available"])
    }

    @Test func largeIndexPagesResultsWithoutServerRequests() async {
        let library = SearchLibraryStub()
        library.songPageCap = 500
        library.indexedSongs = (0..<180).map { DisplayableSong(id: "song-\($0)", title: "Instrumental \($0)").asSong() }
        let index = LibraryIndexService()
        await index.rebuildAndWait(using: library)
        let vm = SearchViewModel(libraryService: library, libraryIndex: index)
        await vm.search(query: "instrumental")
        #expect(vm.songs.count == 80)
        #expect(vm.canLoadMore(.songs))
        await vm.loadMore(category: .songs)
        #expect(vm.songs.count == 160)
        await vm.loadMore(category: .songs)
        #expect(vm.songs.count == 180)
        #expect(!vm.canLoadMore(.songs))
        #expect(library.searchCalls.isEmpty)
    }

    @Test func persistedIndexLoadsOfflineAndIsIsolatedByServer() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = UUID()
        let online = SearchLibraryStub()
        online.indexedSongs = [DisplayableSong(id: "saved", title: "Saved instrumental").asSong()]
        let first = LibraryIndexService(serverID: { server }, directory: directory)
        await first.rebuildAndWait(using: online)

        let offline = SearchLibraryStub()
        let restored = LibraryIndexService(serverID: { server }, networkAvailable: { false }, directory: directory)
        await restored.rebuildAndWait(using: offline)
        #expect(restored.search(query: "instrumental").songs.map(\.id) == ["saved"])
        #expect(offline.searchCalls.isEmpty && offline.songOffsets.isEmpty)
        let other = UUID()
        let isolated = LibraryIndexService(serverID: { other }, networkAvailable: { false }, directory: directory)
        await isolated.rebuildAndWait(using: offline)
        #expect(isolated.search(query: "instrumental").songs.isEmpty)
    }
}

@MainActor
@Suite("Native and local search merging")
struct NativeHybridSearchTests {
    @Test func semanticCandidatesSurviveLexicalFilteringAndDeduplicate() async {
        let library = SearchLibraryStub()
        let song = DisplayableSong(id: "one", title: "Nocturne", artist: "Chopin")
        library.indexedSongs = [song.asSong()]
        let index = LibraryIndexService()
        await index.rebuildAndWait(using: library)
        let vm = SearchViewModel(libraryService: library, libraryIndex: index, nativeSearch: { _, _ in
            .init(artists: [], albums: [], playlists: [], songs: [song, song])
        })
        await vm.search(query: "quiet piano", serverReachable: false)
        #expect(vm.rankedItems.map(\.id) == ["song:one"])
        #expect(library.searchCalls.isEmpty)
        await vm.search(query: "Nocturne")
        #expect(vm.rankedItems.map(\.id) == ["song:one"])
    }
    @Test func spotlightSongOrderCannotOverrideTheMatchingArtist() async {
        let artist = LibraryIndexService.IndexedArtist(id: "artist", name: "North Shore", coverArtId: nil)
        let song = DisplayableSong(id: "live", title: "Second Set", artist: "North Shore")
        let vm = SearchViewModel(libraryService: SearchLibraryStub(), nativeSearch: { _, _ in
            .init(artists: [artist], albums: [], playlists: [], songs: [song],
                  rankedIDs: ["song:live", "artist:artist"])
        })
        await vm.search(query: "North", serverReachable: false)
        #expect(vm.rankedItems.map(\.id) == ["artist:artist", "song:live"])
    }

    @Test func downloadsOnlyDoesNotExposeUndownloadedNativeCandidates() async {
        let library = SearchLibraryStub()
        var calls = 0
        let vm = SearchViewModel(libraryService: library, nativeSearch: { _, _ in
            calls += 1
            return .init(artists: [], albums: [], playlists: [], songs: [.init(id: "remote", title: "Song")])
        })
        await vm.search(query: "Song", downloadsOnly: true)
        #expect(calls == 0)
        #expect(vm.rankedItems.isEmpty)
    }
    @Test func unavailableNativeSearchKeepsExistingLocalResults() async {
        let library = SearchLibraryStub()
        library.indexedSongs = [DisplayableSong(id: "one", title: "Piano").asSong()]
        let index = LibraryIndexService()
        await index.rebuildAndWait(using: library)
        let vm = SearchViewModel(libraryService: library, libraryIndex: index, nativeSearch: { _, _ in nil })
        await vm.search(query: "piano")
        #expect(vm.rankedItems.map(\.id) == ["song:one"])
    }
    @Test func oldNativeResponseCannotReplaceNewQuery() async {
        let library = SearchLibraryStub()
        var oldReply: CheckedContinuation<LibraryIndexService.LocalHits?, Never>?
        let vm = SearchViewModel(libraryService: library, nativeSearch: { query, _ in
            if query == "old" { return await withCheckedContinuation { oldReply = $0 } }
            return .init(artists: [], albums: [], playlists: [], songs: [.init(id: "new", title: "New")])
        })
        let first = Task { await vm.search(query: "old", serverReachable: false) }
        while oldReply == nil { await Task.yield() }
        await vm.search(query: "new", serverReachable: false)
        oldReply?.resume(returning: .init(artists: [], albums: [], playlists: [], songs: [.init(id: "old", title: "Old")]))
        await first.value
        #expect(vm.rankedItems.map(\.id) == ["song:new"])
    }
    @Test func revisionChangeHidesOldLocalCatalogImmediately() async {
        let library = SearchLibraryStub(), server = UUID()
        library.indexedSongs = [DisplayableSong(id: "private", title: "Private").asSong()]
        let revision = NativeSearchRevision()
        let index = LibraryIndexService(serverID: { server }, accountRevision: { revision.value })
        await index.rebuildAndWait(using: library)
        #expect(index.searchableSnapshot != nil)
        revision.value += 1
        #expect(index.searchableSnapshot == nil)
        #expect(!index.hasUsableIndex)
        #expect(await index.searchInBackground(query: "private").songs.isEmpty)
    }
}

@MainActor private final class NativeSearchRevision { var value: UInt64 = 0 }
