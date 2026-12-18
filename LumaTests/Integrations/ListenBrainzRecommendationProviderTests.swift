// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Luma

// MARK: - Test doubles

private let scriptedResponseURL = URL(string: "https://api.listenbrainz.org")!

/// Body the user-validation endpoint answers with when `enable(username:)` succeeds.
private let userLookupBody = Data(#"{"payload":{"count":0}}"#.utf8)

/// Hands out pre-recorded ListenBrainz replies first-in first-out and tallies every request.
/// When the script is used up it fails with a timeout, which the client reports as `.network`.
@MainActor
private final class ScriptedLBTransport: ListenBrainzTransport {
    private(set) var callCount: Int = 0
    private var pending: [(body: Data, status: Int)] = []

    func reply(with body: Data = Data(), status: Int) {
        pending.append((body: body, status: status))
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        callCount += 1
        guard let next = pending.first else { throw URLError(.timedOut) }
        pending.removeFirst()
        let canned = HTTPURLResponse(url: scriptedResponseURL, statusCode: next.status, httpVersion: nil, headerFields: nil)!
        return (next.body, canned)
    }
}

/// Fails the running test as soon as anything tries to reach the network through it.
private struct ForbiddenNetworkTransport: ListenBrainzTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        Issue.record("Unexpected ListenBrainz request to \(request.url?.absoluteString ?? "an unknown URL")")
        throw URLError(.timedOut)
    }
}

/// Library double for the provider. Only the MBID lookup and the name index carry data;
/// everything else either refuses or answers with an empty value. With its defaults
/// (no MBID, empty index) it also serves as the inert library for fresh-release tests.
@MainActor
private final class StubArtistLibrary: LibraryServiceProtocol {
    var mbidLookup: Result<String?, any Error> = .success(nil)
    var artistsByName: [String: ArtistID3] = [:]

    private func refuse<Value>() throws -> Value {
        throw URLError(.unknown)
    }

    func getArtistMBID(forArtistID _: String) async throws -> String? { try mbidLookup.get() }

    func findArtist(byName query: String) async -> ArtistID3? { artistsByName[query] }

    func song(id: String) async throws -> Song { try refuse() }
    func artists() async throws -> [ArtistIndex] { try refuse() }
    func artist(id: String) async throws -> ArtistID3 { try refuse() }
    func album(id: String) async throws -> AlbumID3 { try refuse() }
    func fetchAllTracks(forArtistID artistID: String) async throws -> [DisplayableSong] { try refuse() }
    func playlists() async throws -> [Playlist] { try refuse() }
    func playlist(id: String) async throws -> PlaylistWithSongs { try refuse() }
    func search(_ query: String) async throws -> SearchResult3 { try refuse() }
    func getStarred2() async throws -> Starred2 { try refuse() }
    func recentlyAddedAlbums(size: Int) async throws -> [AlbumID3] { try refuse() }
    func allAlbums() async throws -> [AlbumID3] { try refuse() }
    func recentlyPlayedAlbums(size: Int) async throws -> [AlbumID3] { try refuse() }
    func mostPlayedAlbums(size: Int) async throws -> [AlbumID3] { try refuse() }
    func randomSongs(size: Int) async throws -> [Song] { try refuse() }
    func smartShuffleQueue(targetSize: Int) async throws -> [DisplayableSong] { try refuse() }
    func similarBackfillQueue(targetSize: Int, excludedIds: Set<String>) async throws -> [DisplayableSong] { try refuse() }
    func getArtistInfo(forArtistID artistID: String, count: Int) async throws -> ArtistInfo { try refuse() }

    func coverArtURL(id: String, size: Int?) async -> URL? { .none }
    func streamURL(songId: String) async -> URL? { .none }
    func getPlayQueue() async throws -> SavedPlayQueue? { .none }
    func topSongs(artist: String, count: Int) async throws -> [DisplayableSong] { [] }

    func star(songIds: [String], albumIds: [String], artistIds: [String]) async throws {}
    func unstar(songIds: [String], albumIds: [String], artistIds: [String]) async throws {}
    func scrobble(songId: String, submission: Bool) async {}
    func savePlayQueue(songIds: [String], currentIndex: Int, positionSeconds: Double) async throws {}
}

// MARK: - Payload builders

