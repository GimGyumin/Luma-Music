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
actor LyricsService {
    nonisolated enum FetchPolicy: Sendable, Equatable {
        case interactive
        /// Backfill favors complete server results over a fast external fallback.
        case libraryGeneration
    }

    let serverService: any ServerServiceProtocol

    let modelContainer: ModelContainer

    let externalProvider: any ExternalLyricsProviding

    let mediaIdentityService: MediaIdentityService?

    let rawLyricsSession: URLSession

    init(
        serverService: any ServerServiceProtocol,
        modelContainer: ModelContainer,
        externalProvider: any ExternalLyricsProviding = CompositeExternalLyricsClient(),
        mediaIdentityService: MediaIdentityService? = nil,
        rawLyricsSession: URLSession = .shared
    ) {
        self.serverService = serverService
        self.modelContainer = modelContainer
        self.externalProvider = externalProvider
        self.mediaIdentityService = mediaIdentityService
        self.rawLyricsSession = rawLyricsSession
    }

    func fetchLyrics(
        forSongId songId: String,
        serverId: UUID,
        match: LyricsMatchInfo? = nil,
        policy: FetchPolicy = .interactive
    ) async throws -> LyricsList {
        let preference = LyricsSourcePreference.current()
        let cached = await cachedLyrics(songId: songId, serverId: serverId)

        switch preference {
        case .embedded:
            if let cached, policy == .interactive, await shouldReturnCached(cached) {
                return cached.list
            }
            do {
                return try await fetchEmbedded(songId: songId, serverId: serverId)
            } catch {
                if let cached, !cached.list.structuredLyrics.isEmpty {
                    return cached.list
                }
                throw error
            }

        case .external:
            if let cached, Self.hasSynced(cached.list) { return cached.list }
            guard let match, match.canQueryExternal else {
                // Nothing to ask the external provider; whatever is cached is the answer.
                guard let cached else { throw LyricsError.notFound }
                return cached.list
            }
            do {
                let external = try await externalProvider.fetchLyrics(match: match)
                await persistLyrics(external, songId: songId, serverId: serverId, fetchedWithEnhanced: false)
                return external
            } catch {
                // A miss or a transport failure both fall back to the cache when there is one.
                guard let cached else { throw error }
                return cached.list
            }

        case .embeddedWithFallback:
            if let cached, policy == .interactive, await shouldReturnCached(cached) {
                return cached.list
            }

            // Both sources are queried at once. The server keeps a short head start — so a karaoke
            // payload from the server still wins the way it always did — while the external lookup
            // (usually far faster) is already on the wire. Previously the external provider was not
            // even asked until the server had answered, so a track whose server has no lyrics kept
            // the lyrics screen waiting for the server's full timeout (~8 s in the field).
            let resolution = await resolveEmbeddedWithFallback(songId: songId, serverId: serverId, match: match, policy: policy)
            switch resolution {
            case .lyrics(let list):
                return list
            case .failure(let error):
                if let cached, !cached.list.structuredLyrics.isEmpty {
                    return cached.list
                }
                throw error
            }
        }
    }

    nonisolated static let serverHeadStart: Duration = .milliseconds(1500)

    enum EmbeddedResolution {
        case lyrics(LyricsList)
        case failure(any Error)
    }

    enum LyricsChoice {
        case server(LyricsList)
        case external(LyricsList)
    }

    enum RaceEvent: Sendable {
        case server(Result<LyricsList, any Error>)
        case external(LyricsList?)
        case headStartElapsed
    }

    func resolveEmbeddedWithFallback(
        songId: String,
        serverId: UUID,
        match: LyricsMatchInfo?,
        policy: FetchPolicy
    ) async -> EmbeddedResolution {
        let externalMatch: LyricsMatchInfo? = (match?.canQueryExternal == true) ? match : nil
        let provider = externalProvider

        return await withTaskGroup(of: RaceEvent.self) { race in
            race.addTask {
                .server(await Self.capture {
                    try await self.fetchEmbedded(songId: songId, serverId: serverId)
                })
            }
            if externalMatch != nil {
                race.addTask {
                    .external(await Self.fetchExternal(provider: provider, match: match))
                }
            }
            if policy == .interactive {
                race.addTask {
                    try? await Task.sleep(for: Self.serverHeadStart)
                    return .headStartElapsed
                }
            }

            var serverResult: Result<LyricsList, any Error>?
            var externalList: LyricsList?
            var externalSettled = externalMatch == nil
            var headStartElapsed = false

            while let arrival = await race.next() {
                switch arrival {
                case .server(let result):
                    serverResult = result
                    if case .failure(let error) = result {
                        Logger.lyrics.debug(
                            "Embedded lyrics unavailable — songId=\(songId, privacy: .public): \(error.logSummary, privacy: .public)"
                        )
                    }
                case .external(let list):
                    externalList = list
                    externalSettled = true
                case .headStartElapsed:
                    headStartElapsed = true
                }

                let choice = Self.chooseSource(
                    embedded: try? serverResult?.get(),
                    embeddedSettled: serverResult != nil,
                    external: externalList,
                    externalSettled: externalSettled,
                    serverHeadStartElapsed: headStartElapsed,
                    waitForServer: policy == .libraryGeneration
                )
                guard let choice else { continue }
                race.cancelAll()
                switch choice {
                case .external(let list):
                    await persistLyrics(list, songId: songId, serverId: serverId, fetchedWithEnhanced: false)
                    return .lyrics(list)
                case .server(let list):
                    return .lyrics(list)
                }
            }

            if let serverResult, case .failure(let error) = serverResult {
                return .failure(error)
            }
            return .failure(LyricsError.notFound)
        }
    }

    nonisolated static func chooseSource(
        embedded: LyricsList?,
        embeddedSettled: Bool,
        external: LyricsList?,
        externalSettled: Bool,
        serverHeadStartElapsed: Bool,
        waitForServer: Bool = false
    ) -> LyricsChoice? {
        // A whole-library pass must not cancel a slow enhanced server response
        // just because LRCLIB already returned line-synced text.
        if waitForServer, !embeddedSettled { return nil }
        // 1. Karaoke wins, wherever it came from.
        if let embedded, Self.hasKaraoke(embedded) { return .server(embedded) }
        if let external, Self.hasKaraoke(external) { return .external(external) }

        let embeddedUsable = embedded?.structuredLyrics.isEmpty == false
        let externalUsable = external?.structuredLyrics.isEmpty == false

        // 2. Server has nothing usable (yet).
        guard embeddedUsable, let embedded else {
            if externalUsable, let external {
                // Hold the line for the server's head start so a karaoke payload it is about to
                // send is not pre-empted by plain LRC.
                return serverHeadStartElapsed || embeddedSettled ? .external(external) : nil
            }
            return nil   // still pending, or nothing anywhere (caller keeps its error behaviour)
        }

        // 3. Server answered with usable lyrics: still look for an external upgrade.
        if !externalSettled { return nil }
        if let external, externalUsable,
           Self.hasSynced(external), !Self.hasSynced(embedded) {
            return .external(external)
        }
        return .server(embedded)
    }

    static func capture<T>(_ operation: () async throws -> T) async -> Result<T, any Error> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error)
        }
    }

    static func fetchExternal(
        provider: any ExternalLyricsProviding,
        match: LyricsMatchInfo?
    ) async -> LyricsList? {
        guard let match, match.canQueryExternal else { return nil }
        do {
            return try await provider.fetchLyrics(match: match)
        } catch {
            Logger.lyrics.debug("External lyrics fallback missed: \(error.logSummary, privacy: .public)")
            return nil
        }
    }

    nonisolated func selectBestLanguage(
        from payload: LyricsList,
        locale systemLocale: Locale = .current,
        preferred chosenLanguage: String? = nil
    ) -> StructuredLyrics? {
        let all = payload.structuredLyrics
        guard !all.isEmpty else { return nil }
        let primary = all.filter(\.isPrimaryLayer)
        let entries = primary.isEmpty ? all : primary

        /// OpenSubsonic treats "xxx" and "und" alike; fold both onto "und".
        func canonicalLanguage(_ code: String?) -> String? {
            code == "xxx" ? "und" : code
        }

        /// The richest set in `candidates`, or `nil` when there are none.
        func richest(_ candidates: [StructuredLyrics]) -> StructuredLyrics? {
            if candidates.isEmpty { return nil }
            return candidates.max(by: { lhs, rhs in
                // Prefer word-level karaoke / richer cue data (sidecar TTML) over plain LRC.
                if lhs.hasKaraokeCues != rhs.hasKaraokeCues {
                    return !lhs.hasKaraokeCues && rhs.hasKaraokeCues
                }
                let lCues = lhs.cueLine.reduce(0) { $0 + $1.cue.count }
                let rCues = rhs.cueLine.reduce(0) { $0 + $1.cue.count }
                if lCues != rCues { return lCues < rCues }
                if lhs.agents.count != rhs.agents.count {
                    return lhs.agents.count < rhs.agents.count
                }
                if lhs.synced != rhs.synced { return !lhs.synced && rhs.synced }
                return false
            })
        }

        /// The richest primary set whose language is `code`.
        func richestSet(inLanguage code: String) -> StructuredLyrics? {
            richest(entries.filter { canonicalLanguage($0.lang) == code })
        }

        // Word-level karaoke / agent-rich tracks win over language / locale.
        if let karaoke = richest(entries.filter { $0.synced && $0.hasKaraokeCues }) {
            return karaoke
        }

        // Karaoke may live on a non-primary layer in some server payloads.
        if entries.count != all.count,
           let karaoke = richest(all.filter { $0.synced && $0.hasKaraokeCues }) {
            return karaoke
        }

        // Among non-karaoke tracks, still prefer the richest synced set (more lines / cues):
        // first in the language the user picked, then in the system language.
        if let chosenLanguage, let hit = richestSet(inLanguage: chosenLanguage) {
            return hit
        }
        let systemLanguage = systemLocale.language.languageCode?.identifier ?? ""
        if !systemLanguage.isEmpty, let hit = richestSet(inLanguage: systemLanguage) {
            return hit
        }

        return richest(entries)
    }

    struct CachedEntry {
        let list: LyricsList
        /// `true` when this payload was fetched with `enhanced=true` (songLyrics v2).
        let fetchedWithEnhanced: Bool
        /// Original response body, retained for TTML translations and pronunciation layers.
        let rawTTML: Data?
    }

    struct PersistedLyricsCache: Codable {
        let fetchedWithEnhanced: Bool
        let lyricsList: LyricsList
        var rawTTML: Data? = nil
    }

    enum LyricKind: String, Sendable, Equatable, Hashable {
        /// Word-level (karaoke) timing — TTML / songLyrics v2 cues.
        case karaoke
        /// Line-level synced lyrics — LRC / ELRC.
        case synced
        /// Plain text without timing.
        case unsynced
    }

    struct LibraryLyricsProgress: Sendable, Equatable, Hashable {
        var processed = 0
        var total = 0
        var found = 0
        var skipped = 0
        var missing = 0
        var failed = 0
    }

    struct LibraryLyricsEvent: Sendable, Equatable, Hashable {
        enum Outcome: Sendable, Equatable, Hashable {
            case found(LyricKind)
            case skipped
            case missing
            case failed(String)
        }

        let songTitle: String
        let artist: String?
        let outcome: Outcome
        let progress: LibraryLyricsProgress
    }

    enum LibraryGenerationMode: Sendable {
        case appCache
        /// Always contact the server: its lyrics plugin owns sidecar file writing.
        case serverFiles
    }

    nonisolated static let maximumCachedLyrics = 2_000

    nonisolated static let lyricsCacheTarget = 1_800

    nonisolated static let libraryCapacityKey = "luma.lyrics.libraryCacheCapacity"
}
