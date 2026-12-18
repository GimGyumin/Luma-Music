// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
import SwiftSonic
@testable import Luma

// MARK: - Minimal mock for LyricsService construction

/// A server service that knows no accounts. `makeSwiftSonicClient()` hands out
/// `lyricsClient` when a test sets one and throws otherwise, so a service built on
/// it can only answer from its cache unless a client is injected.
@MainActor
final class MockLyricsServerService: ServerServiceProtocol {
    let state = ServerState()
    var lyricsClient: SwiftSonicClient?
    func addServer(displayName _: String, baseURL _: String, username _: String, password _: String, customHeaders _: [String: String]) async throws {}
    func addServerWithJellyfinToken(displayName _: String, baseURL _: String, username _: String, jellyfinAccessToken _: String, customHeaders _: [String: String]) async throws {}
    func removeServer(id _: UUID) async throws {}
    func setActiveServer(id _: UUID) async throws {}
    func updateCustomHeaders(_ _: [String: String], forServer _: UUID) async throws {}
    func updateServer(id _: UUID, displayName _: String, baseURL _: String, username _: String, password _: String, customHeaders _: [String: String]) async throws {}
    func restorePassword(_ _: String, for _: ServerSnapshot) async throws { throw LumaError.notImplemented }
    func testConnection() async throws {}
    func testConnection(url _: String, username _: String, password _: String, customHeaders _: [String: String]) async throws {}
    func makeSwiftSonicClient() async throws -> SwiftSonicClient {
        if let lyricsClient { return lyricsClient }
        throw LumaError.notImplemented
    }
    func activeCredentials() async throws -> ServerCredentials { throw LumaError.notImplemented }
    func loadPersistedState() async {}
    func preWarmClient() async {}
}

// MARK: - Helpers

/// A throwaway SwiftData store that only holds the lyrics cache.
@MainActor
private func inMemoryLyricsStore() throws -> ModelContainer {
    let memoryOnly = ModelConfiguration(isStoredInMemoryOnly: true)
    return try ModelContainer(for: Schema([CachedLyrics.self]), configurations: memoryOnly)
}

/// A lyrics service with no reachable server, plus the store backing its cache.
@MainActor
private func offlineServiceAndStore() throws -> (LyricsService, ModelContainer) {
    let store = try inMemoryLyricsStore()
    let offline = LyricsService(serverService: MockLyricsServerService(), modelContainer: store)
    return (offline, store)
}

/// Writes `list`, as a bare legacy `LyricsList` payload, straight into the cache.
@MainActor
private func seedCache(_ list: LyricsList, songId: String, serverId: UUID, in store: ModelContainer) throws {
    let payload = try JSONEncoder().encode(list)
    let writer = ModelContext(store)
    writer.insert(CachedLyrics(songId: songId, serverId: serverId, jsonPayload: payload))
    try? writer.save()
}

/// Synced English plus unsynced French.
private func bilingualLyrics() -> LyricsList {
    let english = StructuredLyrics(lang: "en", synced: true, line: [Line(value: "Hello", start: 0)])
    let french = StructuredLyrics(lang: "fr", synced: false, line: [Line(value: "Bonjour")])
    return LyricsList(structuredLyrics: [english, french])
}

/// A synced English "Hello" whose single cue makes it word-level karaoke.
private func karaokeHello(byteEnd: Int = 4) -> StructuredLyrics {
    let word = LyricCue(start: 0, value: "Hello", byteStart: 0, byteEnd: byteEnd)
    return StructuredLyrics(
        lang: "en",
        synced: true,
        line: [Line(value: "Hello", start: 0)],
        cueLine: [CueLine(index: 0, value: "Hello", cue: [word])]
    )
}

/// A synced French "Bonjour" without cues.
private func syncedBonjour() -> StructuredLyrics {
    StructuredLyrics(lang: "fr", synced: true, line: [Line(value: "Bonjour", start: 0)])
}

// MARK: - selectBestLanguage

@Suite("LyricsService — selectBestLanguage")
@MainActor
struct LyricsSelectBestLanguageTests {