/// One `fresh-releases` entry written with ListenBrainz's own keys.
/// Properties left nil are not emitted, mimicking entries that lack the field.
private nonisolated struct ReleaseFixture: Encodable {
    let artist: String
    let title: String
    var date: String? = nil
    var group: String? = nil
    var caaID: Int? = nil
    var caaRelease: String? = nil

    enum CodingKeys: String, CodingKey {
        case artist = "artist_credit_name"
        case title = "release_name"
        case date = "release_date"
        case group = "release_group_mbid"
        case caaID = "caa_id"
        case caaRelease = "caa_release_mbid"
    }
}

private nonisolated struct ReleasePayloadFixture: Encodable {
    let releases: [ReleaseFixture]
}

private nonisolated struct ReleaseFeedEnvelope: Encodable {
    let payload: ReleasePayloadFixture
}

/// One entry of the artist page's `similarArtists.artists` list.
private nonisolated struct SimilarArtistFixture: Encodable {
    let mbid: String
    let name: String
    let score: Int

    enum CodingKeys: String, CodingKey {
        case mbid = "artist_mbid"
        case name
        case score
    }
}

private nonisolated struct SimilarArtistsPayloadFixture: Encodable {
    let artists: [SimilarArtistFixture]
}

private nonisolated struct SimilarArtistsEnvelope: Encodable {
    let similarArtists: SimilarArtistsPayloadFixture
}

/// Serialises a fixture tree; only strings and integers are involved, so encoding cannot fail.
private func encodedFixture<Fixture: Encodable>(_ fixture: Fixture) -> Data {
    try! JSONEncoder().encode(fixture)
}

private func releaseFeed(_ releases: [ReleaseFixture]) -> Data {
    encodedFixture(ReleaseFeedEnvelope(payload: ReleasePayloadFixture(releases: releases)))
}

/// A single fully-populated release, including Cover Art Archive identifiers.
private var singleReleaseFeed: Data {
    releaseFeed([
        ReleaseFixture(
            artist: "Test Artist",
            title: "Test Album",
            date: "2026-06-01",
            group: "rrrrrrrr-gggg-mmmm-bbbb-iiiiiiiiiiii",
            caaID: 111222333,
            caaRelease: "cccccccc-aaaa-bbbb-cccc-aaaaaaaaaaaa"
        ),
    ])
}

/// First entry has a parseable date, the second does not.
private var goodAndBadDateFeed: Data {
    releaseFeed([
        ReleaseFixture(artist: "Good Date Artist", title: "Good Date Album",
                       date: "2026-05-01", group: "11111111-0000-0000-0000-000000000000"),
        ReleaseFixture(artist: "Bad Date Artist", title: "Bad Date Album",
                       date: "not-a-date", group: "22222222-0000-0000-0000-000000000000"),
    ])
}

/// Five releases between January and May, listed oldest first the way ListenBrainz sends them.
private var oldestFirstFeed: Data {
    let entries: [(name: String, title: String, day: String, group: String)] = [
        ("Old1", "Old 1", "2026-01-10", "old1"),
        ("Old2", "Old 2", "2026-02-15", "old2"),
        ("Old3", "Old 3", "2026-03-01", "old3"),
        ("New2", "New 2", "2026-05-05", "new2"),
        ("New1", "New 1", "2026-05-10", "new1"),
    ]
    return releaseFeed(entries.map { entry in
        ReleaseFixture(artist: entry.name, title: entry.title, date: entry.day, group: entry.group)
    })
}

/// May and April releases with an undated one in between (decodes to a nil releaseDate).
private var undatedInTheMiddleFeed: Data {
    releaseFeed([
        ReleaseFixture(artist: "May", title: "May Album", date: "2026-05-01", group: "may"),
        ReleaseFixture(artist: "Nil", title: "Nil Album", group: "nil"),
        ReleaseFixture(artist: "Apr", title: "April Album", date: "2026-04-01", group: "apr"),
    ])
}

/// A release carrying neither a release-group MBID nor any Cover Art Archive field.
private var coverlessFeed: Data {
    releaseFeed([ReleaseFixture(artist: "No Cover Artist", title: "No Cover Album")])
}

