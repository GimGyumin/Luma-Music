// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import ImageIO
import Synchronization
import Foundation
import SwiftSonic
import MediaPlayer
import SwiftUI
import SwiftData
@testable import Luma

// MARK: - Stubs

nonisolated private final class UnexpectedPlaybackRequest: URLProtocol, @unchecked Sendable {
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for original: URLRequest) -> URLRequest { original }
    // Cellular Automatic is allowed to negotiate a transcoded Jellyfin route; the
    // request still has to fail here instead of reaching a real host.
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)) }
    override func stopLoading() {
        // Loading fails straight away, so nothing is left to cancel.
    }
}

/// Every endpoint fails, so AlbumDetailViewModel's offline paths can never reach
/// the server; a failing loadFromAPI is what these tests exercise.
@MainActor
private final class OfflineLibraryDouble: LibraryServiceProtocol {
    private var unavailable: URLError { URLError(.unknown) }

    func song(id _: String) async throws -> Song { throw unavailable }
    /// When set, `album(id:)` hands this back instead of failing. It drives the
    /// empty-but-successful response (200, no songs) that no catch block sees.
    var cannedAlbum: AlbumID3?
    var albumOperation: (() async throws -> AlbumID3)?
    func album(id _: String) async throws -> AlbumID3 {
        if let albumOperation { return try await albumOperation() }
        guard let cannedAlbum else { throw URLError(.notConnectedToInternet) }
        return cannedAlbum
    }
    func artists() async throws -> [ArtistIndex] { throw unavailable }
    var artistOperation: (() async throws -> ArtistID3)?
    func artist(id _: String) async throws -> ArtistID3 {
        guard let artistOperation else { throw unavailable }
        return try await artistOperation()
    }
    func fetchAllTracks(forArtistID _: String) async throws -> [DisplayableSong] { throw unavailable }
    func playlists() async throws -> [Playlist] { throw unavailable }
    func playlist(id _: String) async throws -> PlaylistWithSongs { throw unavailable }
    func search(_: String) async throws -> SearchResult3 { throw unavailable }
    var coverURL: URL?
    var requestedCoverSizes: [Int?] = []
    func coverArtURL(id _: String, size: Int?) async -> URL? {
        requestedCoverSizes.append(size)
        return coverURL
    }
    func streamURL(songId _: String) async -> URL? { nil }
    func star(songIds _: [String], albumIds _: [String], artistIds _: [String]) async throws { throw unavailable }
    func unstar(songIds _: [String], albumIds _: [String], artistIds _: [String]) async throws { throw unavailable }
    func getStarred2() async throws -> Starred2 { throw unavailable }
    func recentlyAddedAlbums(size _: Int) async throws -> [AlbumID3] { throw unavailable }
    var allAlbumsCallCount = 0
    var allAlbumsOperation: (() async throws -> [AlbumID3])?
    func allAlbums() async throws -> [AlbumID3] {
        allAlbumsCallCount += 1
        guard let allAlbumsOperation else { throw unavailable }
        return try await allAlbumsOperation()
    }
    func scrobble(songId _: String, submission _: Bool) async {}
    func recentlyPlayedAlbums(size _: Int) async throws -> [AlbumID3] { throw unavailable }
    func mostPlayedAlbums(size _: Int) async throws -> [AlbumID3] { throw unavailable }
    func randomSongs(size _: Int) async throws -> [Song] { throw unavailable }
    func smartShuffleQueue(targetSize _: Int) async throws -> [DisplayableSong] { throw unavailable }
    func similarBackfillQueue(targetSize _: Int, excludedIds _: Set<String>) async throws -> [DisplayableSong] {
        throw unavailable
    }
    func savePlayQueue(songIds _: [String], currentIndex _: Int, positionSeconds _: Double) async throws {
        throw unavailable
    }
    func getPlayQueue() async throws -> SavedPlayQueue? { throw unavailable }
    func getArtistInfo(forArtistID _: String, count _: Int) async throws -> ArtistInfo { throw unavailable }
    func getArtistMBID(forArtistID _: String) async throws -> String? { nil }
    func findArtist(byName _: String) async -> ArtistID3? { nil }
    func topSongs(artist _: String, count _: Int) async throws -> [DisplayableSong] { [] }
}

/// Hands out a configurable LocalAlbumData; every other member is inert.
@MainActor
private final class OfflineDownloadDouble: DownloadServiceProtocol {
    var storedAlbum: LocalAlbumData?
    var coverURLs: [String: URL] = [:]
    var persistedCovers: [String: Data] = [:]
    var coverURLOperation: ((String) async -> URL?)?
    var downloadedIDsOperation: (() async -> Set<String>)?
    private var unavailable: URLError { URLError(.unknown) }

    let progressStream = AsyncStream<[DownloadProgress]> { $0.finish() }
    func localAlbumData(albumId _: String, serverId _: UUID) async -> LocalAlbumData? { storedAlbum }
    func downloadedURL(forSongId _: String, serverId _: UUID) async -> URL? { nil }
    func isDownloaded(songId _: String, serverId _: UUID) async -> Bool { false }
    func downloadedSongIds(serverId _: UUID) async -> Set<String> {
        guard let downloadedIDsOperation else { return [] }
        return await downloadedIDsOperation()
    }
    func localCoverArtURL(forId coverID: String) async -> URL? {
        guard let coverURLOperation else { return coverURLs[coverID] }
        return await coverURLOperation(coverID)
    }
    func persistCover(_ data: Data, forId coverID: String) async { persistedCovers[coverID] = data }
    func removeCover(forId _: String) async {}
    func garbageCollectOrphanedCovers(referencedIds _: Set<String>) async -> Int { 0 }
    func localPlaylistData(playlistId _: String, serverId _: UUID) async -> LocalPlaylistData? { nil }
    func backfillPlaylistSongIds(playlistId _: String, serverId _: UUID, orderedSongIds _: [String]) async {}
    func download(song _: Song, serverId _: UUID) async throws { throw unavailable }
    func download(album _: AlbumID3, serverId _: UUID) async throws { throw unavailable }
    func download(playlist _: PlaylistWithSongs, serverId _: UUID) async throws { throw unavailable }
    func isDownloading(songId _: String, serverId _: UUID) async -> Bool { false }
    func isDownloadingAlbum(_: String) async -> Bool { false }
    func isDownloadingPlaylist(_: String) async -> Bool { false }
    func cancelDownload(songId _: String, serverId _: UUID) async {}
    func remove(songId _: String, serverId _: UUID) async throws { throw unavailable }
    func remove(albumId _: String, serverId _: UUID) async throws { throw unavailable }
    func remove(playlistId _: String, serverId _: UUID) async throws { throw unavailable }
}

// MARK: - Tests

@Suite("AlbumDetailViewModel — offline local fallback")
@MainActor
struct AlbumDetailOfflineTests {
    @Test func downloadedCopyrightIsRestoredFromTrackComments() async {
        let credit = "℗ 2024 Fixture Records\n© 2024 Fixture Records"
        let data = LocalAlbumData(
            albumId: "album-1", albumName: "Album", artistName: "Artist", coverArtId: nil,
            songs: [DisplayableSong(id: "s1", title: "Song", duration: 180,
                                    comment: "Album description.\n\n[[COPYRIGHT]]\(credit)[[/COPYRIGHT]]")]
        )
        let detail = makeModel(stored: data, online: false)
        await detail.load()
        #expect(detail.trackCopyright == credit)
        #expect(detail.isOffline)
    }

    @Test func localReloadClearsCopyrightWhenTracksNoLongerCarryIt() async {
        let detail = makeModel(stored: downloadedCopy, online: false)
        detail.trackCopyright = "℗ 2020 An older credit"
        await detail.load()
        #expect(detail.trackCopyright == nil)
    }

    @Test func onlineAlbumDiscardsEmptyLabelsWithoutLosingValidOwner() async {
        let description = String(repeating: "Fixture album description. ", count: 6)
        let album = AlbumID3(
            id: "album-1", name: "Album", songCount: 1, duration: 180,
            recordLabels: [RecordLabel(name: " \n"), RecordLabel(name: " Fixture Records ")],
            song: [DisplayableSong(id: "s1", title: "Song", duration: 180, comment: description).asSong()]
        )
        let detail = makeModel(stored: nil, online: true, served: album)
        await detail.load()
        #expect(detail.recordLabels == ["Fixture Records"])
        #expect(detail.trackCopyright == nil)
        #expect(!detail.isOffline)
    }

