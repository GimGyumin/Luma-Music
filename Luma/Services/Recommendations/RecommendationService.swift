// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// Asks recommendation providers in priority order and returns the first non-empty answer.
/// A provider that throws stops the search and the error reaches the caller.
actor RecommendationService {
    private let chain: [any RecommendationProvider]

    init(providers: [any RecommendationProvider]) {
        chain = providers
    }

    func similarArtists(to artistID: String, limit: Int = 20) async throws -> [SimilarArtistRecommendation] {
        guard limit > 0 else { return [] }
        try Task.checkCancellation()

        let providerCount = chain.count
        Logger.recommendations.debug("[RS] similarArtists start artistID=\(artistID, privacy: .public) limit=\(limit, privacy: .public) providers=\(providerCount, privacy: .public)")
        for provider in chain {
            let name = displayName(of: provider)
            let startedAt = Date()
            Logger.recommendations.debug("[RS] → \(name, privacy: .public).similarArtists")

            let found = try await provider.similarArtists(toArtistID: artistID, limit: limit)
            try Task.checkCancellation()

            let seconds = String(format: "%.2f", Date().timeIntervalSince(startedAt))
            Logger.recommendations.debug("[RS] ← \(name, privacy: .public) returned \(found.count, privacy: .public) result(s) in \(seconds, privacy: .public)s")
            if !found.isEmpty { return found }
        }

        Logger.recommendations.info("[RS] similarArtists: all providers empty artistID=\(artistID, privacy: .public)")
        return []
    }

    func freshReleases(limit: Int = 20, daysWindow: Int = 90) async throws -> [AlbumRecommendation] {
        guard limit > 0 else { return [] }
        try Task.checkCancellation()

        for provider in chain {
            let found = try await provider.freshReleases(limit: limit, daysWindow: daysWindow)
            try Task.checkCancellation()
            guard !found.isEmpty else { continue }

            let name = displayName(of: provider)
            Logger.recommendations.debug("freshReleases: \(found.count) result(s) from \(name, privacy: .public)")
            return found
        }

        Logger.recommendations.debug("freshReleases: all providers returned empty")
        return []
    }

    /// The concrete type name of a provider, used only in log messages.
    private func displayName(of provider: any RecommendationProvider) -> String {
        String(describing: type(of: provider))
    }
}