/// Two artists similar to the seed, highest score first.
private var brianAndRogerFeed: Data {
    let artists = [
        SimilarArtistFixture(mbid: "mb-brian", name: "Brian May", score: 3389),
        SimilarArtistFixture(mbid: "mb-roger", name: "Roger Waters", score: 2100),
    ]
    return encodedFixture(SimilarArtistsEnvelope(similarArtists: SimilarArtistsPayloadFixture(artists: artists)))
}

// MARK: - Wiring helpers

private func buildLBService(over transport: any ListenBrainzTransport) -> ListenBrainzService {
    ListenBrainzService(
        client: ListenBrainzClient(transport: transport),
        keychain: SubmitMockKeychain(),
        userDefaults: UserDefaults(suiteName: "test.lbprov.\(UUID().uuidString)")!
    )
}

/// A service that has already passed `enable(username:)` for `username`.
private func signedInService(as username: String) async throws -> ListenBrainzService {
    let lookup = ScriptedLBTransport()
    lookup.reply(with: userLookupBody, status: 200)
    let signedIn = buildLBService(over: lookup)
    try await signedIn.enable(username: username)
    return signedIn
}

/// A transport preloaded with one successful reply per body.
private func feedTransport(_ bodies: Data...) -> ScriptedLBTransport {
    let transport = ScriptedLBTransport()
    for body in bodies {
        transport.reply(with: body, status: 200)
    }
    return transport
}

/// A provider reading the feed through `feed`; the library defaults to an inert stub.
private func buildProvider(feed: any ListenBrainzTransport, service settings: ListenBrainzService, library: (any LibraryServiceProtocol)? = nil, cacheTTL ttl: TimeInterval = 3600) -> ListenBrainzRecommendationProvider {
    ListenBrainzRecommendationProvider(
        client: ListenBrainzClient(transport: feed),
        service: settings,
        libraryService: library ?? StubArtistLibrary(),
        cacheTTL: ttl
    )
}

/// Provider for similar-artist tests: the service is never consulted, the library resolves
/// the seed artist's MBID as configured.
private func similarArtistsProvider(mbid: Result<String?, any Error>, knownArtists: [String: ArtistID3] = [:], feed: any ListenBrainzTransport) -> ListenBrainzRecommendationProvider {
    let library = StubArtistLibrary()
    library.mbidLookup = mbid
    library.artistsByName = knownArtists
    return buildProvider(feed: feed, service: buildLBService(over: ForbiddenNetworkTransport()), library: library)
}

// MARK: - Early-exit tests

@Suite("ListenBrainzRecommendationProvider — early exit")
struct LBProviderEarlyExitTests {

    @Test("a switched-off service yields no releases and makes no request")
    func emptyWhileServiceDisabled() async throws {
        let idleService = buildLBService(over: ForbiddenNetworkTransport())
        let provider = buildProvider(feed: ForbiddenNetworkTransport(), service: idleService)

        let albums = try await provider.freshReleases(limit: 10, daysWindow: 90)
        #expect(albums.isEmpty)
    }

    @Test("a service without a username yields no releases and makes no request")
    func emptyWithoutUsername() async throws {
        // A freshly built service is disabled and has no username. Flipping isEnabled alone
        // would still hit the username guard, so the untouched default state covers both.
        let idleService = buildLBService(over: ForbiddenNetworkTransport())
        let provider = buildProvider(feed: ForbiddenNetworkTransport(), service: idleService)

        let state = await idleService.currentSnapshot()
        #expect(!state.isEnabled)
        #expect(state.username == nil)

        let albums = try await provider.freshReleases(limit: 10, daysWindow: 90)
        #expect(albums.isEmpty)
    }
}

// MARK: - Happy path

@Suite("ListenBrainzRecommendationProvider — happy path")
struct LBProviderHappyPathTests {

    @Test("a signed-in user's feed is mapped to album recommendations")
    func mapsSingleRelease() async throws {
        let service = try await signedInService(as: "testuser")
        let feed = feedTransport(singleReleaseFeed)
        let provider = buildProvider(feed: feed, service: service)

        let releases = try await provider.freshReleases(limit: 10, daysWindow: 90)

        #expect(releases.count == 1)
        let album = try #require(releases.first)
        #expect(album.title == "Test Album")
        #expect(album.artistName == "Test Artist")
        #expect(album.inLibrary == false)
        #expect(album.id == "rrrrrrrr-gggg-mmmm-bbbb-iiiiiiiiiiii")
        let caaCover = URL(string: "https://coverartarchive.org/release/cccccccc-aaaa-bbbb-cccc-aaaaaaaaaaaa/111222333-250.jpg")
        #expect(album.coverArtURL == caaCover)
        #expect(feed.callCount == 1)
    }