    @Test func nothingToPickFromGivesNil() throws {
        let (service, _) = try offlineServiceAndStore()
        let picked = service.selectBestLanguage(from: LyricsList(structuredLyrics: []))
        #expect(picked == nil)
    }

    @Test func preferredLanguageTakesItsSyncedVersion() throws {
        let frenchOnly = LyricsList(structuredLyrics: [
            StructuredLyrics(lang: "fr", synced: false, line: []),
            StructuredLyrics(lang: "fr", synced: true, line: [])
        ])
        let (service, _) = try offlineServiceAndStore()
        let picked = service.selectBestLanguage(from: frenchOnly, preferred: "fr")
        #expect(picked?.synced == true)
    }

    @Test func preferredLanguageSettlesForUnsyncedWhenThatIsAll() throws {
        let unsyncedFrench = LyricsList(structuredLyrics: [StructuredLyrics(lang: "fr", synced: false, line: [])])
        let (service, _) = try offlineServiceAndStore()
        let picked = service.selectBestLanguage(from: unsyncedFrench, preferred: "fr")
        #expect(picked?.lang == "fr")
        #expect(picked?.synced == false)
    }

    @Test func frenchLocaleBeatsSyncedEnglishWithUnsyncedFrench() throws {
        let (service, _) = try offlineServiceAndStore()
        let picked = service.selectBestLanguage(from: bilingualLyrics(), locale: Locale(identifier: "fr_FR"))
        #expect(picked?.lang == "fr")
    }

    @Test func englishLocaleGetsTheSyncedEnglish() throws {
        let (service, _) = try offlineServiceAndStore()
        let picked = service.selectBestLanguage(from: bilingualLyrics(), locale: Locale(identifier: "en_US"))
        #expect(picked?.lang == "en")
        #expect(picked?.synced == true)
    }

    @Test func unmatchedLocaleFallsBackToTheSyncedSet() throws {
        let asian = LyricsList(structuredLyrics: [
            StructuredLyrics(lang: "ja", synced: false, line: []),
            StructuredLyrics(lang: "ko", synced: true, line: [])
        ])
        let (service, _) = try offlineServiceAndStore()
        let picked = service.selectBestLanguage(from: asian, locale: Locale(identifier: "fr_FR"))
        #expect(picked?.lang == "ko")
        #expect(picked?.synced == true)
    }

    @Test func xxxCountsAsUnd() throws {
        let unspecified = LyricsList(structuredLyrics: [StructuredLyrics(lang: "xxx", synced: true, line: [])])
        let (service, _) = try offlineServiceAndStore()
        let picked = service.selectBestLanguage(from: unspecified, preferred: "und")
        #expect(picked?.synced == true)
    }

    @Test func karaokeOutranksTheLocaleLanguage() throws {
        let mixed = LyricsList(structuredLyrics: [karaokeHello(), syncedBonjour()])
        let (service, _) = try offlineServiceAndStore()
        let picked = service.selectBestLanguage(from: mixed, locale: Locale(identifier: "fr_FR"))
        #expect(picked?.lang == "en")
        #expect(picked?.hasKaraokeCues == true)
    }

    @Test func karaokeOutranksThePreferredLanguage() throws {
        let mixed = LyricsList(structuredLyrics: [karaokeHello(), syncedBonjour()])
        let (service, _) = try offlineServiceAndStore()
        let picked = service.selectBestLanguage(from: mixed, locale: Locale(identifier: "en_US"), preferred: "fr")
        #expect(picked?.lang == "en")
        #expect(picked?.hasKaraokeCues == true)
    }

    @Test func preferredLanguageWinsAmongPlainSyncedSets() throws {
        let englishLine = StructuredLyrics(lang: "en", synced: true, line: [Line(value: "Hello", start: 0)])
        let plain = LyricsList(structuredLyrics: [englishLine, syncedBonjour()])
        let (service, _) = try offlineServiceAndStore()
        let picked = service.selectBestLanguage(from: plain, locale: Locale(identifier: "en_US"), preferred: "fr")
        #expect(picked?.lang == "fr")
    }
}

