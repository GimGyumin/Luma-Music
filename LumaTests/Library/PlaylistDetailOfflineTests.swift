// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Luma

// MARK: - Stubs

/// The failure every unused stub endpoint reports.
private func stubUnavailable() -> URLError {
    URLError(.unknown)
}

/// Every endpoint throws — PlaylistDetailViewModel's offline paths must never
/// reach the server; loadFromAPI's failure is the trigger under test.
@MainActor
private final class PDLibraryStub: LibraryServiceProtocol {
    /// When set, `song(id:)` answers through it instead of failing.
    var songLoader: ((String) async throws -> Song)?
    func song(id: String) async throws -> Song {
        if let songLoader { return try await songLoader(id) }
        throw stubUnavailable()
    }
    private(set) var playlistRequests = 0
    /// When set, `playlist(id:)` returns it instead of failing; this drives the
    /// successful-but-empty answer (200, no entries) that no catch block sees.
    var playlistResult: PlaylistWithSongs?
    var playlistLoader: (() async throws -> PlaylistWithSongs)?
    func playlist(id: String) async throws -> PlaylistWithSongs {
        playlistRequests += 1
        if let playlistLoader { return try await playlistLoader() }
        guard let playlistResult else { throw URLError(.notConnectedToInternet) }
        return playlistResult
    }
    func playlists() async throws -> [Playlist] { throw stubUnavailable() }
    func artists() async throws -> [ArtistIndex] { throw stubUnavailable() }
    func artist(id: String) async throws -> ArtistID3 { throw stubUnavailable() }
    func album(id: String) async throws -> AlbumID3 { throw stubUnavailable() }
    func fetchAllTracks(forArtistID artistID: String) async throws -> [DisplayableSong] { throw stubUnavailable() }
    func search(_ query: String) async throws -> SearchResult3 { throw stubUnavailable() }
    func coverArtURL(id: String, size: Int?) async -> URL? { nil }
    func streamURL(songId: String) async -> URL? { nil }
    func star(songIds: [String], albumIds: [String], artistIds: [String]) async throws { throw stubUnavailable() }
    func unstar(songIds: [String], albumIds: [String], artistIds: [String]) async throws { throw stubUnavailable() }
    func getStarred2() async throws -> Starred2 { throw stubUnavailable() }
    func recentlyAddedAlbums(size: Int) async throws -> [AlbumID3] { throw stubUnavailable() }
    func allAlbums() async throws -> [AlbumID3] { throw stubUnavailable() }
    func scrobble(songId: String, submission: Bool) async {}
    func recentlyPlayedAlbums(size: Int) async throws -> [AlbumID3] { throw stubUnavailable() }
    func mostPlayedAlbums(size: Int) async throws -> [AlbumID3] { throw stubUnavailable() }
    func randomSongs(size: Int) async throws -> [Song] { throw stubUnavailable() }
    func smartShuffleQueue(targetSize: Int) async throws -> [DisplayableSong] { throw stubUnavailable() }
    func similarBackfillQueue(targetSize: Int, excludedIds: Set<String>) async throws -> [DisplayableSong] { throw stubUnavailable() }
    func savePlayQueue(songIds: [String], currentIndex: Int, positionSeconds: Double) async throws { throw stubUnavailable() }
    func getPlayQueue() async throws -> SavedPlayQueue? { throw stubUnavailable() }
    func getArtistInfo(forArtistID artistID: String, count: Int) async throws -> ArtistInfo { throw stubUnavailable() }
    func getArtistMBID(forArtistID artistID: String) async throws -> String? { nil }
    func findArtist(byName name: String) async -> ArtistID3? { nil }
    func topSongs(artist: String, count: Int) async throws -> [DisplayableSong] { [] }
}

/// Serves a configurable LocalPlaylistData; everything else is inert.
@MainActor
final class PDDownloadStub: DownloadServiceProtocol {
    var playlistData: LocalPlaylistData?
    var downloadedIDs: Set<String> = []
    var acceptsDownloads = false
    private(set) var downloadedSnapshots: [PlaylistWithSongs] = []