    @Test("the limit keeps the newest releases, not the first ones received")
    func limitPrefersNewest() async throws {
        // The feed arrives oldest first; a limit of 3 has to keep the three latest dates.
        let service = try await signedInService(as: "testuser")
        let provider = buildProvider(feed: feedTransport(oldestFirstFeed), service: service)

        let releases = try await provider.freshReleases(limit: 3, daysWindow: 90)

        #expect(releases.count == 3)
        // New1 (10 May), New2 (5 May), Old3 (1 Mar)
        #expect(releases.map(\.id) == ["new1", "new2", "old3"])
    }

    @Test("undated releases sort last, so the limit drops them first")
    func undatedReleaseDroppedFirst() async throws {
        // May, undated, April — with room for two, the undated entry must be the one left out.
        let service = try await signedInService(as: "testuser")
        let provider = buildProvider(feed: feedTransport(undatedInTheMiddleFeed), service: service)

        let kept = try await provider.freshReleases(limit: 2, daysWindow: 90)

        #expect(kept.count == 2)
        #expect(kept.map(\.id) == ["may", "apr"])
        #expect(kept.allSatisfy { $0.id != "nil" })
    }

    @Test("the limit caps the number of releases")
    func limitCapsCount() async throws {
        let service = try await signedInService(as: "testuser")
        let pair = releaseFeed([
            ReleaseFixture(artist: "A1", title: "R1", group: "aa"),
            ReleaseFixture(artist: "A2", title: "R2", group: "bb"),
        ])
        let provider = buildProvider(feed: feedTransport(pair), service: service)

        let releases = try await provider.freshReleases(limit: 1, daysWindow: 90)
        #expect(releases.count == 1)
    }
}

// MARK: - Cache

@Suite("ListenBrainzRecommendationProvider — cache")
struct LBProviderCacheTests {

    /// Asks for the default list (10 releases from the last 90 days) and throws the result away.
    private func requestDefaultFeed(from recommender: ListenBrainzRecommendationProvider) async throws {
        _ = try await recommender.freshReleases(limit: 10, daysWindow: 90)
    }

    @Test("a second request inside the TTL is answered from the cache")
    func secondRequestServedFromCache() async throws {
        let service = try await signedInService(as: "testuser")
        let feed = feedTransport(singleReleaseFeed)
        let provider = buildProvider(feed: feed, service: service, cacheTTL: 3600)

        for _ in 0..<2 {
            try await requestDefaultFeed(from: provider)
        }

        #expect(feed.callCount == 1)
    }

    @Test("a request after the TTL has run out goes back to the network")
    func expiredEntryRefetched() async throws {
        let service = try await signedInService(as: "testuser")
        let feed = feedTransport(singleReleaseFeed, singleReleaseFeed)
        // Entries live for 10 ms; the 50 ms pause below outlasts them.
        let provider = buildProvider(feed: feed, service: service, cacheTTL: 0.01)

        try await requestDefaultFeed(from: provider)
        try await Task.sleep(for: .milliseconds(50))
        try await requestDefaultFeed(from: provider)

        #expect(feed.callCount == 2)
    }

    @Test("switching to another username skips the cached feed")
    func switchingUserBypassesCache() async throws {
        let lookups = ScriptedLBTransport()
        lookups.reply(with: userLookupBody, status: 200)  // user1
        lookups.reply(with: userLookupBody, status: 200)  // user2
        let service = buildLBService(over: lookups)

        let feed = feedTransport(singleReleaseFeed, singleReleaseFeed)
        let provider = buildProvider(feed: feed, service: service, cacheTTL: 3600)

        for user in ["user1", "user2"] {
            try await service.enable(username: user)
            try await requestDefaultFeed(from: provider)
        }

        #expect(feed.callCount == 2)
    }
}

// MARK: - Error handling

@Suite("ListenBrainzRecommendationProvider — error handling")
struct LBProviderErrorTests {