// MARK: - Cache hit

@Suite("LyricsService — cache")
@MainActor
struct LyricsCacheTests {

    @Test func karaokeCacheIsServedOffline() async throws {
        let (service, store) = try offlineServiceAndStore()
        let accountID = UUID()
        let trackID = "song-xyz"
        let karaoke = LyricsList(structuredLyrics: [karaokeHello()])
        try seedCache(karaoke, songId: trackID, serverId: accountID, in: store)

        // Karaoke cache hits without touching the network (mock throws on client creation).
        let served = try await service.fetchLyrics(forSongId: trackID, serverId: accountID)
        #expect(served == karaoke)
    }

    @Test func lrcCacheIsKeptWhenNoUpgradeCanBeProbed() async throws {
        let (service, store) = try offlineServiceAndStore()
        let accountID = UUID()
        let trackID = "song-lrc"
        let lineSynced = bilingualLyrics()
        try seedCache(lineSynced, songId: trackID, serverId: accountID, in: store)

        // Mock cannot create a client → karaoke upgrade probe fails → keep synced LRC.
        let served = try await service.fetchLyrics(forSongId: trackID, serverId: accountID)
        #expect(served == lineSynced)
    }
}

// MARK: - Library lyrics generation

private struct StubExternalLyricsProvider: ExternalLyricsProviding {
    func fetchLyrics(match _: LyricsMatchInfo) async throws -> LyricsList { throw LyricsError.notFound }
}

@MainActor
private final class LyricsGenLibraryStub: LibraryServiceProtocol {
    var songPages: [Int: [Song]] = [:]

    func librarySongs(offset: Int, count: Int) async throws -> [Song] {
        songPages[offset] ?? []
    }

    func song(id: String) async throws -> Song { throw URLError(.unknown) }
    func artists() async throws -> [ArtistIndex] { throw URLError(.unknown) }
    func artist(id: String) async throws -> ArtistID3 { throw URLError(.unknown) }
    func album(id: String) async throws -> AlbumID3 { throw URLError(.unknown) }
    func fetchAllTracks(forArtistID artistID: String) async throws -> [DisplayableSong] { throw URLError(.unknown) }
    func playlists() async throws -> [Playlist] { throw URLError(.unknown) }
    func playlist(id: String) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    func search(_ query: String) async throws -> SearchResult3 { throw URLError(.unknown) }
    func coverArtURL(id: String, size: Int?) async -> URL? { nil }
    func streamURL(songId: String) async -> URL? { nil }
    func star(songIds: [String], albumIds: [String], artistIds: [String]) async throws { throw URLError(.unknown) }
    func unstar(songIds: [String], albumIds: [String], artistIds: [String]) async throws { throw URLError(.unknown) }
    func getStarred2() async throws -> Starred2 { throw URLError(.unknown) }
    func recentlyAddedAlbums(size: Int) async throws -> [AlbumID3] { throw URLError(.unknown) }
    func allAlbums() async throws -> [AlbumID3] { throw URLError(.unknown) }
    func scrobble(songId: String, submission: Bool) async {}
    func recentlyPlayedAlbums(size: Int) async throws -> [AlbumID3] { throw URLError(.unknown) }
    func mostPlayedAlbums(size: Int) async throws -> [AlbumID3] { throw URLError(.unknown) }
    func randomSongs(size: Int) async throws -> [Song] { throw URLError(.unknown) }
    func smartShuffleQueue(targetSize: Int) async throws -> [DisplayableSong] { throw URLError(.unknown) }
    func similarBackfillQueue(targetSize: Int, excludedIds: Set<String>) async throws -> [DisplayableSong] { throw URLError(.unknown) }
    func savePlayQueue(songIds: [String], currentIndex: Int, positionSeconds: Double) async throws { throw URLError(.unknown) }
    func getPlayQueue() async throws -> SavedPlayQueue? { throw URLError(.unknown) }
    func getArtistInfo(forArtistID artistID: String, count: Int) async throws -> ArtistInfo { throw URLError(.unknown) }
    func getArtistMBID(forArtistID artistID: String) async throws -> String? { nil }
    func findArtist(byName name: String) async -> ArtistID3? { nil }
    func topSongs(artist: String, count: Int) async throws -> [DisplayableSong] { [] }
}

