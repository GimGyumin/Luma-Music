// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import OSLog

/// Recommendations backed by ListenBrainz: personal fresh releases (cached per username and
/// day window) and similar artists, matched against the local library by name.
actor ListenBrainzRecommendationProvider: RecommendationProvider {
    private let api: ListenBrainzClient
    private let settings: ListenBrainzService
    private let library: any LibraryServiceProtocol
    private let cacheLifetime: TimeInterval

    private struct ReleaseCacheKey: Hashable {
        let username: String
        let window: Int
    }

    private struct CachedReleases {
        let albums: [AlbumRecommendation]
        let validUntil: Date
    }

    private var releaseCache: [ReleaseCacheKey: CachedReleases] = [:]

    // The literal is a valid URL, so the force unwrap cannot fail.
    nonisolated private static let coverArchiveRoot = URL(string: "https://coverartarchive.org")!

    /// Parses ListenBrainz release dates ("yyyy-MM-dd") as UTC days, independent of the device locale.
    nonisolated private static let releaseDayParser: DateFormatter = {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd"
        return parser
    }()

    init(
        client: ListenBrainzClient,
        service: ListenBrainzService,
        libraryService: any LibraryServiceProtocol,
        cacheTTL: TimeInterval = 6 * 3600
    ) {
        api = client
        settings = service
        library = libraryService
        cacheLifetime = cacheTTL
    }

    // MARK: - RecommendationProvider

    func freshReleases(limit: Int, daysWindow: Int) async throws -> [AlbumRecommendation] {
        let state = await settings.currentSnapshot()
        guard state.isEnabled, let username = state.username else { return [] }

        let key = ReleaseCacheKey(username: username, window: daysWindow)
        if let cached = releaseCache[key], cached.validUntil > Date() {
            return Array(cached.albums.prefix(limit))
        }

        let releases: [LBFreshReleaseDTO]
        do {
            releases = try await api.freshReleases(forUser: username, daysWindow: daysWindow)
        } catch ListenBrainzError.userNotFound {
            Logger.listenBrainz.warning("freshReleases: LB user not found — returning empty (stale username?)")
            return []
        }

        // Newest first; releases without a date go to the end.
        let newestFirst = releases
            .map { album(from: $0) }
            .sorted { earlier, later in
                guard let earlierDate = earlier.releaseDate else { return false }
                guard let laterDate = later.releaseDate else { return true }
                return earlierDate > laterDate
            }

        releaseCache[key] = CachedReleases(albums: newestFirst, validUntil: Date().addingTimeInterval(cacheLifetime))
        let lifetimeSeconds = Int(cacheLifetime)
        Logger.listenBrainz.debug("freshReleases: cached \(newestFirst.count, privacy: .public) releases for daysWindow=\(daysWindow, privacy: .public) (TTL \(lifetimeSeconds, privacy: .public)s)")
        return Array(newestFirst.prefix(limit))
    }

    func similarArtists(toArtistID artistID: String, limit: Int) async throws -> [SimilarArtistRecommendation] {
        guard let mbid = await musicBrainzID(forArtistID: artistID) else { return [] }

        // ListenBrainz returns at most 18 artists, already ordered by score.
        let candidates: [LBSimilarArtistDTO]
        do {
            candidates = try await api.similarArtists(mbid: mbid)
        } catch {
            Logger.listenBrainz.warning("similarArtists: LB fetch failed for mbid=\(mbid, privacy: .public)")
            return []
        }

        let kept = candidates.prefix(limit)
        var recommendations: [SimilarArtistRecommendation] = []
        recommendations.reserveCapacity(kept.count)
        for candidate in kept {
            let entry = await recommendation(for: candidate)
            recommendations.append(entry)
        }

        let ownedCount = recommendations.reduce(into: 0) { count, item in
            if item.inLibrary { count += 1 }
        }
        Logger.listenBrainz.debug("similarArtists: \(recommendations.count, privacy: .public) results (\(ownedCount, privacy: .public) in library) for mbid=\(mbid, privacy: .public)")
        return recommendations
    }

    // MARK: - Similar artist helpers

    /// Looks up the MusicBrainz ID of a Subsonic artist (via getArtistInfo2). Any failure,
    /// including a missing ID, yields `nil`.
    private func musicBrainzID(forArtistID artistID: String) async -> String? {
        let found: String?
        do {
            found = try await library.getArtistMBID(forArtistID: artistID)
        } catch {
            Logger.listenBrainz.warning("similarArtists: MBID lookup failed for artistID=\(artistID, privacy: .public)")
            return nil
        }
        if found == nil {
            Logger.listenBrainz.debug("similarArtists: no MBID for artistID=\(artistID, privacy: .public)")
        }
        return found
    }

    /// Builds the recommendation for one ListenBrainz artist. When the library has an artist
    /// with the same name, its Subsonic ID and cover art are used; otherwise the MBID stands in
    /// as the ID and there is no cover.
    private func recommendation(for candidate: LBSimilarArtistDTO) async -> SimilarArtistRecommendation {
        let owned = await library.findArtist(byName: candidate.name)
        return SimilarArtistRecommendation(
            id: owned?.id ?? candidate.artistMbid,
            name: candidate.name,
            coverArt: owned?.coverArt,
            inLibrary: owned != nil,
            mbid: candidate.artistMbid
        )
    }

    // MARK: - Fresh release mapping

    private func album(from release: LBFreshReleaseDTO) -> AlbumRecommendation {
        AlbumRecommendation(
            id: release.releaseGroupMbid,
            title: release.releaseName,
            artistName: release.artistCreditName,
            releaseDate: day(from: release.releaseDate),
            coverArtURL: coverURL(for: release),
            inLibrary: false
        )
    }

    /// Parses a release date, logging (but tolerating) values that do not match "yyyy-MM-dd".
    private func day(from text: String?) -> Date? {
        guard let text else { return nil }
        let parsed = Self.releaseDayParser.date(from: text)
        if parsed == nil {
            Logger.listenBrainz.warning("freshReleases: unparseable release_date '\(text, privacy: .public)'")
        }
        return parsed
    }

    /// Prefers the exact Cover Art Archive image of the release; falls back to the release
    /// group's front cover, and to no cover when neither is known.
    private func coverURL(for release: LBFreshReleaseDTO) -> URL? {
        if let imageID = release.caaId, let hostRelease = release.caaReleaseMbid {
            return archiveURL(["release", hostRelease, "\(imageID)-250.jpg"])
        }
        if let group = release.releaseGroupMbid {
            return archiveURL(["release-group", group, "front-250"])
        }
        return nil
    }

    private func archiveURL(_ segments: [String]) -> URL {
        segments.reduce(Self.coverArchiveRoot) { url, segment in
            url.appendingPathComponent(segment)
        }
    }
}