    @Test("an unknown user (404) yields no releases instead of an error")
    func unknownUserYieldsEmpty() async throws {
        let service = try await signedInService(as: "testuser")
        // A 404 stands in for a username ListenBrainz no longer knows.
        let feed = ScriptedLBTransport()
        feed.reply(status: 404)
        let provider = buildProvider(feed: feed, service: service)

        let albums = try await provider.freshReleases(limit: 10, daysWindow: 90)
        #expect(albums.isEmpty)
    }

    @Test("a transport failure reaches the caller as .network")
    func transportFailureSurfaces() async throws {
        let service = try await signedInService(as: "testuser")
        // Nothing scripted: the transport times out and the client wraps it as `.network`.
        let provider = buildProvider(feed: ScriptedLBTransport(), service: service)

        let thrown = await caughtError {
            _ = try await provider.freshReleases(limit: 10, daysWindow: 90)
        }
        if let failure = thrown as? ListenBrainzError, case .network = failure { return }
        Issue.record("Expected .network, got \(String(describing: thrown))")
    }

    /// The error `body` throws, or `nil` when it finishes normally.
    private func caughtError(_ body: () async throws -> Void) async -> (any Error)? {
        do {
            try await body()
            return nil
        } catch {
            return error
        }
    }
}

// MARK: - Mapping

@Suite("ListenBrainzRecommendationProvider — mapping")
struct LBProviderMappingTests {

    /// Feeds `body` to a provider for a signed-in user and returns the first mapped album.
    private func firstRelease(from body: Data) async throws -> AlbumRecommendation {
        let service = try await signedInService(as: "u")
        let provider = buildProvider(feed: feedTransport(body), service: service)
        let releases = try await provider.freshReleases(limit: 10, daysWindow: 90)
        return try #require(releases.first)
    }

    @Test("with both CAA fields the cover is the CAA release image")
    func coverFromArchiveRelease() async throws {
        let body = releaseFeed([
            ReleaseFixture(artist: "A", title: "R", group: "rg-mbid", caaID: 9876, caaRelease: "rel-mbid"),
        ])
        let album = try await firstRelease(from: body)
        #expect(album.coverArtURL == URL(string: "https://coverartarchive.org/release/rel-mbid/9876-250.jpg"))
    }

    @Test("without a CAA id the cover falls back to the release-group image")
    func coverFromReleaseGroup() async throws {
        let body = releaseFeed([ReleaseFixture(artist: "A", title: "R", group: "rg-only-mbid")])
        let album = try await firstRelease(from: body)
        #expect(album.coverArtURL == URL(string: "https://coverartarchive.org/release-group/rg-only-mbid/front-250"))
    }

    @Test("there is no cover URL without any MBID or CAA field")
    func noCoverWithoutIdentifiers() async throws {
        let album = try await firstRelease(from: coverlessFeed)
        #expect(album.coverArtURL == nil)
    }

    @Test("a malformed release_date blanks only that entry's date; the other entry keeps its own")
    func badDateDoesNotPoisonBatch() async throws {
        let service = try await signedInService(as: "u")
        let provider = buildProvider(feed: feedTransport(goodAndBadDateFeed), service: service)

        let decoded = try await provider.freshReleases(limit: 10, daysWindow: 90)
        #expect(decoded.count == 2)

        // Order follows the fixture: the well-dated entry first, the malformed one second.
        #expect(decoded[0].releaseDate != nil, "Good Date Artist should have a parsed date")
        #expect(decoded[1].releaseDate == nil, "Bad Date Artist has an unparseable release_date")
    }
}

// MARK: - Window isolation

@Suite("LBProviderWindowTests")
struct LBProviderWindowTests {

    @Test("each daysWindow is cached on its own, so two windows mean two requests")
    func eachWindowFetchedSeparately() async throws {
        let service = try await signedInService(as: "testuser")
        let feed = feedTransport(singleReleaseFeed, singleReleaseFeed)  // 7-day, then 90-day
        let provider = buildProvider(feed: feed, service: service, cacheTTL: 3600)

        for window in [7, 90] {
            _ = try await provider.freshReleases(limit: 10, daysWindow: window)
        }

        #expect(feed.callCount == 2)
    }

