// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Mock

private enum ScriptedProviderError: Error { case scripted }

/// Cancels the task it runs in, then answers with nothing.
private struct SelfCancellingProvider: RecommendationProvider {
    func similarArtists(toArtistID: String, limit: Int) async throws -> [SimilarArtistRecommendation] {
        withUnsafeCurrentTask { task in task?.cancel() }
        return []
    }
}

/// Returns fixed artists and albums, or throws for every call when `failing` is set.
private struct ScriptedProvider: RecommendationProvider {
    var artists: [SimilarArtistRecommendation] = []
    var albums: [AlbumRecommendation] = []
    var failing = false

    func similarArtists(toArtistID: String, limit: Int) async throws -> [SimilarArtistRecommendation] {
        try failIfScripted()
        return artists
    }

    func freshReleases(limit: Int, daysWindow: Int) async throws -> [AlbumRecommendation] {
        try failIfScripted()
        return albums
    }

    private func failIfScripted() throws {
        guard !failing else { throw ScriptedProviderError.scripted }
    }
}

/// Shorthand for a service consulting `providers` in the given order.
private func recommendations(_ providers: any RecommendationProvider...) -> RecommendationService {
    RecommendationService(providers: providers)
}

// MARK: - Fixtures

private let rsFirstArtist = SimilarArtistRecommendation(id: "a1", name: "Artist One", coverArt: nil, inLibrary: true, mbid: nil)
private let rsSecondArtist = SimilarArtistRecommendation(id: "a2", name: "Artist Two", coverArt: nil, inLibrary: true, mbid: nil)
private let rsOnlyAlbum = AlbumRecommendation(
    id: "al1",
    title: "Album One",
    artistName: "Artist One",
    releaseDate: nil,
    coverArtURL: nil,
    inLibrary: true
)

// MARK: - RecommendationService — similarArtists

@Suite("RecommendationService — similarArtists")
struct RecommendationServiceSimilarArtistsTests {

    @Test("a lone provider's artists come back unchanged")
    func loneProviderAnswers() async throws {
        let service = recommendations(ScriptedProvider(artists: [rsFirstArtist]))
        #expect(try await service.similarArtists(to: "a1") == [rsFirstArtist])
    }

    @Test func cancelledLookupDoesNotStartFallback() async {
        let service = recommendations(SelfCancellingProvider(), ScriptedProvider(failing: true))
        let pending = Task { try await service.similarArtists(to: "a1") }
        await #expect(throws: CancellationError.self) { try await pending.value }
    }

    @Test("a lone provider with no artists yields none")
    func loneProviderEmpty() async throws {
        let service = recommendations(ScriptedProvider())
        #expect(try await service.similarArtists(to: "a1").isEmpty)
    }

    @Test("when two providers both answer, the earlier one wins")
    func earlierProviderWins() async throws {
        let service = recommendations(
            ScriptedProvider(artists: [rsFirstArtist]),
            ScriptedProvider(artists: [rsSecondArtist])
        )
        #expect(try await service.similarArtists(to: "x") == [rsFirstArtist])
    }

    @Test("an empty first provider falls through to the second")
    func fallsThroughEmptyProvider() async throws {
        let service = recommendations(ScriptedProvider(), ScriptedProvider(artists: [rsFirstArtist]))
        #expect(try await service.similarArtists(to: "x") == [rsFirstArtist])
    }

    @Test("a provider's error reaches the caller")
    func providerErrorPropagates() async {
        let service = recommendations(ScriptedProvider(failing: true))
        await #expect(throws: ScriptedProviderError.self) {
            _ = try await service.similarArtists(to: "x")
        }
    }
}

// MARK: - RecommendationService — freshReleases

@Suite("RecommendationService — freshReleases")
struct RecommendationServiceFreshReleasesTests {

    @Test("a provider with no albums yields none")
    func providerWithoutAlbums() async throws {
        let service = recommendations(ScriptedProvider())
        #expect(try await service.freshReleases().isEmpty)
    }

    @Test("a provider's albums come back unchanged")
    func providerAlbumsReturned() async throws {
        let service = recommendations(ScriptedProvider(albums: [rsOnlyAlbum]))
        #expect(try await service.freshReleases() == [rsOnlyAlbum])
    }

    @Test func emptyLimitSkipsRemoteProviders() async throws {
        let service = recommendations(ScriptedProvider(failing: true))
        #expect(try await service.freshReleases(limit: 0).isEmpty)
        #expect(try await service.similarArtists(to: "a1", limit: -1).isEmpty)
    }

    @Test("a provider's error reaches the caller")
    func providerErrorPropagates() async {
        let service = recommendations(ScriptedProvider(failing: true))
        await #expect(throws: ScriptedProviderError.self) {
            _ = try await service.freshReleases()
        }
    }
}