    @Test func closingAfterPrimaryLoadRejectsLateMoreByAndKeepsTheOutgoingFrameStable() async throws {
        let library = OfflineLibraryDouble()
        let description = String(repeating: "Fixture album description. ", count: 6)
        let song = DisplayableSong(id: "s1", title: "Song", duration: 180, comment: description).asSong()
        library.cannedAlbum = AlbumID3(id: "album-1", name: "Visible album", songCount: 1, duration: 180,
                                      artist: "Artist", artistId: "artist-1", song: [song])
        var pending: CheckedContinuation<ArtistID3, any Error>?
        library.artistOperation = { try await withCheckedThrowingContinuation { pending = $0 } }
        let state = ServerState()
        state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "u"))
        let detail = AlbumDetailViewModel(albumId: "album-1", libraryService: library,
            downloadService: OfflineDownloadDouble(), toastService: ToastService(), serverState: state)
        let loading = Task { await detail.load() }
        while pending == nil { await Task.yield() }
        try #require(detail.isPrimaryContentReady)
        let loadingBeforeClose = detail.isLoading
        let moreByBeforeClose = detail.isLoadingMoreAlbums
        detail.suspendPendingLoad()
        // This service deliberately completes despite the page beginning dismissal.
        pending?.resume(returning: ArtistID3(id: "artist-1", name: "Artist", album: [
            AlbumID3(id: "another", name: "Late album", songCount: 1, duration: 180)
        ]))
        await loading.value
        #expect(detail.albumName == "Visible album")
        #expect(detail.songs.map(\.id) == ["s1"])
        #expect(detail.moreAlbumsByArtist.isEmpty)
        #expect(detail.isLoading == loadingBeforeClose)
        #expect(detail.isLoadingMoreAlbums == moreByBeforeClose)
        // A late SwiftUI task restart must not fetch/repaint a page already leaving.
        library.cannedAlbum = AlbumID3(id: "album-1", name: "Must not appear", songCount: 0, duration: 0)
        await detail.load()
        #expect(detail.albumName == "Visible album")
        // A return callback queued just before another departure must not reopen
        // publication after the lifecycle controller cancels it.
        let cancelledReturn = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await detail.resumePendingLoadIfNeeded()
        }
        await cancelledReturn.value
        #expect(!detail.acceptsPresentationUpdates)
        library.artistOperation = nil
        library.cannedAlbum = AlbumID3(id: "album-1", name: "Visible album", songCount: 1, duration: 180, song: [song])
        await detail.resumePendingLoadIfNeeded()
        #expect(detail.isPrimaryContentReady)
        #expect(!detail.isLoading)
    }

    @Test func cancelledRefreshKeepsPublishedAlbumVisible() async throws {
        let library = OfflineLibraryDouble()
        let album = AlbumID3(id: "album-1", name: "Visible album", songCount: 1, duration: 180,
                             song: [DisplayableSong(id: "s1", title: "Song", duration: 180).asSong()])
        library.cannedAlbum = album
        let state = ServerState()
        state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "u"))
        let detail = AlbumDetailViewModel(albumId: "album-1", libraryService: library,
            downloadService: OfflineDownloadDouble(), toastService: ToastService(), serverState: state)
        await detail.load()
        try #require(detail.isPrimaryContentReady)
        var pending: CheckedContinuation<AlbumID3, any Error>?
        library.albumOperation = { try await withCheckedThrowingContinuation { pending = $0 } }
        let refresh = Task { await detail.load() }
        while pending == nil { await Task.yield() }
        #expect(detail.isPrimaryContentReady)
        #expect(detail.albumName == "Visible album")
        #expect(detail.songs.map(\.id) == ["s1"])
        refresh.cancel()
        pending?.resume(throwing: CancellationError())
        await refresh.value
        #expect(detail.isPrimaryContentReady)
        #expect(!detail.isLoading)
        #expect(detail.error == nil)
        #expect(detail.songs.map(\.id) == ["s1"])
    }

    @Test func successfulOnlineCatalogPublishesAllTracksTogether() async throws {
        let library = OfflineLibraryDouble()
        var pending: CheckedContinuation<AlbumID3, any Error>?
        library.albumOperation = { try await withCheckedThrowingContinuation { pending = $0 } }
        let download = OfflineDownloadDouble()
        download.storedAlbum = downloadedCopy
        let sessionState = ServerState()
        sessionState.isOnline = true
        sessionState.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "u"))
        let detail = AlbumDetailViewModel(albumId: "album-1", libraryService: library,
            downloadService: download, toastService: ToastService(), serverState: sessionState)
        let album = try JSONDecoder().decode(AlbumID3.self, from: Data("""
        {"id":"album-1","name":"Catalog","songCount":3,"duration":300,"created":0,"song":[{"id":"s1","title":"One","duration":100,"isDir":false},{"id":"s2","title":"Two","duration":100,"isDir":false},{"id":"s3","title":"Three","duration":100,"isDir":false}]}
        """.utf8))
        let load = Task { await detail.load() }
        while pending == nil { await Task.yield() }
        #expect(detail.songs.isEmpty)
        #expect(!detail.isPrimaryContentReady)
        pending?.resume(returning: album)
        await load.value
        #expect(detail.songs.map(\.id) == ["s1", "s2", "s3"])
        #expect(detail.isPrimaryContentReady)
        #expect(!detail.isOffline)
    }

    @Test func firstEntryPublishesTracksBeforeDownloadReconciliation() async {
        let library = OfflineLibraryDouble()
        let song = DisplayableSong(id: "s1", title: "Song", duration: 180).asSong()
        library.cannedAlbum = AlbumID3(id: "album-1", name: "Album", songCount: 1, duration: 180, song: [song])
        let downloads = OfflineDownloadDouble()
        var pending: CheckedContinuation<Set<String>, Never>?
        downloads.downloadedIDsOperation = { await withCheckedContinuation { pending = $0 } }
        let state = ServerState()
        state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "u"))
        let detail = AlbumDetailViewModel(albumId: "album-1", libraryService: library,
            downloadService: downloads, toastService: ToastService(), serverState: state)

        let loading = Task { await detail.loadIfNeeded() }
        while pending == nil { await Task.yield() }
        #expect(detail.isPrimaryContentReady)
        #expect(!detail.isLoading)
        #expect(detail.songs.map(\.id) == ["s1"])
        pending?.resume(returning: ["s1"])
        await loading.value
        #expect(detail.songs.first?.isDownloaded == true)
    }

    @Test func appearanceCallbacksShareFirstLoadAndResumeAfterCancellation() async {
        let library = OfflineLibraryDouble()
        var pending: [CheckedContinuation<AlbumID3, any Error>] = []
        var requests = 0
        library.albumOperation = {
            requests += 1
            guard requests == 1 else { throw URLError(.badServerResponse) }
            return try await withCheckedThrowingContinuation { pending.append($0) }
        }
        let state = ServerState()
        state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "u"))
        let detail = AlbumDetailViewModel(albumId: "album-1", libraryService: library,
            downloadService: OfflineDownloadDouble(), toastService: ToastService(), serverState: state)

        let first = Task { await detail.loadIfNeeded() }
        while pending.isEmpty { await Task.yield() }
        await detail.loadIfNeeded()
        await detail.resumePendingLoadIfNeeded()
        #expect(requests == 1)
        first.cancel()
        for waiter in pending { waiter.resume(throwing: CancellationError()) }
        await first.value
        #expect(!detail.isLoading)
        #expect(!detail.isPrimaryContentReady)

        library.albumOperation = nil
        library.cannedAlbum = AlbumID3(id: "album-1", name: "Recovered", songCount: 0, duration: 0)
        await detail.resumePendingLoadIfNeeded()
        #expect(detail.isPrimaryContentReady)
        #expect(detail.albumName == "Recovered")
    }

    @Test func resumedCoverProgressCountsDiskFilesAndExcludesFailures() {
        let state = AlbumCoverPreloadState()
        state.alreadyPrepared = 60
        state.total = 40
        #expect(state.fraction == 0.6)
        state.completed = 10
        #expect(state.fraction == 0.7)
        state.failed = 2
        #expect(state.availableCompleted == 68)
        #expect(state.libraryTotal == 100)
        #expect(state.fraction == 0.68)
    }

    @Test func downloadedSubsetIsWithheldUntilOnlineCatalogOrFailure() async throws {
        let library = OfflineLibraryDouble()
        var pending: CheckedContinuation<AlbumID3, any Error>?
        library.albumOperation = { try await withCheckedThrowingContinuation { pending = $0 } }
        let download = OfflineDownloadDouble()
        download.storedAlbum = downloadedCopy
        let sessionState = ServerState()
        sessionState.isOnline = true
        sessionState.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "u"))
        let detail = AlbumDetailViewModel(albumId: "album-1", libraryService: library,
            downloadService: download, toastService: ToastService(), serverState: sessionState)
        let load = Task { await detail.load() }
        while pending == nil { await Task.yield() }
        #expect(!detail.isPrimaryContentReady)
        #expect(detail.songs.isEmpty)
        #expect(detail.isLoading)
        pending?.resume(throwing: URLError(.timedOut))
        await load.value
        #expect(detail.songs.count == 2)
        #expect(detail.isPrimaryContentReady)
        #expect(detail.error == nil)
        #expect(!detail.isLoading)
    }

    @Test func oversizedValidCoverIsDecodedWithoutRefetching() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        data.append(Data(repeating: 0, count: 300_000))
        try data.write(to: file)
        let download = OfflineDownloadDouble()
        download.coverURLs["cover@thumb"] = file
        let library = SearchLibraryStub()
        let cache = ArtworkImageCache(downloadService: download, libraryService: library)
        #expect(await cache.load(coverArtId: "cover", tier: .thumb) != nil)
        #expect(library.coverSizes.isEmpty)
    }

    @Test("Uncached Automatic and Lossless request original bytes without negotiation on both networks")
    func uncachedOriginalRouting() async throws {
        let suite = "LumaResolverTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = StreamingSettings(defaults: defaults)
        let oldWiFi = settings.wifiFormat
        let oldCellular = settings.cellularFormat
        defer {
            settings.wifiFormat = oldWiFi
            settings.cellularFormat = oldCellular
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UnexpectedPlaybackRequest.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let baseURL = try #require(URL(string: "https://music.example.com/proxy"))
        let jellyfinClient = try JellyfinClient(serverBaseURL: baseURL, accessToken: "test-token",
                                               deviceID: "test", session: session)
        let clients = [
            SwiftSonicClient(configuration: ServerConfiguration(serverURL: baseURL, username: "u", password: "p"),
                             transport: StubHTTPTransport(outcome: .urlError(.unsupportedURL)), retryPolicy: .none),
            JellyfinMusicTransport(client: jellyfinClient, user: JellyfinUser(id: "user", name: "User"))
                .makeMusicClient(serverURL: baseURL),
        ]
        let guid = "1234567890abcdef1234567890abcdef"
        let songID = try #require(NavidromeJellyfinIDCodec.canonicalID(fromJellyfinGUID: guid))
        let song = DisplayableSong(id: songID, title: "Original", audioFormat: "flac",
                                  bitRate: 1_411, bitDepth: 16, samplingRate: 44_100, channelCount: 2)
        let server = MockServerService()
        server.state.isOnline = true
        server.state.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "Test", baseURL: baseURL.absoluteString, username: "u"))
        server.credentials = ServerCredentials(password: "p", customHeaders: ["X-Test-Header": "preserved"])
        let inMemoryStore = try ModelContainer.luma(inMemory: true)
        let jellyfin = JellyfinService(serverService: server, keychain: MockKeychain(),
            modelContainer: inMemoryStore,
            deviceIdentity: .init(id: "test", name: "Test", clientName: "Luma", clientVersion: "1"), session: session)
        let serverID = try #require(server.state.activeServer?.id)
        let resolver = MediaResolver(downloadService: OfflineDownloadDouble(), cacheService: MockCacheService(),
            serverService: server, serverState: server.state, streamingSettings: settings, jellyfinService: jellyfin)
        for (index, client) in clients.enumerated() {
            settings.jellyfinRoute = .automatic
            server.musicClient = client
            for format in [CacheFormat.matchStream, .flacOriginal] {
                settings.wifiFormat = format
                settings.cellularFormat = format
                for cellular in [false, true] {
                    server.state.isExpensive = cellular
                    server.state.isCellularConnection = cellular
                    _ = settings.currentAdaptiveCeiling(isLimited: cellular)
                    let source = try await resolver.resolve(songId: songID, serverId: serverID, song: song)
                    guard case .stream(let url, let headers, let context, _, _) = source else {
                        Issue.record("Expected a network stream")
                        return
                    }
                    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                    let expectsOriginal = !cellular || format == .flacOriginal
                    if expectsOriginal {
                        if index == 0 {
                            #expect(query.first { $0.name == "format" }?.value == "raw")
                            #expect(!query.contains { $0.name == "maxBitRate" })
                        } else {
                            #expect(url.path == "/proxy/jellyfin/Items/\(guid)/File")
                        }
                        #expect(!AudioQualityClassifier.isLossyTranscodeStream(source))
                    } else {
                        let codec = try #require(CacheFormat.aac256.subsonicFormat)
                        if index == 0 {
                            #expect(query.first { $0.name == "format" }?.value == codec)
                            #expect(query.first { $0.name == "maxBitRate" }?.value ==
                                    String(CacheFormat.aac256.subsonicMaxBitRate ?? 0))
                        } else {
                            #expect(url.path == "/proxy/jellyfin/Audio/\(guid)/stream.\(codec)")
                            #expect(url.absoluteString.contains("Static=false"))
                        }
                        #expect(AudioQualityClassifier.isLossyTranscodeStream(source))
                    }
                    #expect(headers["X-Test-Header"] == "preserved")
                    #expect(context == nil)
                }
            }
            // The Wi-Fi preset must not leak into cellular playback, and source FLAC
            // must not override explicitly selected AAC/Opus in Automatic delivery mode.
            settings.wifiFormat = .flacOriginal
            server.state.isCellularConnection = true
            server.state.isExpensive = false // The concrete cellular path alone is sufficient.
            // Exercise both music-client adapters without HLS negotiation. The separate
            // routing policy tests cover HLS-capable PlaybackInfo responses.
            let qualityResolver = MediaResolver(downloadService: OfflineDownloadDouble(), cacheService: MockCacheService(),
                serverService: server, serverState: server.state, streamingSettings: settings)
            let incompleteSong = DisplayableSong(id: songID, title: "Incomplete", audioFormat: "flac")
            for quality in [CacheFormat.aac256, .aac128, .opus_128] {
                settings.cellularFormat = quality
                for route in [JellyfinPlaybackRoute.automatic, .openSubsonic] {
                    settings.jellyfinRoute = route
                    let converted = try await qualityResolver.resolve(songId: songID, serverId: serverID, song: incompleteSong)
                    guard case .stream(let url, _, _, _, _) = converted else {
                        Issue.record("Expected a converted network stream")
                        return
                    }
                    let codec = try #require(quality.subsonicFormat)
                    if index == 0 {
                        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                        #expect(query.first { $0.name == "format" }?.value == codec)
                        #expect(query.first { $0.name == "maxBitRate" }?.value == String(quality.subsonicMaxBitRate!))
                    } else {
                        #expect(url.path == "/proxy/jellyfin/Audio/\(guid)/stream.\(codec)")
                        #expect(url.absoluteString.contains("Static=false"))
                    }
                    #expect(AudioQualityClassifier.isLossyTranscodeStream(converted))
                }
            }
            server.state.isCellularConnection = false
        }
    }

    @Test("A lossy ceiling learned from underruns steps Automatic down for a lossless original")
    func learnedCeilingOverridesAutomaticOriginal() async throws {
        let suite = "LumaResolverCeiling." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = StreamingSettings(defaults: defaults)
        settings.wifiFormat = .matchStream
        settings.cellularFormat = .matchStream
        settings.losslessAudioEnabled = true
        let baseURL = try #require(URL(string: "https://music.example.com/proxy"))
        let server = MockServerService()
        server.state.isOnline = true
        server.state.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "Test", baseURL: baseURL.absoluteString, username: "u"))
        server.credentials = ServerCredentials(password: "p", customHeaders: [:])
        server.musicClient = SwiftSonicClient(
            configuration: ServerConfiguration(serverURL: baseURL, username: "u", password: "p"),
            transport: StubHTTPTransport(outcome: .urlError(.unsupportedURL)), retryPolicy: .none)
        let resolver = MediaResolver(downloadService: OfflineDownloadDouble(), cacheService: MockCacheService(),
            serverService: server, serverState: server.state, streamingSettings: settings)
        let serverID = try #require(server.state.activeServer?.id)
        let song = DisplayableSong(id: "learned-ceiling", title: "Track", audioFormat: "flac",
                                   bitRate: 1_411, bitDepth: 16, samplingRate: 44_100, channelCount: 2)
        // Set after the formats: assigning a format clears the session ceiling.
        settings.adaptiveCeiling = .aac128
        let source = try await resolver.resolve(songId: song.id, serverId: serverID, song: song)
        guard case .stream(let url, _, _, _, _) = source else {
            Issue.record("Expected a network stream")
            return
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first { $0.name == "format" }?.value == CacheFormat.aac128.subsonicFormat)
        #expect(query.first { $0.name == "maxBitRate" }?.value ==
                String(CacheFormat.aac128.subsonicMaxBitRate ?? 0))
    }

    @Test("Automatic on an unmeasured metered link starts at AAC; a slow Wi-Fi link keeps its original")
    func unmeasuredMeteredAutomaticStartsAtAAC() async throws {
        let suite = "LumaResolverUnmeasured." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = StreamingSettings(defaults: defaults)
        settings.wifiFormat = .matchStream
        settings.cellularFormat = .matchStream
        settings.losslessAudioEnabled = true
        let baseURL = try #require(URL(string: "https://music.example.com/proxy"))
        let server = MockServerService()
        server.state.isOnline = true
        server.state.isCellularConnection = true
        server.state.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "Test", baseURL: baseURL.absoluteString, username: "u"))
        server.credentials = ServerCredentials(password: "p", customHeaders: [:])
        server.musicClient = SwiftSonicClient(
            configuration: ServerConfiguration(serverURL: baseURL, username: "u", password: "p"),
            transport: StubHTTPTransport(outcome: .urlError(.unsupportedURL)), retryPolicy: .none)
        let resolver = MediaResolver(downloadService: OfflineDownloadDouble(), cacheService: MockCacheService(),
            serverService: server, serverState: server.state, streamingSettings: settings)
        let serverID = try #require(server.state.activeServer?.id)
        let song = DisplayableSong(id: "unmeasured-cellular", title: "Track", audioFormat: "flac",
                                   bitRate: 1_411, bitDepth: 16, samplingRate: 44_100, channelCount: 2)
        let source = try await resolver.resolve(songId: song.id, serverId: serverID, song: song)
        guard case .stream(let url, _, _, _, _) = source else {
            Issue.record("Expected a network stream")
            return
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first { $0.name == "format" }?.value == CacheFormat.aac256.subsonicFormat)
        #expect(query.first { $0.name == "maxBitRate" }?.value ==
                String(CacheFormat.aac256.subsonicMaxBitRate ?? 0))
        #expect(AudioQualityClassifier.isLossyTranscodeStream(source))

        server.state.isCellularConnection = false
        server.state.isExpensive = false
        server.state.isNetworkConstrained = false
        server.state.measuredBytesPerSecond = 10_000
        let slowWiFi = try await resolver.resolve(songId: song.id, serverId: serverID, song: song)
        #expect(!AudioQualityClassifier.isLossyTranscodeStream(slowWiFi))
    }

    @Test func wifiUpgradeBypassesLossyCacheAndHonorsQualityPreference() async throws {
        let suite = "QualityUpgradeResolver.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = StreamingSettings(defaults: defaults)
        let cache = MockCacheService()
        cache.cachedFileURL = URL(fileURLWithPath: "/tmp/cached-lossy.aac")
        let server = MockServerService()
        let base = try #require(URL(string: "https://example.invalid/proxy"))
        server.state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: base.absoluteString, username: "fixture"))
        server.state.playbackNetworkPath = PlaybackNetworkPath(online: true, wifi: true, cellular: false, expensive: false, constrained: false)
        server.musicClient = SwiftSonicClient(configuration: ServerConfiguration(serverURL: base, username: "u", password: "p"),
            transport: StubHTTPTransport(outcome: .urlError(.unsupportedURL)), retryPolicy: .none)
        server.credentials = ServerCredentials(password: "p", customHeaders: ["X-Fixture": "retained"])
        let serverID = try #require(server.state.activeServer?.id)
        let resolver = MediaResolver(downloadService: OfflineDownloadDouble(), cacheService: cache,
            serverService: server, serverState: server.state, streamingSettings: settings)
        let song = DisplayableSong(id: "original", title: "Track", audioFormat: "flac", bitDepth: 16, samplingRate: 44_100)
        settings.wifiFormat = .aac256
        #expect(try await resolver.resolveLosslessUpgrade(song: song, serverId: serverID) == nil)
        settings.wifiFormat = .flacOriginal
        settings.losslessAudioEnabled = false
        #expect(try await resolver.resolveLosslessUpgrade(song: song, serverId: serverID) == nil)
        cache.cachedFileURL = nil
        let capped = try await resolver.resolve(songId: song.id, serverId: serverID, song: song)
        let cappedQuery = URLComponents(url: capped.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(cappedQuery.contains { $0.name == "format" && $0.value == "aac" })
        #expect(cappedQuery.contains { $0.name == "maxBitRate" && $0.value == "256" })
        settings.losslessAudioEnabled = true
        cache.cachedFileURL = URL(fileURLWithPath: "/tmp/cached-lossy.aac")
        let source = try #require(try await resolver.resolveLosslessUpgrade(song: song, serverId: serverID))
        #expect(!source.isLocal)
        #expect(!AudioQualityClassifier.isLossyTranscodeStream(source))
        #expect(source.customHeaders["X-Fixture"] == "retained")
        let query = URLComponents(url: source.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.contains { $0.name == "format" && $0.value == "raw" })
        #expect(query.contains { $0.name == "id" && $0.value == song.id })
    }

    @Test("Cached audio wins over lossless quality and bitstream streaming, online or offline")
    func cachedAudioHasPriority() async throws {
        let suite = "LumaResolverTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = StreamingSettings(defaults: defaults)
        let oldWiFi = settings.wifiFormat
        let oldCellular = settings.cellularFormat
        defer {
            settings.wifiFormat = oldWiFi
            settings.cellularFormat = oldCellular
        }
        settings.wifiFormat = .flacOriginal
        settings.cellularFormat = .flacOriginal
        let cache = MockCacheService()
        let cachedURL = FileManager.default.temporaryDirectory.appendingPathComponent("cached-track.aac")
        cache.cachedFileURL = cachedURL
        // Network methods throw: a cache hit must never try to construct a streaming client.
        let server = MockServerService()
        let resolver = MediaResolver(downloadService: OfflineDownloadDouble(), cacheService: cache,
                                     serverService: server, serverState: server.state, streamingSettings: settings)
        for online in [true, false] {
            for cellular in [true, false] {
                server.state.isOnline = online
                server.state.isExpensive = cellular
                for format in ["FLAC", "EAC3"] {
                    let track = DisplayableSong(id: "cached", title: "Track", audioFormat: format)
                    let source = try await resolver.resolve(songId: track.id, serverId: UUID(), song: track)
                    guard case .cached(let url, _) = source else {
                        Issue.record("A cached track must be resolved before streaming quality or routing")
                        return
                    }
                    #expect(url == cachedURL)
                }
            }
        }
    }

    @Test("Manual server routes bypass Automatic fast paths and keep their original names")
    func manualStreamingRoutes() async throws {
        let suite = "LumaManualRoutes." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = StreamingSettings(defaults: defaults)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UnexpectedPlaybackRequest.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let baseURL = try #require(URL(string: "https://music.example.com/proxy"))
        let guid = "1234567890abcdef1234567890abcdef"
        let songID = try #require(NavidromeJellyfinIDCodec.canonicalID(fromJellyfinGUID: guid))
        let song = DisplayableSong(id: songID, title: "Original", audioFormat: "flac",
            bitRate: 1_411, bitDepth: 16, samplingRate: 44_100, channelCount: 2)
        let server = MockServerService()
        server.state.isOnline = true
        let serverID = UUID()
        server.state.activeServer = ServerSnapshot(from: ServerConfig(id: serverID,
            displayName: "Test", baseURL: baseURL.absoluteString, username: "u"))
        server.credentials = ServerCredentials(password: "p", customHeaders: ["X-Test": "preserved"], jellyfinAccessToken: "test-token")
        server.musicClient = SwiftSonicClient(configuration: ServerConfiguration(serverURL: baseURL, username: "u", password: "p"),
            transport: StubHTTPTransport(outcome: .urlError(.unsupportedURL)), retryPolicy: .none)
        let inMemoryStore = try ModelContainer.luma(inMemory: true)
        let jellyfin = JellyfinService(serverService: server, keychain: MockKeychain(),
            modelContainer: inMemoryStore,
            deviceIdentity: .init(id: "test", name: "Test", clientName: "Luma", clientVersion: "1"), session: session)
        let resolver = MediaResolver(downloadService: OfflineDownloadDouble(), cacheService: MockCacheService(),
            serverService: server, serverState: server.state, streamingSettings: settings, jellyfinService: jellyfin)
        let cases: [(JellyfinPlaybackRoute, String, String)] = [
            (.directPlay, "/Audio/" + guid + "/stream", "Direct Play"),
            (.universal, "/Audio/" + guid + "/universal", "Universal Transcoding"),
            (.hls, "/Audio/" + guid + "/main.m3u8", "HLS"),
            (.originalFile, "/Items/" + guid + "/File", "Original File"),
            (.openSubsonic, "/rest/stream", "OpenSubsonic"),
        ]
        for format in [CacheFormat.aac128, .matchStream, .flacOriginal] {
            settings.wifiFormat = format
            for (route, path, name) in cases {
                settings.jellyfinRoute = route
                let source = try await resolver.resolve(songId: songID, serverId: serverID, song: song)
                if format == .flacOriginal, route.isLossyTranscoding {
                    // Blocked while lossless is chosen: Automatic streams the original.
                    #expect(source.url.path.contains("/rest/stream"))
                    #expect(source.url.query?.contains("format=raw") == true)
                    continue
                }
                if route.isLossyTranscoding {
                    #expect(source.url.absoluteString.lowercased().contains("audiocodec=aac"))
                }
                #expect(source.url.path.contains(path))
                #expect(source.customHeaders["X-Test"] == "preserved")
                #expect(PlaybackDetails(source: source, usesSystemPlayer: true).method.rawValue == name)
                if route != .openSubsonic { #expect(source.jellyfinPlaybackContext?.route == route) }
                if route == .universal { #expect(source.url.absoluteString.contains("Static=false")) }
            }
        }
    }

    @Test("Unsupported manual Jellyfin routing fails instead of silently switching methods")
    func unavailableManualRoute() async throws {
        let suite = "LumaUnsupportedRoute." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = StreamingSettings(defaults: defaults)
        settings.jellyfinRoute = .hls
        let server = MockServerService()
        server.state.isOnline = true
        server.state.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "Test", baseURL: "https://example.invalid", username: "test"))
        let serverID = try #require(server.state.activeServer?.id)
        let cache = MockCacheService()
        let resolver = MediaResolver(downloadService: OfflineDownloadDouble(), cacheService: cache,
            serverService: server, serverState: server.state, streamingSettings: settings)
        let song = DisplayableSong(id: "not-jellyfin", title: "Track", audioFormat: "flac")
        do {
            _ = try await resolver.resolve(songId: song.id, serverId: serverID, song: song)
            Issue.record("An unavailable explicit route must not be replaced by an automatic original URL")
        } catch LumaError.playbackMethodUnavailable { }
        cache.cachedFileURL = URL(fileURLWithPath: "/tmp/cached-track.aac")
        let local = try await resolver.resolve(songId: song.id, serverId: serverID, song: song)
        #expect(local.isLocal)
    }

    @Test("Album separators retain their width and contrast on light and dark backgrounds")
    func albumSeparatorRendering() throws {
        for width in [240.0, 380.0] {
            for dark in [false, true] {
                let renderer = ImageRenderer(content: AlbumTrackDivider(color: (dark ? Color.white : .black).opacity(0.5))
                    .frame(width: width)
                    .background(dark ? Color.black : .white))
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                #expect(image.width == Int(width * 2))
                // The production divider has always been 0.5 pt on iOS and 1 pt on
                // macOS. Keep an exact pixel assertion at the explicit 2x render scale.
                #expect(image.height == 1)
                var pixel = [UInt8](repeating: 0, count: 4)
                let sampled = pixel.withUnsafeMutableBytes { bytes -> Bool in
                    guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                        bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    return true
                }
                #expect(sampled)
                #expect(pixel[0] > 80 && pixel[0] < 200)
                #expect(pixel[3] == 255)
            }
        }
    }

    @Test("Album track titles wrap at phone widths")
    func albumTitleWrapping() throws {
        let cache = ArtworkImageCache(downloadService: OfflineDownloadDouble(), libraryService: OfflineLibraryDouble())
        let short = DisplayableSong(id: "1", title: "Thriller", artist: "Michael Jackson")
        let long = DisplayableSong(id: "2", title: "Medley: I Want You Back / ABC / The Love You Save (Live from the 1981 U.S. Tour)", artist: "The Jacksons")
        for width in [300.0, 380.0] {
            let shortRenderer = ImageRenderer(content: SongRow(song: short, index: 1, showArtist: false)
                .reservingArtistSpace().frame(width: width).environment(cache))
            let longRenderer = ImageRenderer(content: SongRow(song: long, index: 2)
                .reservingArtistSpace().frame(width: width).environment(cache))
            let a = try #require(shortRenderer.uiImage)
            let b = try #require(longRenderer.uiImage)
            #expect(b.size.height > a.size.height)
            #expect(abs(b.size.width - width) < 0.5)
        }
    }

    @Test("Hidden album artists do not leave an empty subtitle row")
    func compactAlbumRows() throws {
        let cache = ArtworkImageCache(downloadService: OfflineDownloadDouble(), libraryService: OfflineLibraryDouble())
        let song = DisplayableSong(id: "1", title: "Thriller", artist: "Michael Jackson")
        let compact = ImageRenderer(content: SongRow(song: song, index: 1, showArtist: false)
            .reservingArtistSpace().frame(width: 320).environment(cache))
        let expanded = ImageRenderer(content: SongRow(song: song, index: 1, showArtist: true)
            .reservingArtistSpace().frame(width: 320).environment(cache))
        let a = try #require(compact.uiImage)
        let b = try #require(expanded.uiImage)
        #expect(b.size.height > a.size.height + 10)
        #expect(abs(a.size.width - b.size.width) < 0.5)
    }

    @Test("Repeated metadata updates retain the published Now Playing artwork")
    func repeatedNowPlayingMetadataPreservesArtwork() async throws {
        let pngFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: pngFile) }
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        try data.write(to: pngFile)
        let download = OfflineDownloadDouble()
        download.coverURLs["album@hero"] = pngFile
        let cache = ArtworkImageCache(downloadService: download, libraryService: OfflineLibraryDouble())
        let service = NowPlayingService(playerService: MockPlayerService(), artworkImageCache: cache)
        let snapshot = NowPlayingSnapshot(title: "Song", artist: "Artist", album: "Album", duration: 180,
            position: 0, playbackRate: 1, artworkURL: pngFile, artworkHeaders: [:], coverArtId: "album",
            isLiveStream: false, radioStationName: nil, isrc: nil)
        await service.update(with: snapshot)
        let first = try #require(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
        await service.update(with: snapshot)
        let second = try #require(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
        #expect(first === second)
        await service.publishTrackChange(snapshot)
        #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] != nil)
        await service.stop()
    }

    @Test("Cover preload excludes absent artwork and deduplicates cover IDs")
    func coverDownloadTargets() {
        let albums = [
            AlbumID3(id: "1", name: "No cover", songCount: 1, duration: 1),
            AlbumID3(id: "2", name: "Empty cover", songCount: 1, duration: 1, coverArt: " "),
            AlbumID3(id: "3", name: "Cover", songCount: 1, duration: 1, coverArt: "cover"),
            AlbumID3(id: "4", name: "Shared cover", songCount: 1, duration: 1, coverArt: "cover")
        ]
        #expect(AlbumCoverPreloadService.coverIDs(for: albums) == ["cover"])
        #expect(AlbumCoverPreloadService.coverIDs(for: []) == [])
        #expect(AlbumCoverPreloadService.coverIDs(for: albums,
            songCoverIDs: ["song-cover-1", "song-cover-2", "cover", "song-cover-1"]) == ["cover", "song-cover-1", "song-cover-2"])
    }

    @Test("Album downloads fetch the shared cover once and only distinct track covers additionally")
    func albumDownloadCoverTargets() {
        #expect(DownloadService.albumCoverArtIDs(
            albumCoverArtID: "album-cover",
            songCoverArtIDs: ["album-cover", "track-cover", "album-cover", "track-cover", nil, " "]
        ) == ["album-cover", "track-cover"])
        #expect(DownloadService.albumCoverArtIDs(
            albumCoverArtID: nil,
            songCoverArtIDs: ["first", "first", "second"]
        ) == ["first", "second"])
    }

    @Test("Album rows reserve subtitle space independently of artist visibility")
    func albumRowSpacing() {
        let song = DisplayableSong(id: "1", title: "Song")
        let row = SongRow(song: song, index: 1, showArtist: false).reservingArtistSpace()
        #expect(row.reservesArtistSpace)
        #expect(!row.showArtist)
        #expect(!SongRow(song: song, index: 1).reservesArtistSpace)
    }

    @Test("Album rows show performers different from the album artist")
    func albumArtistVisibility() {
        let solo = DisplayableSong(id: "1", title: "Song", artist: "Michael Jackson", displayComposer: "Another Writer")
        #expect(!solo.showsArtist(inAlbumBy: " michael jackson "))
        #expect(DisplayableSong(id: "2", title: "Song", artist: "Jackson 5").showsArtist(inAlbumBy: "Michael Jackson"))
        #expect(!DisplayableSong(id: "3", title: "Song").showsArtist(inAlbumBy: "Michael Jackson"))
        #expect(solo.showsArtist(inAlbumBy: nil))
    }

    @Test("Downloaded hero covers supply offline album thumbnails")
    func heroSuppliesOfflineThumbnail() async throws {
        let pngFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: pngFile) }
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        try data.write(to: pngFile)
        let download = OfflineDownloadDouble()
        download.coverURLs["album@hero"] = pngFile
        let cache = ArtworkImageCache(downloadService: download, libraryService: OfflineLibraryDouble())
        #expect(await cache.load(coverArtId: "album", tier: .thumb, allowNetwork: false) != nil)
        #expect(download.persistedCovers["album@thumb"] != nil)
    }

    @Test("Cover preparation builds a page palette from disk without a RAM image")
    func preloadPreparesDiskOnlyPalette() async throws {
        let id = "preload-test-\(UUID().uuidString)"
        let pngFile = FileManager.default.temporaryDirectory.appendingPathComponent(id + ".png")
        defer { try? FileManager.default.removeItem(at: pngFile) }
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        try data.write(to: pngFile)
        let download = OfflineDownloadDouble()
        download.coverURLs["\(id)@hero"] = pngFile
        let cache = ArtworkImageCache(downloadService: download, libraryService: OfflineLibraryDouble())
        #expect(cache.cachedImage(for: id, tier: .hero) == nil)
        #expect(ColorCache.palette(for: id) == nil)
        #expect(await AlbumCoverPreloadService.prepareTheme(
            for: id, artworkImageCache: cache, dominantColorExtractor: nil
        ))
        #expect(ColorCache.palette(for: id) != nil)
    }

    @Test("Prepared backgrounds survive a fresh extractor without loading artwork")
    func preparedBackgroundPersistsPerCover() async {
        let first = "prepared-first-\(UUID().uuidString)"
        let second = "prepared-second-\(UUID().uuidString)"
        let extractor = DominantColorExtractor()
        _ = extractor.storeColor(packed: 0x000000, for: first)
        extractor.storePreparedBackground(0x89ABCD, for: first)
        extractor.storePreparedBackground(0x123456, for: second)
        await extractor.persistPreparedBackgrounds()

        let restored = DominantColorExtractor()
        #expect(restored.cachedColors()[first] == 0x89ABCD)
        #expect(restored.cachedColors()[second] == 0x123456)
        #expect(restored.cachedColor(for: first) != nil)

        extractor.invalidate(for: first)
        extractor.invalidate(for: second)
        await extractor.persistPreparedBackgrounds()
    }

    @Test("Missing artwork cannot count as a prepared page theme")
    func preloadRejectsMissingPalette() async {
        let cache = ArtworkImageCache(downloadService: OfflineDownloadDouble(), libraryService: OfflineLibraryDouble())
        #expect(await AlbumCoverPreloadService.prepareTheme(
            for: UUID().uuidString, artworkImageCache: cache, dominantColorExtractor: nil
        ) == false)
    }

    @Test("Cached preparation analyzes existing covers and aliases albums without downloading missing art")
    func cachedPreparationOwnsEdgeAnalysis() async throws {
        let cover = "cached-preparation-\(UUID())"
        let album = "album-\(UUID())"
        let missing = "missing-\(UUID())"
        let pngFile = FileManager.default.temporaryDirectory.appendingPathComponent(cover + ".png")
        defer { try? FileManager.default.removeItem(at: pngFile) }
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        try data.write(to: pngFile)
        let download = OfflineDownloadDouble()
        download.coverURLs["\(cover)@hero"] = pngFile
        let library = OfflineLibraryDouble()
        let cache = ArtworkImageCache(downloadService: download, libraryService: library)
        #expect(await cache.load(coverArtId: cover, tier: .thumb, allowNetwork: false) != nil)
        #expect(cache.preparedPalette(for: cover) == nil)
        let preload = AlbumCoverPreloadService(libraryService: library, artworkImageCache: cache)
        await preload.prepareCachedThemes(albumCovers: [album: cover, "unavailable": missing])
        #expect(cache.preparedPalette(for: cover)?.edgeAnalysis?.version == ArtworkEdgeAnalysis.currentVersion)
        #expect(cache.preparedPalette(for: album)?.edgeAnalysis == cache.preparedPalette(for: cover)?.edgeAnalysis)
        #expect(cache.preparedPalette(for: missing) == nil)
        #expect(!preload.state.isAnalyzingColors)
        #expect(!preload.state.isDownloading)
    }

    @Test("A full-download request arriving during cached analysis still starts its own pass")
    func fullDownloadWaitsForCachedPreparation() async {
        let library = OfflineLibraryDouble()
        library.allAlbumsOperation = { [] }
        let download = OfflineDownloadDouble()
        var pending: CheckedContinuation<URL?, Never>?
        var blockedOnce = false
        download.coverURLOperation = { _ in
            guard !blockedOnce else { return nil }
            blockedOnce = true
            return await withCheckedContinuation { pending = $0 }
        }
        let cache = ArtworkImageCache(downloadService: download, libraryService: library)
        let preload = AlbumCoverPreloadService(libraryService: library, artworkImageCache: cache)
        let local = Task { await preload.prepareCachedThemes(albumCovers: ["album": "missing"]) }
        while pending == nil { await Task.yield() }
        let full = Task { await preload.downloadAllCovers() }
        await Task.yield()
        pending?.resume(returning: nil)
        await local.value
        await full.value
        #expect(library.allAlbumsCallCount == 1)
        #expect(preload.state.isComplete)
    }

    @Test("Leaving preparation keeps the service-owned download alive and joins it")
    func deferCoverPreparation() async {
        let library = OfflineLibraryDouble()
        let cache = ArtworkImageCache(downloadService: OfflineDownloadDouble(), libraryService: library)
        let preload = AlbumCoverPreloadService(libraryService: library, artworkImageCache: cache)
        var scheduled = 0
        preload.requestBackgroundContinuation = { scheduled += 1 }
        var pendingAlbums: CheckedContinuation<[AlbumID3], Never>?
        library.allAlbumsOperation = { await withCheckedContinuation { pendingAlbums = $0 } }
        let screen = Task { await preload.downloadAllCovers() }
        while pendingAlbums == nil { await Task.yield() }
        preload.deferRemainingDownloads()
        screen.cancel()
        await screen.value
        #expect(preload.isDeferred)
        #expect(preload.state.isResolvingInventory)
        #expect(!preload.state.isDownloading)
        #expect(library.allAlbumsCallCount == 1)
        #expect(scheduled >= 1)
        var backgroundJoined = false
        let background = Task {
            backgroundJoined = true
            await preload.downloadAllCovers(resumeDeferred: false)
        }
        while !backgroundJoined { await Task.yield() }
        pendingAlbums?.resume(returning: [])
        await background.value
        #expect(preload.state.isComplete)
        #expect(!preload.state.isDownloading)
        #expect(preload.state.errorMessage == nil)
        #expect(library.allAlbumsCallCount == 1)

        let preparation = LibraryPreparationService()
        preparation.deferPresentation()
        preparation.receiveExternalProgress(.init(phase: .covers, coversCompleted: 1, coversTotal: 3))
        #expect(preparation.phase == .covers)
        #expect(preparation.isPresentationDeferred)
        preparation.reset()
        #expect(preparation.isPresentationDeferred)
    }

    @Test("Background download policy uses a rolling window without per-file sleeps")
    func backgroundPreparationPolicy() {
        var budget = PerformanceBudget.placeholder
        #expect(PreparationDownloadPolicy.concurrency(budget: budget, isLimited: false, isPlaying: false) == 4)
        budget = .make(thermalPressure: .nominal, isLowPowerMode: false, isAppActive: false, reduceMotion: false)
        #expect(PreparationDownloadPolicy.concurrency(budget: budget, isLimited: false, isPlaying: false) == 4)
        #expect(PreparationDownloadPolicy.concurrency(budget: budget, isLimited: true, isPlaying: true) == 1)
        budget = .make(thermalPressure: .serious, isLowPowerMode: false, isAppActive: true, reduceMotion: false)
        #expect(PreparationDownloadPolicy.concurrency(budget: budget, isLimited: false, isPlaying: false) == 1)
    }

    @Test("Background artwork persistence rejects error pages and accepts image files")
    func backgroundArtworkValidation() throws {
        let probeFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: probeFile) }
        try Data("<html>Service unavailable</html>".utf8).write(to: probeFile)
        #expect(!LumaBackgroundDownloads.isValidArtwork(at: probeFile))
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        try png.write(to: probeFile)
        #expect(LumaBackgroundDownloads.isValidArtwork(at: probeFile))
    }

    @Test("Resuming preparation reuses originals saved by background transfers")
    func preparationReusesPersistedOriginals() async throws {
        let album = try await decodedEmptyAlbum()
        let coverID = try #require(album.coverArt)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVQI12NgAAAAAgAB4iG8MwAAAABJRU5ErkJggg=="))
        try png.write(to: directory.appendingPathComponent(OriginalArtwork.storageID(coverID)))
        let library = OfflineLibraryDouble()
        library.allAlbumsOperation = { [album] }
        // This cache cannot fetch artwork; success must come from the persisted original.
        let cache = ArtworkImageCache(downloadService: OfflineDownloadDouble(), libraryService: library)
        let preload = AlbumCoverPreloadService(libraryService: library, artworkImageCache: cache, coversDirectory: directory)
        await preload.downloadAllCovers()
        #expect(preload.state.isComplete)
        #expect(preload.state.alreadyPrepared == 1)
        #expect(preload.state.fraction == 1)
        #expect(preload.state.total == 0)
        #expect(preload.state.failed == 0)
    }

    @Test("Cover preload exposes library errors and permits retry")
    func coverPreloadFailure() async {
        let library = OfflineLibraryDouble()
        let cache = ArtworkImageCache(downloadService: OfflineDownloadDouble(), libraryService: library)
        let preload = AlbumCoverPreloadService(libraryService: library, artworkImageCache: cache)
        await preload.downloadAllCovers()
        #expect(preload.state.errorMessage != nil)
        #expect(!preload.state.isDownloading)
        #expect(!preload.state.isComplete)
        await preload.downloadAllCovers()
        #expect(preload.state.errorMessage != nil)
        #expect(!preload.state.isDownloading)
    }

    private func downloadedTrack(_ number: String) -> DisplayableSong {
        DisplayableSong(
            id: number, title: "Track " + number, artist: "Artist",
            albumId: "album-1", albumName: "Album", artistId: nil, genre: nil,
            duration: 180, trackNumber: nil, isDownloaded: true, coverArtId: nil,
            audioFormat: nil, replayGainTrackGain: nil, replayGainTrackPeak: nil,
            replayGainAlbumGain: nil, replayGainAlbumPeak: nil,
            replayGainBaseGain: nil, replayGainFallbackGain: nil
        )
    }

    private func makeModel(stored local: LocalAlbumData?, online: Bool, served remote: AlbumID3? = nil) -> AlbumDetailViewModel {
        let connectivity = ServerState()
        connectivity.isOnline = online
        connectivity.activeServer = ServerSnapshot(from: ServerConfig(displayName: "S", baseURL: "https://s.example.com",
                                                                      username: "u", isActive: true))
        let downloads = OfflineDownloadDouble()
        downloads.storedAlbum = local
        let catalog = OfflineLibraryDouble()
        catalog.cannedAlbum = remote
        return AlbumDetailViewModel(albumId: "album-1", libraryService: catalog, downloadService: downloads,
                                    toastService: ToastService(), serverState: connectivity)
    }

    /// Produces a real, empty `AlbumID3` (200 OK, no songs) by running SwiftSonic's own
    /// decoder over a canned transport response: the WARP/Cloudflare edge case.
    private func decodedEmptyAlbum() async throws -> AlbumID3 { try await decodedAlbum(songIDs: []) }

    private func decodedAlbum(songIDs: [String]) async throws -> AlbumID3 {
        let songs = songIDs.map {
            #"{"id":"\#($0)","title":"Track \#($0)","isDir":false,"albumId":"album-1","album":"Album","artist":"Artist","duration":180}"#
        }.joined(separator: ",")
        let payload = #"""
        {
          "subsonic-response": {
            "status": "ok",
            "version": "1.16.1",
            "album": {
              "id": "album-1", "name": "Album", "artist": "Artist", "artistId": "ar-1",
              "songCount": \#(songIDs.count), "duration": 0, "created": "2024-01-01T00:00:00.000Z",
              "coverArt": "al-1", "song": [\#(songs)]
            }
          }
        }
        """#
        let configuration = ServerConfiguration(serverURL: URL(string: "https://stub.example.com")!,
                                                username: "u", password: "p")
        let transport = StubHTTPTransport(outcome: .response(data: Data(payload.utf8), statusCode: 200))
        let client = SwiftSonicClient(configuration: configuration, transport: transport, retryPolicy: .none)
        let decoded = try await client.getAlbum(id: "album-1")
        return decoded
    }

    private var downloadedCopy: LocalAlbumData {
        let tracks = ["1", "2"].map { downloadedTrack($0) }
        return LocalAlbumData(albumId: "album-1", albumName: "Album", artistName: "Artist",
                              coverArtId: nil, songs: tracks)
    }

    @Test("a failed server call with stale connectivity falls back to the downloaded album")
    func serverFailureFallsBackToDownloadedCopy() async {
        let detail = makeModel(stored: downloadedCopy, online: true)
        await detail.load()
        #expect(detail.songs.count == 2)
        #expect(detail.error == nil)
        #expect(detail.isOffline == true)
        #expect(detail.albumName == "Album")
        #expect(detail.isPrimaryContentReady)
    }

    @Test func confirmedServerOutageUsesDownloadWithoutFirstWaitingForHTTP() async {
        let sessionState = ServerState()
        sessionState.activeServer = ServerSnapshot(from: ServerConfig(displayName: "S", baseURL: "https://s.example", username: "u"))
        sessionState.isOnline = true
        sessionState.isServerReachable = false
        let library = OfflineLibraryDouble()
        library.albumOperation = { Issue.record("Known outage should not start an album request"); throw URLError(.timedOut) }
        let downloads = OfflineDownloadDouble()
        downloads.storedAlbum = downloadedCopy
        let detail = AlbumDetailViewModel(albumId: "album-1", libraryService: library, downloadService: downloads,
                                          toastService: ToastService(), serverState: sessionState)
        await detail.loadIfNeeded()
        #expect(detail.songs.count == 2 && detail.isOffline && detail.isPrimaryContentReady)
    }

    @Test("without a downloaded copy, a transient failure reports the error instead of a false offline state")
    func transientFailureWithoutDownloadReportsError() async {
        let detail = makeModel(stored: nil, online: true)
        await detail.load()
        #expect(detail.error != nil)
        #expect(detail.isOffline == false)
        #expect(detail.songs.isEmpty)
        #expect(!detail.isPrimaryContentReady)
    }

    @Test("offline with a downloaded album: tracks come from local storage and no server call is made")
    func offlineDownloadedAlbumLoadsWithoutServer() async {
        let detail = makeModel(stored: downloadedCopy, online: false)
        await detail.load()
        #expect(detail.songs.count == 2)
        #expect(detail.error == nil)
        #expect(detail.isOffline == true)
        #expect(detail.isPrimaryContentReady)
    }

    @Test("offline without a download: the empty state shows and no error is reported")
    func offlineMissingDownloadShowsEmptyState() async {
        let detail = makeModel(stored: nil, online: false)
        await detail.load()
        #expect(detail.songs.isEmpty)
        #expect(detail.error == nil)
        #expect(detail.isOffline == true)
        #expect(!detail.isPrimaryContentReady)
    }

    @Test("a page with nothing to show says why, whichever side the connection failed on")
    func missingAlbumNamesTheFailure() async {
        let offline = makeModel(stored: nil, online: false)
        await offline.load()
        #expect(offline.loadFailure?.id == UserFacingError.noNetwork.id)
        let failed = makeModel(stored: nil, online: true)
        await failed.load()
        #expect(failed.loadFailure != nil && failed.loadFailure?.id == failed.error?.id)
        let saved = makeModel(stored: downloadedCopy, online: false)
        await saved.load()
        #expect(saved.loadFailure == nil)
    }

    @Test("losing the connection keeps the open album instead of dropping songs that are not saved")
    func openAlbumKeepsItsTracksWhenTheConnectionDrops() async throws {
        let connectivity = ServerState()
        connectivity.isOnline = true
        connectivity.activeServer = ServerSnapshot(from: ServerConfig(displayName: "S", baseURL: "https://s.example.com",
                                                                      username: "u", isActive: true))
        let downloads = OfflineDownloadDouble()
        downloads.storedAlbum = LocalAlbumData(albumId: "album-1", albumName: "Album", artistName: "Artist",
                                               coverArtId: nil, songs: [downloadedTrack("1")])
        let catalog = OfflineLibraryDouble()
        catalog.cannedAlbum = try await decodedAlbum(songIDs: ["1", "2", "3"])
        let detail = AlbumDetailViewModel(albumId: "album-1", libraryService: catalog, downloadService: downloads,
                                          toastService: ToastService(), serverState: connectivity)
        await detail.load()
        #expect(detail.songs.map(\.id) == ["1", "2", "3"])
        connectivity.isOnline = false
        await detail.load()
        #expect(detail.songs.map(\.id) == ["1", "2", "3"])
        #expect(detail.isOffline && detail.loadFailure == nil)
    }

    // MARK: - Empty but successful responses (WARP / Cloudflare edge), which throwing stubs never covered

    @Test("an empty successful album response falls back to the downloaded copy instead of showing nothing")
    func emptySuccessResponseUsesDownloadedCopy() async throws {
        let emptyAlbum = try await decodedEmptyAlbum()
        let detail = makeModel(stored: downloadedCopy, online: true, served: emptyAlbum)
        await detail.load()
        #expect(detail.songs.count == 2)
        #expect(detail.error == nil)
        #expect(detail.isOffline == true)
        #expect(detail.isPrimaryContentReady)
    }

    @Test("an empty successful album response without a download stays empty and reports no error")
    func emptySuccessResponseWithoutDownloadStaysEmpty() async throws {
        let emptyAlbum = try await decodedEmptyAlbum()
        let detail = makeModel(stored: nil, online: true, served: emptyAlbum)
        await detail.load()
        #expect(detail.songs.isEmpty)
        #expect(detail.error == nil)
        #expect(detail.isPrimaryContentReady)
    }
}

nonisolated private final class LockScreenArtworkResponse: URLProtocol, @unchecked Sendable {
    struct State { var payload = Data(); var requests = 0; var hold = true }
    static let state = Mutex(State())
    private var responseTask: Task<Void, Never>?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "lockscreen.test" }
    override class func canonicalRequest(for original: URLRequest) -> URLRequest { original }
    override func startLoading() { responseTask = beginHeldResponse() }

    private func beginHeldResponse() -> Task<Void, Never> {
        Self.state.withLock { $0.requests += 1 }
        return Task { [weak self] in
            while Self.state.withLock({ $0.hold }) {
                do { try await Task.sleep(for: .milliseconds(5)) } catch { return }
            }
            guard let self, !Task.isCancelled, let url = request.url else { return }
            let body = Self.state.withLock { $0.payload }
            let reply = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "image/png"])!
            let sink = client
            sink?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
            sink?.urlProtocol(self, didLoad: body)
            sink?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { responseTask?.cancel() }
}

@Suite("Lock screen high-resolution artwork", .serialized) @MainActor
struct LockScreenArtworkTests {
    private func imageData(side: Int) throws -> Data {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: side * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let image = try #require(context.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    private func snapshot(id: String, cover: String) -> NowPlayingSnapshot {
        NowPlayingSnapshot(title: id, artist: "Artist", album: "Album", duration: 180,
            position: 0, playbackRate: 1, artworkURL: URL(string: "https://lockscreen.test/fallback"),
            artworkHeaders: [:], coverArtId: cover, isLiveStream: false,
            radioStationName: nil, isrc: nil, trackId: id)
    }

    private func waitForPreview() async throws {
        for _ in 0..<200 {
            let art = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
            if art?.bounds.width == 240, LockScreenArtworkResponse.state.withLock({ $0.requests }) > 0 { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Thumbnail was not published before the held high-resolution request")
    }

    @Test func thumbnailUpgradesWithoutResettingClockAndPauseKeepsTheHero() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try imageData(side: 240).write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let hero = try imageData(side: 1200)
        LockScreenArtworkResponse.state.withLock { $0 = .init(payload: hero) }
        defer { LockScreenArtworkResponse.state.withLock { $0.hold = false } }
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [LockScreenArtworkResponse.self]
        let session = URLSession(configuration: sessionConfiguration)
        defer { session.invalidateAndCancel() }
        let download = OfflineDownloadDouble()
        let library = OfflineLibraryDouble()
        library.coverURL = URL(string: "https://lockscreen.test/hero")
        let cover = UUID().uuidString
        download.coverURLs[cover + "@thumb"] = root
        let cache = ArtworkImageCache(downloadService: download, libraryService: library, session: session)
        let service = NowPlayingService(playerService: MockPlayerService(), artworkImageCache: cache)
        let playing = snapshot(id: "track", cover: cover)
        let load = Task { await service.update(with: playing) }
        try await waitForPreview()
        await service.pushPosition(elapsed: 37, rate: 0, duration: 180)
        LockScreenArtworkResponse.state.withLock { $0.hold = false }
        await load.value
        let info = try #require(MPNowPlayingInfoCenter.default().nowPlayingInfo)
        let artwork = try #require(info[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
        #expect(artwork.bounds.size == CGSize(width: 1200, height: 1200))
        #expect((info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? NSNumber)?.doubleValue == 37)
        #expect((info[MPNowPlayingInfoPropertyPlaybackRate] as? NSNumber)?.floatValue == 0)
        #expect(library.requestedCoverSizes.count == 1 && library.requestedCoverSizes[0] == nil)
        #expect(LockScreenArtworkResponse.state.withLock { $0.requests } == 1)
        #expect(artwork.image(at: CGSize(width: 1200, height: 1200))?.size == CGSize(width: 1200, height: 1200))
        await service.setPlaybackRate(1)
        await service.setPlaybackRate(0)
        let retained = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
        #expect(retained === artwork)
        await service.stop()
    }

    @Test func lateHeroCannotReplaceTheNextTrack() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try imageData(side: 240).write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let hero = try imageData(side: 1200)
        LockScreenArtworkResponse.state.withLock { $0 = .init(payload: hero) }
        defer { LockScreenArtworkResponse.state.withLock { $0.hold = false } }
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [LockScreenArtworkResponse.self]
        let session = URLSession(configuration: sessionConfiguration)
        defer { session.invalidateAndCancel() }
        let library = OfflineLibraryDouble()
        library.coverURL = URL(string: "https://lockscreen.test/late")
        let download = OfflineDownloadDouble()
        let cover = UUID().uuidString
        download.coverURLs[cover + "@thumb"] = root
        let cache = ArtworkImageCache(downloadService: download, libraryService: library, session: session)
        let service = NowPlayingService(playerService: MockPlayerService(), artworkImageCache: cache)
        let load = Task { await service.update(with: snapshot(id: "old", cover: cover)) }
        try await waitForPreview()
        await service.publishTrackChange(snapshot(id: "new", cover: UUID().uuidString))
        LockScreenArtworkResponse.state.withLock { $0.hold = false }
        await load.value
        let info = try #require(MPNowPlayingInfoCenter.default().nowPlayingInfo)
        #expect(info[MPMediaItemPropertyTitle] as? String == "new")
        #expect(info[MPMediaItemPropertyArtwork] == nil)
        await service.stop()
    }

    @Test func cellularKeepsThePreviewWithoutBypassingPolicyOrResettingRetryCount() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try imageData(side: 240).write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }
        LockScreenArtworkResponse.state.withLock { $0 = .init(hold: false) }
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [LockScreenArtworkResponse.self]
        let session = URLSession(configuration: sessionConfiguration)
        defer { session.invalidateAndCancel() }
        let state = ServerState()
        state.isCellularConnection = true
        let library = OfflineLibraryDouble()
        library.coverURL = URL(string: "https://lockscreen.test/hero")
        let download = OfflineDownloadDouble()
        let cover = UUID().uuidString
        download.coverURLs[cover + "@thumb"] = root
        let cache = ArtworkImageCache(downloadService: download, libraryService: library,
                                      session: session, serverState: state)
        let service = NowPlayingService(playerService: MockPlayerService(), artworkImageCache: cache)
        let playing = snapshot(id: "cellular", cover: cover)
        await service.update(with: playing)
        await service.displayArtwork(playing)
        await service.displayArtwork(playing)
        #expect(await service.artworkRetryAttempt == 3)
        #expect(await service.pendingArtwork != nil)
        #expect(library.requestedCoverSizes.isEmpty)
        #expect(LockScreenArtworkResponse.state.withLock { $0.requests } == 0)
        let artwork = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
        #expect(artwork?.bounds.width == 240)
        await service.stop()
    }

}
