// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Luma

// MARK: - Mock provider

/// Answers fresh-release requests from a fixed list, trimmed to the requested limit,
/// or fails as if offline.
private struct CannedReleaseProvider: RecommendationProvider {
    var releases: [AlbumRecommendation] = []
    var offline = false

    func freshReleases(limit: Int, daysWindow: Int) async throws -> [AlbumRecommendation] {
        guard !offline else { throw URLError(.notConnectedToInternet) }
        return Array(releases.prefix(limit))
    }

    func similarArtists(toArtistID: String, limit: Int) async throws -> [SimilarArtistRecommendation] { [] }
}

// MARK: - Spy provider (remembers the request parameters)

@MainActor
private final class ReleaseRequestSpy: RecommendationProvider {
    private(set) var seenLimit: Int?
    private(set) var seenDaysWindow: Int?

    func freshReleases(limit: Int, daysWindow: Int) async throws -> [AlbumRecommendation] {
        (seenLimit, seenDaysWindow) = (limit, daysWindow)
        return []
    }
}

// MARK: - Library stub (only the paged song listing is meaningful)

@MainActor
private final class PagedSongsLibrary: LibraryServiceProtocol {
    /// Songs returned for each requested offset; unknown offsets yield an empty page.
    var pagesByOffset: [Int: [Song]] = [:]
    /// Every offset asked for, in call order.
    var offsetsAsked: [Int] = []

    private func unsupported<Value>() throws -> Value { throw URLError(.unknown) }
    private func rejectWrite() throws { throw URLError(.unknown) }

    func librarySongs(offset: Int, count: Int) async throws -> [Song] {
        offsetsAsked.append(offset)
        return pagesByOffset[offset, default: []]
    }

    func song(id: String) async throws -> Song { try unsupported() }
    func artists() async throws -> [ArtistIndex] { try unsupported() }
    func artist(id: String) async throws -> ArtistID3 { try unsupported() }
    func album(id: String) async throws -> AlbumID3 { try unsupported() }
    func fetchAllTracks(forArtistID artistID: String) async throws -> [DisplayableSong] { try unsupported() }
    func playlists() async throws -> [Playlist] { try unsupported() }
    func playlist(id: String) async throws -> PlaylistWithSongs { try unsupported() }
    func search(_ query: String) async throws -> SearchResult3 { try unsupported() }
    func coverArtURL(id: String, size: Int?) async -> URL? { nil }
    func streamURL(songId: String) async -> URL? { nil }
    func star(songIds: [String], albumIds: [String], artistIds: [String]) async throws { try rejectWrite() }
    func unstar(songIds: [String], albumIds: [String], artistIds: [String]) async throws { try rejectWrite() }
    func getStarred2() async throws -> Starred2 { try unsupported() }
    func recentlyAddedAlbums(size: Int) async throws -> [AlbumID3] { try unsupported() }
    func allAlbums() async throws -> [AlbumID3] { try unsupported() }
    func scrobble(songId: String, submission: Bool) async {}
    func recentlyPlayedAlbums(size: Int) async throws -> [AlbumID3] { try unsupported() }
    func mostPlayedAlbums(size: Int) async throws -> [AlbumID3] { try unsupported() }
    func randomSongs(size: Int) async throws -> [Song] { try unsupported() }
    func smartShuffleQueue(targetSize: Int) async throws -> [DisplayableSong] { try unsupported() }
    func similarBackfillQueue(targetSize: Int, excludedIds: Set<String>) async throws -> [DisplayableSong] { try unsupported() }
    func savePlayQueue(songIds: [String], currentIndex: Int, positionSeconds: Double) async throws { try rejectWrite() }
    func getPlayQueue() async throws -> SavedPlayQueue? { try unsupported() }
    func getArtistInfo(forArtistID artistID: String, count: Int) async throws -> ArtistInfo { try unsupported() }
    func getArtistMBID(forArtistID artistID: String) async throws -> String? { nil }
    func findArtist(byName name: String) async -> ArtistID3? { nil }
    func topSongs(artist: String, count: Int) async throws -> [DisplayableSong] { [] }
}

// MARK: - Helpers

/// View model reading from `library` with a service that has no providers.
@MainActor
private func spatialViewModel(_ library: PagedSongsLibrary) -> DiscoverViewModel {
    DiscoverViewModel(libraryService: library, recommendationService: RecommendationService(providers: []))
}

/// View model whose only recommendation source is `provider`.
@MainActor
private func releasesViewModel(_ provider: any RecommendationProvider) -> DiscoverViewModel {
    DiscoverViewModel(libraryService: PagedSongsLibrary(), recommendationService: RecommendationService(providers: [provider]))
}