    let progressStream: AsyncStream<[DownloadProgress]> = AsyncStream { $0.finish() }
    func localPlaylistData(playlistId: String, serverId: UUID) async -> LocalPlaylistData? { playlistData }
    func backfillPlaylistSongIds(playlistId: String, serverId: UUID, orderedSongIds: [String]) async {}
    func localAlbumData(albumId: String, serverId: UUID) async -> LocalAlbumData? { nil }
    func downloadedURL(forSongId songId: String, serverId: UUID) async -> URL? { nil }
    func isDownloaded(songId: String, serverId: UUID) async -> Bool { false }
    func downloadedSongIds(serverId: UUID) async -> Set<String> { downloadedIDs }
    func localCoverArtURL(forId coverArtId: String) async -> URL? { nil }
    func persistCover(_ data: Data, forId coverArtId: String) async {}
    func removeCover(forId coverArtId: String) async {}
    func garbageCollectOrphanedCovers(referencedIds: Set<String>) async -> Int { 0 }
    func download(song: Song, serverId: UUID) async throws { throw stubUnavailable() }
    func download(album: AlbumID3, serverId: UUID) async throws { throw stubUnavailable() }
    func download(playlist: PlaylistWithSongs, serverId: UUID) async throws {
        guard acceptsDownloads else { throw stubUnavailable() }
        downloadedSnapshots.append(playlist)
        for entry in playlist.entry ?? [] { downloadedIDs.insert(entry.id) }
    }
    func isDownloading(songId: String, serverId: UUID) async -> Bool { false }
    func isDownloadingAlbum(_ albumId: String) async -> Bool { false }
    func isDownloadingPlaylist(_ playlistId: String) async -> Bool { false }
    func cancelDownload(songId: String, serverId: UUID) async {}
    func remove(songId: String, serverId: UUID) async throws { throw stubUnavailable() }
    func remove(albumId: String, serverId: UUID) async throws { throw stubUnavailable() }
    func remove(playlistId: String, serverId: UUID) async throws { throw stubUnavailable() }
}

/// All playlist mutations throw — unused by the offline-load paths under test.
@MainActor
private final class PDPlaylistStub: PlaylistServiceProtocol {
    private(set) var mutationRequests = 0
    func listPlaylists() async throws -> [Playlist] { throw stubUnavailable() }
    func getPlaylist(id: String) async throws -> PlaylistWithSongs { throw stubUnavailable() }
    @discardableResult
    func createPlaylist(name: String, description: String?) async throws -> PlaylistWithSongs { throw stubUnavailable() }
    func renamePlaylist(id: String, newName: String) async throws { throw stubUnavailable() }
    func updateDescription(id: String, description: String) async throws { throw stubUnavailable() }
    func addTracks(playlistId: String, songs: [Song]) async throws { throw stubUnavailable() }
    func removeTracks(playlistId: String, indices: [Int]) async throws { try refuseMutation() }
    func reorderTracks(playlistId: String, orderedSongIds: [String]) async throws { try refuseMutation() }
    func deletePlaylist(id: String, purgeDownloads: Bool) async throws { throw stubUnavailable() }

    /// Counts the attempt, then fails like an unreachable server.
    private func refuseMutation() throws {
        mutationRequests += 1
        throw stubUnavailable()
    }
}

// MARK: - Tests

/// Answers `playlist(id:)` requests by hand, so a test decides when (and in what
/// order) each in-flight load gets its server response.
@MainActor
private final class ManualPlaylistResponses {
    private var pending: [CheckedContinuation<PlaylistWithSongs, any Error>] = []

    init(serving library: PDLibraryStub) {
        library.playlistLoader = {
            try await withCheckedThrowingContinuation { continuation in
                self.pending.append(continuation)
            }
        }
    }

    /// Yields until at least `count` requests have reached the stub.
    func waitForRequests(_ count: Int) async {
        while pending.count < count { await Task.yield() }
    }

    /// Completes the request at `index` with an empty playlist called `name`.
    func respond(at index: Int, named name: String) {
        let payload = PlaylistWithSongs(id: "playlist-1", name: name, songCount: 0, duration: 0)
        pending[index].resume(returning: payload)
    }
}

@Suite("PlaylistDetailViewModel — offline local fallback")
@MainActor
struct PlaylistDetailOfflineTests {

