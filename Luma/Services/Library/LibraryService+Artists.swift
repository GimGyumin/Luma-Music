// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import SwiftSonic
import OSLog

extension LibraryService {
    // MARK: - Similar artists support

    func topSongs(artist: String, count: Int) async throws -> [DisplayableSong] {
        try await read { try await $0.getTopSongs(artist: artist, count: count) }.map { DisplayableSong(from: $0) }
    }

    func getArtistInfo(forArtistID artistID: String, count: Int) async throws -> ArtistInfo {
        let client = try await client()
        let token = try token()
        if let entry = artistInfoCache.value(forKey: artistID) {
            let cached = entry.info
            let satisfied = entry.requestedCount
            let similarHave = cached.similarArtist?.count ?? 0
            // count:0 is bio/MBID only — never let it satisfy a later similar-artists request.
            if count <= 0 || satisfied >= count || similarHave >= count {
                Logger.library.debug("[ARTIST-INFO] cache hit artistId=\(artistID, privacy: .public) similarCount=\(similarHave, privacy: .public)")
                return cached
            }
        }
        Logger.library.debug("[ARTIST-INFO] cache miss — network call artistId=\(artistID, privacy: .public) count=\(count, privacy: .public)")
        let requestStart = Date()
        do {
            let info = try await client.getArtistInfo2(id: artistID, count: count)
            let took = String(format: "%.2f", Date().timeIntervalSince(requestStart))
            Logger.library.debug("[ARTIST-INFO] success artistId=\(artistID, privacy: .public) \(took, privacy: .public)s similarCount=\(info.similarArtist?.count ?? 0, privacy: .public)")
            try await requireCurrent(token)
            artistInfoCache.insert(CachedArtistInfo(info: info, requestedCount: max(count, 0)),
                forKey: artistID, cost: 1 + (info.similarArtist?.count ?? 0))
            return info
        } catch {
            let took = String(format: "%.2f", Date().timeIntervalSince(requestStart))
            Logger.library.warning("[ARTIST-INFO] FAILED after \(took, privacy: .public)s artistId=\(artistID, privacy: .public): \(error.logSummary, privacy: .public)")
            throw error
        }
    }

    func getArtistMBID(forArtistID artistID: String) async throws -> String? {
        let info = try await getArtistInfo(forArtistID: artistID, count: 20)
        return info.musicBrainzId
    }

    func findArtist(byName name: String) async -> ArtistID3? {
        guard (try? await client()) != nil, let token = try? token() else { return nil }
        if artistsByName == nil {
            // Share one build between concurrent lookups.
            let build: Task<Void, Never>
            if let running = artistIndexTask {
                Logger.library.debug("[FIND-ARTIST] awaiting in-progress build name=\(name, privacy: .private)")
                build = running
            } else {
                Logger.library.debug("[FIND-ARTIST] index not built — starting build name=\(name, privacy: .private)")
                build = Task { await self.rebuildArtistsByName() }
                artistIndexTask = build
            }
            await build.value
            guard (try? await requireCurrent(token)) != nil else { return nil }
            artistIndexTask = nil
        } else {
            Logger.library.debug("[FIND-ARTIST] index ready entries=\(self.artistsByName?.count ?? 0, privacy: .public) name=\(name, privacy: .private)")
        }
        guard let match = artistsByName?[Self.normalizeArtistName(name)] else {
            Logger.library.debug("[FIND-ARTIST] NOT FOUND '\(name, privacy: .private)'")
            return nil
        }
        Logger.library.debug("[FIND-ARTIST] FOUND '\(name, privacy: .private)' → id=\(match.id, privacy: .public)")
        return match
    }

    private func rebuildArtistsByName() async {
        guard (try? await client()) != nil, let token = try? token(),
              let indices = try? await artists() else { return }
        let everyone = indices.flatMap { $0.artist }
        var byName: [String: ArtistID3] = [:]
        byName.reserveCapacity(everyone.count)
        for (position, candidate) in everyone.enumerated() {
            let key = Self.normalizeArtistName(candidate.name)
            if byName[key] == nil { byName[key] = candidate }
            // Let other work on the actor run every 200 entries.
            if position > 0, position.isMultiple(of: 200) { await Task.yield() }
        }
        guard (try? await requireCurrent(token)) != nil else { return }
        artistsByName = byName
        let entryCount = everyone.count
        Logger.library.info("[FIND-ARTIST] index built: \(entryCount, privacy: .public) entries")
    }

    /// Applies diacritics-insensitive folding, lowercasing, and whitespace trimming.
    /// `internal` so it is accessible from the test target via `@testable import`.
    nonisolated static func normalizeArtistName(_ name: String) -> String {
        let folded = name.folding(options: .diacriticInsensitive, locale: .current)
        return folded.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
