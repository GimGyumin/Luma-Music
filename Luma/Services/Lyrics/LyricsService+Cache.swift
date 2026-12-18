// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import SwiftSonic
import OSLog

/// Fetches and caches structured lyrics for the active server, with optional LRCLIB fallback.
///
/// All persistence uses a private ModelContext created per operation.
/// No UIKit or SwiftUI imports — this actor is platform-agnostic.

extension LyricsService {
    nonisolated static func hasSynced(_ list: LyricsList) -> Bool {
        list.structuredLyrics.contains { $0.synced && !$0.line.isEmpty }
    }

    nonisolated static func hasKaraoke(_ list: LyricsList) -> Bool {
        list.structuredLyrics.contains(where: \.hasKaraokeCues)
    }

    func shouldReturnCached(_ cached: CachedEntry) async -> Bool {
        if Self.hasKaraoke(cached.list) { return true }
        guard Self.hasSynced(cached.list) else { return false }
        // Already fetched with enhanced=true — accept line-synced result (song has no cues).
        if cached.fetchedWithEnhanced { return true }
        // Legacy LRC / pre-v2 cache: only re-fetch when the server may offer word-level cues.
        switch await supportsSongLyricsV2() {
        case .some(false):
            return true
        case .some(true), .none:
            return false
        }
    }

    func cachedLyrics(songId: String, serverId: UUID) async -> CachedEntry? {
        // The indexed background lookup: the synchronous variant fetched both identity tables on
        // the main actor and resolved every alias against all aliases, once per lookup (and once
        // per song while generating library lyrics).
        var candidates = await mediaIdentityService?.candidateRemoteIDsInBackground(
            for: songId, serverId: serverId, entityType: .song
        ) ?? [songId]
        if candidates.isEmpty { candidates = [songId] }
        let orderedKeys = candidates.map { "\(serverId.uuidString):\($0)" }
        let context = ModelContext(modelContainer)
        // Fetch only the matching rows through the unique `compositeKey` instead of every cached
        // row (and its payload) for the server.
        let descriptor = FetchDescriptor<CachedLyrics>(predicate: #Predicate { orderedKeys.contains($0.compositeKey) })
        let rows = (try? context.fetch(descriptor)) ?? []
        let firstHit = orderedKeys.lazy.compactMap { key in rows.first { $0.compositeKey == key } }.first
        guard let entry = firstHit else { return nil }
        do {
            return try Self.decodeCachedPayload(entry.jsonPayload)
        } catch {
            Logger.lyrics.error("Cache corrupted — key=\(entry.compositeKey, privacy: .public): \(error.logSummary, privacy: .public)")
            return nil
        }
    }

    nonisolated static func decodeCachedPayload(_ data: Data) throws -> CachedEntry {
        // New envelope first — legacy payloads are bare LyricsList JSON.
        if let envelope = try? JSONDecoder().decode(PersistedLyricsCache.self, from: data) {
            return CachedEntry(
                list: envelope.lyricsList,
                fetchedWithEnhanced: envelope.fetchedWithEnhanced,
                rawTTML: envelope.rawTTML
            )
        }
        let list = try JSONDecoder().decode(LyricsList.self, from: data)
        return CachedEntry(list: list, fetchedWithEnhanced: false, rawTTML: nil)
    }

    func persistLyrics(
        _ list: LyricsList,
        songId: String,
        serverId: UUID,
        fetchedWithEnhanced: Bool,
        rawTTML: Data? = nil
    ) async {
        let resolvedSongID = await MainActor.run {
            mediaIdentityService?.resolveCurrentID(songId, serverId: serverId, entityType: .song) ?? songId
        }
        let envelope = PersistedLyricsCache(
            fetchedWithEnhanced: fetchedWithEnhanced,
            lyricsList: list,
            rawTTML: rawTTML
        )
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        let key = "\(serverId.uuidString):\(resolvedSongID)"
        let context = ModelContext(modelContainer)
        let sameKey = FetchDescriptor<CachedLyrics>(predicate: #Predicate { $0.compositeKey == key })
        if let stale = try? context.fetch(sameKey).first {
            // A foreground lookup may have completed while a bulk lookup was
            // awaiting the network. A late LRC response must not overwrite its cues.
            if let previous = try? Self.decodeCachedPayload(stale.jsonPayload),
               Self.hasKaraoke(previous.list), !Self.hasKaraoke(list) {
                return
            }
            context.delete(stale)
        }
        context.insert(CachedLyrics(songId: resolvedSongID, serverId: serverId, jsonPayload: data))
        Self.saveBestEffort(context)
        // Lyrics JSON is small per row, but a large library opened across accounts can still
        // accumulate one row per track forever. Count first: most writes stay a single insert.
        let cap = Self.effectiveLyricsCacheCap
        if let count = try? context.fetchCount(FetchDescriptor<CachedLyrics>()), count > cap {
            // Trim below the cap rather than deleting one row per write at the boundary:
            // the next 200 inserts stay a single insert instead of a full sorted fetch.
            Self.pruneLyricsCache(in: modelContainer, context: context,
                                  maxEntries: cap - (Self.maximumCachedLyrics - Self.lyricsCacheTarget))
        }
        Logger.lyrics.debug(
            "Persisted lyrics — songId=\(resolvedSongID, privacy: .public) enhanced=\(fetchedWithEnhanced, privacy: .public)"
        )
    }

    nonisolated static var effectiveLyricsCacheCap: Int {
        max(maximumCachedLyrics, UserDefaults.standard.integer(forKey: libraryCapacityKey))
    }

    nonisolated static func reserveLibraryLyricsCapacity(for songCount: Int) {
        let wanted = songCount + maximumCachedLyrics / 4
        guard wanted > effectiveLyricsCacheCap else { return }
        UserDefaults.standard.set(wanted, forKey: libraryCapacityKey)
    }

    nonisolated static func pruneLyricsCache(
        in container: ModelContainer,
        context suppliedContext: ModelContext? = nil,
        maxEntries: Int = maximumCachedLyrics
    ) {
        let context = suppliedContext ?? ModelContext(container)
        let oldestFirst = FetchDescriptor<CachedLyrics>(sortBy: [SortDescriptor(\.fetchedAt, order: .forward)])
        guard let all = try? context.fetch(oldestFirst), all.count > maxEntries else { return }
        for row in all.prefix(all.count - maxEntries) { context.delete(row) }
        saveBestEffort(context)
    }

    nonisolated static func saveBestEffort(_ context: ModelContext) {
        do {
            try context.save()
        } catch {
            return
        }
    }
}