    /// A downloaded three-minute track; every other field keeps its nil default.
    private func song(_ id: String) -> DisplayableSong {
        DisplayableSong(id: id, title: "Track \(id)", artist: "Artist", duration: 180, isDownloaded: true)
    }

    private func serverState(online: Bool, displayName: String, baseURL: String, isActive: Bool) -> ServerState {
        let state = ServerState()
        state.isOnline = online
        let config = ServerConfig(displayName: displayName, baseURL: baseURL, username: "u", isActive: isActive)
        state.activeServer = ServerSnapshot(from: config)
        return state
    }

    private func model(
        library: PDLibraryStub,
        downloads: PDDownloadStub,
        state: ServerState
    ) -> PlaylistDetailViewModel {
        PlaylistDetailViewModel(
            playlistId: "playlist-1",
            libraryService: library,
            downloadService: downloads,
            playlistService: PDPlaylistStub(),
            toastService: ToastService(),
            serverState: state
        )
    }

    /// A page model whose only server answer is `apiPlaylist` (or a connection
    /// failure when nil) and whose download store holds `playlistData`.
    private func makeVM(playlistData: LocalPlaylistData?, isOnline: Bool, apiPlaylist: PlaylistWithSongs? = nil) -> PlaylistDetailViewModel {
        let downloads = PDDownloadStub()
        downloads.playlistData = playlistData
        let library = PDLibraryStub()
        library.playlistResult = apiPlaylist
        let state = serverState(online: isOnline, displayName: "S", baseURL: "https://s.example.com", isActive: true)
        return model(library: library, downloads: downloads, state: state)
    }

    private func loaded(playlistData: LocalPlaylistData?, isOnline: Bool, apiPlaylist: PlaylistWithSongs? = nil) async -> PlaylistDetailViewModel {
        let page = makeVM(playlistData: playlistData, isOnline: isOnline, apiPlaylist: apiPlaylist)
        await page.load()
        return page
    }

    /// A model for the concurrency tests: online, with hand-answered requests.
    private func manuallyAnsweredModel() -> (PlaylistDetailViewModel, ManualPlaylistResponses) {
        let library = PDLibraryStub()
        let responses = ManualPlaylistResponses(serving: library)
        let state = serverState(online: true, displayName: "Test", baseURL: "https://example.invalid", isActive: false)
        return (model(library: library, downloads: PDDownloadStub(), state: state), responses)
    }

    /// The 200 OK with zero entries that a WARP / Cloudflare edge can return
    /// instead of an error.
    private var emptySuccessPlaylist: PlaylistWithSongs {
        PlaylistWithSongs(id: "playlist-1", name: "Road Trip", songCount: 0, duration: 0)
    }

    @Test("a slower previous load cannot replace a newer playlist result")
    func overlappingLoadsKeepNewestResult() async {
        let (page, responses) = manuallyAnsweredModel()
        let olderLoad = Task { await page.load() }
        await responses.waitForRequests(1)
        let newerLoad = Task { await page.load() }
        await responses.waitForRequests(2)

        responses.respond(at: 1, named: "Latest")
        await newerLoad.value
        responses.respond(at: 0, named: "Stale")
        await olderLoad.value

        #expect(page.name == "Latest")
        #expect(!page.isLoading)
        #expect(page.error == nil)
    }

    private var downloadedPlaylist: LocalPlaylistData {
        LocalPlaylistData(
            playlistId: "playlist-1", name: "Road Trip", coverArtId: nil,
            songs: ["1", "2"].map { song($0) }
        )
    }

    @Test("suspending a presentation invalidates an in-flight load and resumes with a fresh request")
    func suspendedLoadDoesNotPublishAndResumesCleanly() async {
        let (page, responses) = manuallyAnsweredModel()

        let interruptedLoad = Task { await page.load() }
        await responses.waitForRequests(1)
        page.suspendPendingLoad()
        #expect(!page.acceptsPresentationUpdates)

        // The answer arrives after the swipe began; it must not repaint the page
        // that is shrinking away.
        responses.respond(at: 0, named: "Stale")
        await interruptedLoad.value
        #expect(page.name.isEmpty)
        #expect(page.songs.isEmpty)

        let resumedLoad = Task { await page.resumePendingLoadIfNeeded() }
        await responses.waitForRequests(2)
        responses.respond(at: 1, named: "Fresh")
        await resumedLoad.value
        #expect(page.acceptsPresentationUpdates)
        #expect(page.name == "Fresh")
        #expect(!page.isLoading)
    }

