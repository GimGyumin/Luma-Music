// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Luma

// MARK: - Integration mock infrastructure

/// FIFO reply queue; an exhausted queue fails the request with a timeout.
@MainActor
private final class QueuedLBTransport: ListenBrainzTransport {
    private var upcoming: [(Data, HTTPURLResponse)] = []

    func queue(status: Int, body: Data = Data()) {
        let apiURL = URL(string: "https://api.listenbrainz.org")!
        let head = HTTPURLResponse(url: apiURL, statusCode: status, httpVersion: nil, headerFields: nil)!
        upcoming.append((body, head))
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if upcoming.isEmpty {
            throw URLError(.timedOut)
        }
        return upcoming.removeFirst()
    }
}

/// In-memory keychain storing JSON-encoded values by key.
@MainActor
private final class MemoryOnlyKeychain: KeychainServiceProtocol {
    private var vault: [String: Data] = [:]

    func store<T: Codable & Sendable>(_ value: T, forKey key: String) async throws {
        vault[key] = try JSONEncoder().encode(value)
    }

    func retrieve<T: Codable & Sendable>(_ type: T.Type, forKey key: String) async throws -> T? {
        guard let blob = vault[key] else { return nil }
        return try JSONDecoder().decode(T.self, from: blob)
    }

    func delete(forKey key: String) async throws {
        vault.removeValue(forKey: key)
    }
}

/// Stands in for the Subsonic provider: fixed answers, never throws.
private struct FixedAnswerProvider: RecommendationProvider {
    var albums: [AlbumRecommendation] = []
    var artists: [SimilarArtistRecommendation] = []

    func freshReleases(limit: Int, daysWindow: Int) async throws -> [AlbumRecommendation] { albums }
    func similarArtists(toArtistID: String, limit: Int) async throws -> [SimilarArtistRecommendation] { artists }
}

private let singleLBReleaseBody = Data("""
{"payload": {"releases": [
  {"release_group_mbid": "lb-rg-mbid", "release_date": "2026-05-01",
   "release_name": "LB Album", "artist_credit_name": "LB Artist"}
]}}
""".utf8)

private let subsonicOnlyArtist = SimilarArtistRecommendation(
    id: "sub-a1",
    name: "Subsonic Artist",
    coverArt: nil,
    inLibrary: true,
    mbid: nil
)

/// Library that has nothing to offer: lookups fail or come back empty, writes are ignored.
@MainActor
private final class EmptyLibrary: LibraryServiceProtocol {
    private func unavailable<Value>() throws -> Value { throw URLError(.unknown) }

    func song(id: String) async throws -> Song { try unavailable() }
    func artists() async throws -> [ArtistIndex] { try unavailable() }
    func artist(id: String) async throws -> ArtistID3 { try unavailable() }
    func album(id: String) async throws -> AlbumID3 { try unavailable() }
    func fetchAllTracks(forArtistID artistID: String) async throws -> [DisplayableSong] { try unavailable() }
    func playlists() async throws -> [Playlist] { try unavailable() }
    func playlist(id: String) async throws -> PlaylistWithSongs { try unavailable() }
    func search(_ query: String) async throws -> SearchResult3 { try unavailable() }
    func coverArtURL(id: String, size: Int?) async -> URL? { nil }
    func streamURL(songId: String) async -> URL? { nil }
    func star(songIds: [String], albumIds: [String], artistIds: [String]) async throws {}
    func unstar(songIds: [String], albumIds: [String], artistIds: [String]) async throws {}
    func getStarred2() async throws -> Starred2 { try unavailable() }
    func recentlyAddedAlbums(size: Int) async throws -> [AlbumID3] { try unavailable() }
    func allAlbums() async throws -> [AlbumID3] { try unavailable() }
    func scrobble(songId: String, submission: Bool) async {}
    func recentlyPlayedAlbums(size: Int) async throws -> [AlbumID3] { try unavailable() }
    func mostPlayedAlbums(size: Int) async throws -> [AlbumID3] { try unavailable() }
    func randomSongs(size: Int) async throws -> [Song] { try unavailable() }
    func smartShuffleQueue(targetSize: Int) async throws -> [DisplayableSong] { try unavailable() }
    func similarBackfillQueue(targetSize: Int, excludedIds: Set<String>) async throws -> [DisplayableSong] { try unavailable() }
    func savePlayQueue(songIds: [String], currentIndex: Int, positionSeconds: Double) async throws {}
    func getPlayQueue() async throws -> SavedPlayQueue? { nil }
    func getArtistInfo(forArtistID artistID: String, count: Int) async throws -> ArtistInfo { try unavailable() }
    func getArtistMBID(forArtistID artistID: String) async throws -> String? { nil }
    func findArtist(byName name: String) async -> ArtistID3? { nil }
    func topSongs(artist: String, count: Int) async throws -> [DisplayableSong] { [] }
}

/// The ListenBrainz half of the stack: a service (with its own transport) and a provider
/// reading through a second transport.
private struct LBStack {
    let provider: ListenBrainzRecommendationProvider
    let service: ListenBrainzService

    init(serviceTransport: any ListenBrainzTransport, providerTransport: any ListenBrainzTransport) {
        let throwawayDefaults = UserDefaults(suiteName: "test.rsi.\(UUID().uuidString)")!
        let lbService = ListenBrainzService(
            client: ListenBrainzClient(transport: serviceTransport),
            keychain: MemoryOnlyKeychain(),
            userDefaults: throwawayDefaults
        )
        provider = ListenBrainzRecommendationProvider(
            client: ListenBrainzClient(transport: providerTransport),
            service: lbService,
            libraryService: EmptyLibrary()
        )
        service = lbService
    }
}

// MARK: - Integration tests

@Suite("RecommendationService — integration with LB + Subsonic providers")
struct RecommendationServiceIntegrationTests {

    @Test("with ListenBrainz on, fresh releases come from it and Subsonic is never needed")
    func enabledListenBrainzSuppliesReleases() async throws {
        let enableTransport = QueuedLBTransport()
        enableTransport.queue(status: 200, body: Data(#"{"payload":{"count":0}}"#.utf8))  // answers enable()'s lookup
        let releaseTransport = QueuedLBTransport()
        releaseTransport.queue(status: 200, body: singleLBReleaseBody)

        let stack = LBStack(serviceTransport: enableTransport, providerTransport: releaseTransport)
        try await stack.service.enable(username: "testuser")

        // Has no albums; reaching it would make the result empty.
        let service = RecommendationService(providers: [stack.provider, FixedAnswerProvider()])

        let releases = try await service.freshReleases()
        try #require(releases.count == 1)
        #expect(releases[0].title == "LB Album")
    }

    @Test("with ListenBrainz off, fresh releases are empty because Subsonic has none either")
    func disabledListenBrainzYieldsNothing() async throws {
        // enable() is never called, so the service stays disabled.
        let stack = LBStack(serviceTransport: QueuedLBTransport(), providerTransport: QueuedLBTransport())

        // Like Subsonic, which offers no fresh releases.
        let service = RecommendationService(providers: [stack.provider, FixedAnswerProvider()])

        #expect(try await service.freshReleases().isEmpty)
    }

    @Test("similar artists fall through an empty ListenBrainz answer to Subsonic")
    func similarArtistsUseSubsonicFallback() async throws {
        let stack = LBStack(serviceTransport: QueuedLBTransport(), providerTransport: QueuedLBTransport())
        let service = RecommendationService(providers: [stack.provider, FixedAnswerProvider(artists: [subsonicOnlyArtist])])

        #expect(try await service.similarArtists(to: "any-artist-id") == [subsonicOnlyArtist])
    }
}