@Suite("LyricsService — lyric kind classification")
struct LyricsKindTests {
    @Test func libraryPassRechecksLRCAndTextButKeepsKaraoke() {
        let lrc = LyricsList(structuredLyrics: [StructuredLyrics(lang: "en", synced: true,
            line: [Line(value: "Hello", start: 0)])])
        let text = LyricsList(structuredLyrics: [StructuredLyrics(lang: "en", synced: false,
            line: [Line(value: "Hello")])])
        let karaoke = LyricsList(structuredLyrics: [StructuredLyrics(lang: "en", synced: true,
            line: [Line(value: "Hello", start: 0)], cueLine: [CueLine(index: 0, value: "Hello",
            cue: [LyricCue(start: 0, value: "Hello", byteStart: 0, byteEnd: 5)])])])
        for preference in [LyricsSourcePreference.embedded, .embeddedWithFallback] {
            #expect(!LyricsService.shouldSkipLibraryCache(lrc, preference: preference))
            #expect(!LyricsService.shouldSkipLibraryCache(text, preference: preference))
            #expect(LyricsService.shouldSkipLibraryCache(karaoke, preference: preference))
        }
        #expect(LyricsService.shouldSkipLibraryCache(lrc, preference: .external))
    }
    @Test func karaokeCuesClassifyAsKaraoke() {
        let karaoke = LyricsList(structuredLyrics: [karaokeHello()])
        #expect(LyricsService.kind(of: karaoke) == .karaoke)
    }

    @Test func lineSyncedClassifiesAsSynced() {
        let lineTimed = StructuredLyrics(lang: "en", synced: true, line: [Line(value: "Hello", start: 0)])
        #expect(LyricsService.kind(of: LyricsList(structuredLyrics: [lineTimed])) == .synced)
    }

    @Test func unsyncedOrEmptyClassifiesAsUnsynced() {
        let untimed = StructuredLyrics(lang: "en", synced: false, line: [Line(value: "Hello")])
        #expect(LyricsService.kind(of: LyricsList(structuredLyrics: [untimed])) == .unsynced)
        #expect(LyricsService.kind(of: LyricsList(structuredLyrics: [])) == .unsynced)
    }
}

@Suite("LyricsService — library lyrics generation")
@MainActor
struct LyricsLibraryGenerationTests {
    @Test func streamsSkippedAndMissingOutcomes() async throws {
        let store = try inMemoryLyricsStore()
        let accountID = UUID()

        let cachedKaraoke = LyricsList(structuredLyrics: [karaokeHello(byteEnd: 5)])
        try seedCache(cachedKaraoke, songId: "cached", serverId: accountID, in: store)

        let service = LyricsService(
            serverService: MockLyricsServerService(),
            modelContainer: store,
            externalProvider: StubExternalLyricsProvider()
        )
        let library = LyricsGenLibraryStub()
        library.songPages[0] = [
            Song(id: "cached", title: "Cached Song", artist: "Artist"),
            Song(id: "missing", title: "Missing Song", artist: "Artist")
        ]

        var events: [LyricsService.LibraryLyricsEvent] = []
        let stream = await service.generateLibraryLyrics(library: library, serverId: accountID)
        for try await event in stream {
            events.append(event)
        }

        #expect(events.count == 2)
        #expect(events[0].outcome == .skipped)
        #expect(events[1].outcome == .missing)
        #expect(events.last?.progress.processed == 2)
        #expect(events.last?.progress.total == 2)
        #expect(events.last?.progress.found == 0)
        #expect(events.last?.progress.skipped == 1)
        #expect(events.last?.progress.missing == 1)
    }
}