    @Test("downloaded playlist falls back to local when the server call fails (stale isOnline)")
    func downloadedPlaylistFallsBackOnServerFailure() async {
        let page = await loaded(playlistData: downloadedPlaylist, isOnline: true)
        #expect(page.songs.count == 2)
        #expect(page.error == nil)
        #expect(page.isOffline == true)
        #expect(page.name == "Road Trip")
    }

    @Test("transient failure with no local copy shows the error, not a false offline state")
    func transientFailureWithoutLocalCopyShowsError() async {
        let page = await loaded(playlistData: nil, isOnline: true)
        #expect(page.error != nil)
        #expect(page.isOffline == false)
        #expect(page.songs.isEmpty)
    }

    @Test("genuinely offline, downloaded playlist loads from local with no server call")
    func offlineDownloadedPlaylistLoadsLocally() async {
        let page = await loaded(playlistData: downloadedPlaylist, isOnline: false)
        #expect(page.songs.count == 2)
        #expect(page.error == nil)
        #expect(page.isOffline == true)
    }

    @Test("genuinely offline, non-downloaded playlist shows the empty state — no error")
    func offlineNonDownloadedShowsEmptyState() async {
        let page = await loaded(playlistData: nil, isOnline: false)
        #expect(page.songs.isEmpty)
        #expect(page.error == nil)
        #expect(page.isOffline == true)
    }

    @Test("a playlist with nothing to show says why")
    func missingPlaylistNamesTheFailure() async {
        let offline = await loaded(playlistData: nil, isOnline: false)
        #expect(offline.loadFailure?.id == UserFacingError.noNetwork.id)
        let failed = await loaded(playlistData: nil, isOnline: true)
        #expect(failed.loadFailure != nil && failed.loadFailure?.id == failed.error?.id)
        let saved = await loaded(playlistData: downloadedPlaylist, isOnline: false)
        #expect(saved.loadFailure == nil)
    }

    // MARK: - Empty success from an edge network (WARP / Cloudflare), which stubs that only throw never exercised

    @Test("empty-success playlist response with a downloaded copy loads local, not Empty")
    func emptySuccessFallsBackToLocal() async {
        let page = await loaded(playlistData: downloadedPlaylist, isOnline: true, apiPlaylist: emptySuccessPlaylist)
        #expect(page.songs.count == 2)
        #expect(page.error == nil)
        #expect(page.isOffline == true)
        #expect(page.name == "Road Trip")
    }

    @Test("empty-success playlist with NO downloaded copy stays empty, no error")
    func emptySuccessNoLocalStaysEmpty() async {
        let page = await loaded(playlistData: nil, isOnline: true, apiPlaylist: emptySuccessPlaylist)
        #expect(page.songs.isEmpty)
        #expect(page.error == nil)
    }
}

@Suite("Generated collections use the playlist pipeline", .serialized)
@MainActor
struct GeneratedPlaylistTests {
    private func state(online: Bool = true) -> ServerState {
        let state = ServerState()
        state.isOnline = online
        state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Fixture", baseURL: "https://fixture.invalid", username: "listener"))
        return state
    }

    private func model(_ state: ServerState, library: PDLibraryStub, download: PDDownloadStub,
                       mutations: PDPlaylistStub? = nil,
                       loader: @escaping @MainActor (Bool) async -> GeneratedPlaylistSnapshot?) -> PlaylistDetailViewModel {
        let source = GeneratedPlaylistSource.personalMix(.getUp)
        return PlaylistDetailViewModel(playlistId: source.id, libraryService: library, downloadService: download,
            playlistService: mutations ?? PDPlaylistStub(), toastService: ToastService(), serverState: state,
            generatedSource: source, generatedLoader: loader)
    }