    @Test("asking twice for the same window makes a single request")
    func repeatedWindowReusesCache() async throws {
        let service = try await signedInService(as: "testuser")
        let feed = feedTransport(singleReleaseFeed)
        let provider = buildProvider(feed: feed, service: service, cacheTTL: 3600)

        for window in [7, 7] {
            _ = try await provider.freshReleases(limit: 10, daysWindow: window)
        }

        #expect(feed.callCount == 1)
    }
}

// MARK: - Similar artists

@Suite("LBProviderSimilarArtistsTests")
struct LBProviderSimilarArtistsTests {

    @Test("an artist without an MBID gets no similar artists and no request")
    func noMBIDSkipsNetwork() async throws {
        let provider = similarArtistsProvider(mbid: .success(nil), feed: ForbiddenNetworkTransport())

        let similar = try await provider.similarArtists(toArtistID: "sub-ar-123", limit: 20)
        #expect(similar.isEmpty)
    }

    @Test("a failing MBID lookup gets no similar artists and no request")
    func failedMBIDLookupSkipsNetwork() async throws {
        let provider = similarArtistsProvider(
            mbid: .failure(URLError(.cannotConnectToHost)),
            feed: ForbiddenNetworkTransport()
        )

        let similar = try await provider.similarArtists(toArtistID: "sub-ar-123", limit: 20)
        #expect(similar.isEmpty)
    }

    @Test("an artist ListenBrainz does not know (404) gets no similar artists")
    func unknownArtistYieldsEmpty() async throws {
        let feed = ScriptedLBTransport()
        feed.reply(status: 404)
        let provider = similarArtistsProvider(mbid: .success("some-mbid"), feed: feed)

        let similar = try await provider.similarArtists(toArtistID: "sub-ar-123", limit: 20)
        #expect(similar.isEmpty)
    }

    @Test("similar artists keep their names, MBIDs and order")
    func mapsNamesAndMBIDs() async throws {
        let feed = feedTransport(brianAndRogerFeed)
        let provider = similarArtistsProvider(mbid: .success("bowie-mbid"), feed: feed)

        let similar = try await provider.similarArtists(toArtistID: "sub-ar-bowie", limit: 20)

        #expect(similar.count == 2)
        #expect(similar.map(\.name) == ["Brian May", "Roger Waters"])
        #expect(similar.map(\.mbid) == ["mb-brian", "mb-roger"])
        #expect(feed.callCount == 1)
    }

    @Test("a similar artist found in the library takes its Subsonic id and cover")
    func libraryMatchUsesSubsonicIdentity() async throws {
        let brianInLibrary = ArtistID3(id: "ar-brian", name: "Brian May", coverArt: "ca-brian")
        let provider = similarArtistsProvider(
            mbid: .success("bowie-mbid"),
            knownArtists: ["Brian May": brianInLibrary],
            feed: feedTransport(brianAndRogerFeed)
        )

        let similar = try await provider.similarArtists(toArtistID: "sub-ar-bowie", limit: 20)

        let libraryHit = similar.first { $0.name == "Brian May" }
        #expect(libraryHit?.inLibrary == true)
        #expect(libraryHit?.id == "ar-brian")
        #expect(libraryHit?.coverArt == "ca-brian")
        #expect(libraryHit?.mbid == "mb-brian")
    }

    @Test("a similar artist missing from the library falls back to its MBID")
    func missingFromLibraryFallsBackToMBID() async throws {
        let provider = similarArtistsProvider(mbid: .success("bowie-mbid"), feed: feedTransport(brianAndRogerFeed))

        let similar = try await provider.similarArtists(toArtistID: "sub-ar-bowie", limit: 20)

        let outsider = similar.first { $0.name == "Roger Waters" }
        #expect(outsider?.inLibrary == false)
        #expect(outsider?.id == "mb-roger")
        #expect(outsider?.coverArt == nil)
        #expect(outsider?.mbid == "mb-roger")
    }

    @Test("the limit caps the number of similar artists")
    func limitCapsArtists() async throws {
        let provider = similarArtistsProvider(mbid: .success("bowie-mbid"), feed: feedTransport(brianAndRogerFeed))

        let similar = try await provider.similarArtists(toArtistID: "sub-ar-bowie", limit: 1)
        #expect(similar.count == 1)
        #expect(similar.first?.name == "Brian May")
    }
}