private actor SlowEnhancedLyricsTransport: HTTPTransport {
    private(set) var requestedEnhanced = false
    private(set) var requestedSongIDs: [String] = []
    func data(for outgoing: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(outgoing.url)
        let body: String
        if url.path.contains("/ping.") {
            body = #"{"subsonic-response":{"status":"ok","version":"1.16.1","openSubsonic":true}}"#
        } else if url.path.contains("getOpenSubsonicExtensions") {
            body = #"{"subsonic-response":{"status":"ok","version":"1.16.1","openSubsonicExtensions":[{"name":"songLyrics","versions":[1,2]}]}}"#
        } else {
            requestedEnhanced = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .contains { $0.name == "enhanced" && $0.value == "true" } == true
            let songID = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value ?? ""
            requestedSongIDs.append(songID)
            if songID == "failed" { throw URLError(.timedOut) }
            if songID == "missing" {
                let empty = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1","lyricsList":{"structuredLyrics":[]}}}"#.utf8)
                return (empty, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
            }
            try await Task.sleep(for: .seconds(2))
            body = #"{"subsonic-response":{"status":"ok","version":"1.16.1","lyricsList":{"structuredLyrics":[{"lang":"en","synced":true,"line":[{"value":"Hello world","start":0}],"cueLine":[{"index":0,"value":"Hello world","cue":[{"start":0,"end":500,"value":"Hello ","byteStart":0,"byteEnd":6},{"start":500,"end":1000,"value":"world","byteStart":6,"byteEnd":11}]}]}]}}}"#
        }
        return (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
}

nonisolated private final class RawEnhancedLyricsProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for original: URLRequest) -> URLRequest { original }
    override func startLoading() {
        let sink = client
        guard let target = request.url,
              target.path == "/music/rest/getLyricsBySongId.view",
              URLComponents(url: target, resolvingAgainstBaseURL: false)?.queryItems?
                .contains(where: { $0.name == "enhanced" && $0.value == "true" }) == true else {
            sink?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let body = #"<tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="0s" end="1s"><span begin="0s" end="0.5s">Hello </span><span begin="0.5s" end="1s">world</span></p></div></body></tt>"#
        let head = HTTPURLResponse(url: target, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/ttml+xml"])!
        sink?.urlProtocol(self, didReceive: head, cacheStoragePolicy: .notAllowed)
        sink?.urlProtocol(self, didLoad: Data(body.utf8))
        sink?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private struct FastLineLyricsProvider: ExternalLyricsProviding {
    func fetchLyrics(match: LyricsMatchInfo) async throws -> LyricsList {
        LyricsList(structuredLyrics: [StructuredLyrics(lang: "en", synced: true,
            line: [Line(value: "Hello world", start: 0)])])
    }
}

@MainActor
@Suite("Library enhanced lyrics upgrades")
struct LibraryEnhancedLyricsUpgradeTests {
    @Test func cachedLRCIsUpgradedEvenWhenTTMLArrivesAfterHeadStart() async throws {
        let container = try inMemoryLyricsStore()
        let server = MockLyricsServerService()
        let snapshot = ServerSnapshot(from: ServerConfig(displayName: "Lyrics", baseURL: "https://lyrics.test/music", username: "test"))
        server.state.activeServer = snapshot
        let transport = SlowEnhancedLyricsTransport()
        server.lyricsClient = SwiftSonicClient(configuration: ServerConfiguration(
            serverURL: URL(string: snapshot.baseURL)!, username: "test", password: "test"
        ), transport: transport, retryPolicy: .none)
        let sessionSetup = URLSessionConfiguration.ephemeral
        sessionSetup.protocolClasses = [RawEnhancedLyricsProtocol.self]
        let session = URLSession(configuration: sessionSetup)
        defer { session.invalidateAndCancel() }
        let service = LyricsService(serverService: server, modelContainer: container,
            externalProvider: FastLineLyricsProvider(), rawLyricsSession: session)
        let list = LyricsList(structuredLyrics: [StructuredLyrics(lang: "en", synced: true,
            line: [Line(value: "Hello world", start: 0)])])
        let writer = ModelContext(container)
        writer.insert(CachedLyrics(songId: "upgrade", serverId: snapshot.id,
            jsonPayload: try JSONEncoder().encode(list)))
        try writer.save()
        let library = LyricsGenLibraryStub()
        library.songPages[0] = [Song(id: "upgrade", title: "Hello world", artist: "Artist")]
        var outcomes: [LyricsService.LibraryLyricsEvent.Outcome] = []
        for try await event in await service.generateLibraryLyrics(library: library, serverId: snapshot.id) {
            outcomes.append(event.outcome)
        }
        #expect(outcomes == [.found(.karaoke)])
        let enhanced = await transport.requestedEnhanced
        #expect(enhanced)
        let raw = try #require(await service.fetchRawTTML(songId: "upgrade", serverId: snapshot.id))
        #expect(try AppleLyricTTMLParser.parse(data: raw).timing == .word)
        let cached = try await service.fetchLyrics(forSongId: "upgrade", serverId: snapshot.id)
        #expect(LyricsService.kind(of: cached) == .karaoke)
    }
}


@MainActor
private final class CountingExternalLyricsProvider: ExternalLyricsProviding {
    private(set) var calls = 0
    func fetchLyrics(match: LyricsMatchInfo) async throws -> LyricsList {
        calls += 1
        throw LyricsError.notFound
    }
}

@MainActor
@Suite("Server lyrics file generation")
struct ServerLyricsFileGenerationTests {
    @Test func requestsEveryTrackDespiteCacheAndNeverUsesExternalFallback() async throws {
        let container = try inMemoryLyricsStore()
        let server = MockLyricsServerService()
        let snapshot = ServerSnapshot(from: ServerConfig(displayName: "Lyrics", baseURL: "https://lyrics.test/music", username: "test"))
        server.state.activeServer = snapshot
        let transport = SlowEnhancedLyricsTransport()
        server.lyricsClient = SwiftSonicClient(configuration: ServerConfiguration(
            serverURL: URL(string: snapshot.baseURL)!, username: "test", password: "test"
        ), transport: transport, retryPolicy: .none)
        let provider = CountingExternalLyricsProvider()
        let service = LyricsService(serverService: server, modelContainer: container, externalProvider: provider)
        let cached = LyricsList(structuredLyrics: [StructuredLyrics(lang: "en", synced: true,
            line: [Line(value: "Cached", start: 0)], cueLine: [CueLine(index: 0, value: "Cached", cue: [LyricCue(start: 0, value: "Cached", byteStart: 0, byteEnd: 6)])])])
        let writer = ModelContext(container)
        writer.insert(CachedLyrics(songId: "cached", serverId: snapshot.id, jsonPayload: try JSONEncoder().encode(cached)))
        try writer.save()
        let library = LyricsGenLibraryStub()
        library.songPages[0] = ["cached", "missing", "failed"].map { Song(id: $0, title: $0, artist: "Artist") }
        var events: [LyricsService.LibraryLyricsEvent] = []
        for try await event in await service.generateLibraryLyrics(library: library, serverId: snapshot.id, mode: .serverFiles) {
            events.append(event)
        }
        #expect(await transport.requestedSongIDs == ["cached", "missing", "failed"])
        #expect(await transport.requestedEnhanced)
        #expect(provider.calls == 0)
        #expect(events[0].outcome == .found(.karaoke))
        #expect(events[1].outcome == .missing)
        guard case .failed = events[2].outcome else { Issue.record("Timeout must be shown as a request failure"); return }
        #expect(events.last?.progress.skipped == 0)
        #expect(events.last?.progress.found == 1)
        #expect(events.last?.progress.missing == 1)
        #expect(events.last?.progress.failed == 1)

        // A queued run for an account that is no longer active must send nothing.
        server.state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Other", baseURL: "https://other.test", username: "test"))
        do {
            for try await _ in await service.generateLibraryLyrics(library: library, serverId: snapshot.id, mode: .serverFiles) {}
            Issue.record("An inactive server's run must cancel")
        } catch is CancellationError {
            #expect(await transport.requestedSongIDs.count == 3)
        }
    }
}