    @Test func generatedMixLoadsThroughTheStandardViewModelWithoutRemotePlaylistLookup() async {
        let library = PDLibraryStub(), downloads = PDDownloadStub()
        downloads.downloadedIDs = ["b"]
        let updated = Date(timeIntervalSince1970: 100)
        let vm = model(state(), library: library, download: downloads) { _ in
            GeneratedPlaylistSnapshot(name: "Energetic", owner: "listener",
                tracks: ["a", "b"].map { DisplayableSong(id: $0, title: $0) }, updatedAt: updated)
        }
        await vm.load()
        #expect(vm.name == "Energetic")
        #expect(vm.owner == "listener")
        #expect(vm.updatedAt == updated)
        #expect(vm.songs.map(\.id) == ["a", "b"])
        #expect(vm.songs.map(\.isDownloaded) == [false, true])
        #expect(vm.isGenerated && !vm.isOffline && !vm.isLoading)
        #expect(vm.playlistDetail == nil)
        #expect(library.playlistRequests == 0)
        #expect(PlaylistDetailView(playlistId: "luma.mix.getUp", name: "Saved mood").generatedSource == .personalMix(.getUp))
        #expect(PlaylistDetailView(playlistId: "server-playlist", name: "Server playlist").generatedSource == nil)
    }

    @Test func generatedDownloadKeepsALocalPlaylistSnapshotAndCannotMutateTheServer() async throws {
        let library = PDLibraryStub(), downloads = PDDownloadStub(), mutations = PDPlaylistStub()
        library.songLoader = { Song(id: $0, title: $0, suffix: "flac", duration: 180) }
        downloads.acceptsDownloads = true
        let vm = model(state(), library: library, download: downloads, mutations: mutations) { _ in
            GeneratedPlaylistSnapshot(name: "Energetic", owner: "listener",
                tracks: ["a", "b", "a"].map { DisplayableSong(id: $0, title: $0, duration: 180) }, updatedAt: Date())
        }
        await vm.load()
        await vm.downloadPlaylist()
        let saved = try #require(downloads.downloadedSnapshots.first)
        #expect(saved.id == GeneratedPlaylistSource.personalMix(.getUp).id)
        #expect(saved.entry?.map(\.id) == ["a", "b", "a"])
        #expect(saved.entry?.allSatisfy { $0.suffix == "flac" } == true)
        #expect(vm.songs.allSatisfy { $0.isDownloaded })
        await vm.removeTrack(at: 0)
        await vm.moveTracks(from: IndexSet(integer: 0), to: 2)
        #expect(vm.songs.map(\.id) == ["a", "b", "a"])
        #expect(mutations.mutationRequests == 0)
    }

    @Test func generatedOfflinePlaylistUsesItsDownloadedOrderWithoutRebuilding() async {
        let library = PDLibraryStub(), downloads = PDDownloadStub()
        downloads.playlistData = LocalPlaylistData(playlistId: "luma.mix.getUp", name: "Saved mood",
            coverArtId: nil, songs: ["b", "a"].map { DisplayableSong(id: $0, title: $0, isDownloaded: true) })
        var builds = 0
        let vm = model(state(online: false), library: library, download: downloads) { _ in builds += 1; return nil }
        await vm.load()
        #expect(builds == 0 && library.playlistRequests == 0)
        #expect(vm.songs.map(\.id) == ["b", "a"])
        #expect(vm.name == "Saved mood" && vm.isOffline)
    }

    @Test func aLateGeneratedRefreshCannotReplaceTheLatestCollection() async throws {
        let library = PDLibraryStub(), downloads = PDDownloadStub()
        var requests: [CheckedContinuation<GeneratedPlaylistSnapshot?, Never>] = []
        let vm = model(state(), library: library, download: downloads) { _ in
            await withCheckedContinuation { requests.append($0) }
        }
        let first = Task { await vm.load() }
        while requests.count < 1 { await Task.yield() }
        let second = Task { await vm.load(forceRefresh: true) }
        while requests.count < 2 { await Task.yield() }
        func snapshot(_ name: String) -> GeneratedPlaylistSnapshot {
            .init(name: name, owner: "listener", tracks: [DisplayableSong(id: name, title: name)], updatedAt: Date())
        }
        requests[1].resume(returning: snapshot("Latest"))
        await second.value
        requests[0].resume(returning: snapshot("Stale"))
        await first.value
        #expect(vm.name == "Latest" && vm.songs.first?.id == "Latest")
        #expect(!vm.isLoading && library.playlistRequests == 0)
    }
}