private func undatedRelease(id: String, title: String, artist: String) -> AlbumRecommendation {
    AlbumRecommendation(id: id, title: title, artistName: artist, releaseDate: nil, coverArtURL: nil, inLibrary: false)
}

// MARK: - Tests

@Suite("DiscoverViewModel — fresh releases")
@MainActor
struct DiscoverViewModelFreshReleasesTests {

    @Test("the spatial shelf keeps paging and lists each multichannel album once")
    func spatialShelfPagesAndDeduplicates() async {
        let library = PagedSongsLibrary()
        let stereo = Song(id: "stereo", title: "Stereo", suffix: "aac", albumId: "stereo-album", channelCount: 2)
        let surroundSix = Song(id: "surround", title: "Surround", suffix: "flac", albumId: "surround-album", channelCount: 6)
        let surroundEight = Song(id: "surround-2", title: "Surround 2", suffix: "aac", albumId: "surround-album", channelCount: 8)
        library.pagesByOffset[0] = [stereo]
        library.pagesByOffset[1] = [surroundSix, surroundEight]

        let model = spatialViewModel(library)
        await model.loadSpatialAlbums(force: true)

        #expect(model.spatialAlbums.map(\.id) == ["surround-album"])
        #expect(library.offsetsAsked == [0, 1, 3])
        #expect(!model.isLoadingSpatialAlbums)
    }

    @Test("the spatial shelf stops once the server repeats a page")
    func spatialShelfStopsOnRepeatedPage() async {
        let library = PagedSongsLibrary()
        let repeated = Song(id: "surround", title: "Surround", suffix: "flac", albumId: "album", channelCount: 6)
        library.pagesByOffset = [0: [repeated], 1: [repeated]]

        let model = spatialViewModel(library)
        await model.loadSpatialAlbums(force: true)

        #expect(model.spatialAlbums.count == 1)
        #expect(library.offsetsAsked == [0, 1])
    }

    @Test("whatever the provider returns lands in freshReleases")
    func providerReleasesAreStored() async {
        let expected = [undatedRelease(id: "mbid-1", title: "Test Album", artist: "Test Artist")]
        let model = releasesViewModel(CannedReleaseProvider(releases: expected))
        await model.loadFreshReleases()
        #expect(model.freshReleases == expected)
    }

    @Test("an empty provider leaves freshReleases empty")
    func emptyProviderLeavesNothing() async {
        let model = releasesViewModel(CannedReleaseProvider(releases: []))
        await model.loadFreshReleases()
        #expect(model.freshReleases.isEmpty)
    }

    @Test("a failing provider is swallowed and freshReleases stays empty")
    func failingProviderIsSwallowed() async {
        let model = releasesViewModel(CannedReleaseProvider(offline: true))
        await model.loadFreshReleases()
        #expect(model.freshReleases.isEmpty)
    }

    @Test("isLoadingFreshReleases is false both before and after loading")
    func loadingFlagSettles() async {
        let model = releasesViewModel(CannedReleaseProvider())
        #expect(!model.isLoadingFreshReleases)
        await model.loadFreshReleases()
        #expect(!model.isLoadingFreshReleases)
    }

    @Test("no more than 10 releases are kept")
    func keepsAtMostTen() async {
        let thirty = (0..<30).map { index in
            undatedRelease(id: "id-\(index)", title: "Album \(index)", artist: "Artist")
        }
        let model = releasesViewModel(CannedReleaseProvider(releases: thirty))
        await model.loadFreshReleases()
        #expect(model.freshReleases.count == 10)
    }

    @Test("releases are requested with limit 10 over a 7-day window")
    func requestUsesLimitAndWindow() async {
        let spy = ReleaseRequestSpy()
        let model = releasesViewModel(spy)
        await model.loadFreshReleases()
        #expect(spy.seenLimit == 10)
        #expect(spy.seenDaysWindow == 7)
    }

    @Test("releases are ordered newest first")
    func newestReleaseFirst() async {
        let calendar = Calendar.current
        func mayDay(_ day: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 5, day: day)) ?? Date()
        }
        func dated(_ id: String, _ title: String, onMay day: Int) -> AlbumRecommendation {
            AlbumRecommendation(id: id, title: title, artistName: "X", releaseDate: mayDay(day), coverArtURL: nil, inLibrary: false)
        }
        let unordered = [dated("a", "A", onMay: 10), dated("b", "B", onMay: 1), dated("c", "C", onMay: 20)]
        let model = releasesViewModel(CannedReleaseProvider(releases: unordered))

        await model.loadFreshReleases()

        let order = model.freshReleases.compactMap { release in release.id }
        #expect(order == ["c", "a", "b"], "Expected newest first: c(may-20), a(may-10), b(may-1)")
    }
}
