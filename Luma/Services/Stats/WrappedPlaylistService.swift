// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import OSLog

// MARK: - PlaylistSyncClient

/// The two Subsonic playlist endpoints the Wrapped sync relies on, behind a protocol so
/// tests can substitute a fake. `SwiftSonicClient` already provides both methods, so its
/// conformance below is empty.
nonisolated protocol PlaylistSyncClient: Sendable {
    func getPlaylists(username: String?) async throws -> [Playlist]
    func createPlaylist(name: String?, playlistId: String?, songIds: [String]) async throws -> PlaylistWithSongs
}

extension SwiftSonicClient: PlaylistSyncClient {
    // Both requirements are already part of the client's public API.
}

// MARK: - SyncResult

/// Outcome of one yearly playlist sync attempt.
nonisolated enum SyncResult: Equatable, Sendable {
    /// This month was already synced, or the year had nothing to sync.
    case upToDate, skippedNoData
    /// The playlist now holds `tracksCount` tracks, or the server rejected a step.
    case updated(tracksCount: Int), serverError(String)
}

// MARK: - WrappedPlaylistService

/// Keeps the server playlist "Luma Wrapped <year>" filled with the year's most played tracks.
///
/// At most once per calendar month it asks `StatsService` for the year's top 100 tracks
/// and swaps the playlist's contents in a single `createPlaylist` call in replace mode.
/// Its own state lives in `WrappedPreferences` (UserDefaults); it never opens SwiftData.
actor WrappedPlaylistService {
    private let stats: StatsService
    private let store: WrappedPreferences
    private let clientProvider: @Sendable () async throws -> any PlaylistSyncClient
    /// Only set by the production initializer; needed to upload the cover image.
    private let server: (any ServerServiceProtocol)?

    /// App initializer: clients come from `serverService`, which is also used for covers.
    init(serverService: any ServerServiceProtocol, statsService: StatsService, preferences: WrappedPreferences = WrappedPreferences()) {
        server = serverService
        clientProvider = { try await serverService.makeSwiftSonicClient() }
        stats = statsService
        store = preferences
    }

    /// Test initializer: clients come from `clientFactory` and no cover is uploaded.
    init(clientFactory: @escaping @Sendable () async throws -> any PlaylistSyncClient, statsService: StatsService, preferences: WrappedPreferences) {
        server = nil
        clientProvider = clientFactory
        stats = statsService
        store = preferences
    }

    // MARK: - Public API

    /// Refreshes this year's Wrapped playlist with the 100 tracks listened to most so far.
    ///
    /// Once a month has been synced, further calls in that month return `.upToDate`
    /// without contacting the server.
    func runYearlyPlaylistSyncIfNeeded(serverId: String, calendar: Calendar, currentDate: Date = Date()) async -> SyncResult {
        let syncYear = calendar.component(.year, from: currentDate)
        let thisMonth = YearMonth(year: syncYear, month: calendar.component(.month, from: currentDate))

        if let synced = store.lastUpdatedMonth(serverId: serverId), synced >= thisMonth {
            Logger.wrapped.debug("[WRAPPED-SYNC] up-to-date last=\(synced, privacy: .public) current=\(thisMonth, privacy: .public)")
            return SyncResult.upToDate
        }

        Logger.wrapped.debug("[WRAPPED-SYNC] start year=\(syncYear, privacy: .public) serverId=\(serverId, privacy: .public)")
        let topTracks = await stats.topTracks(forPeriod: .year(syncYear), serverId: serverId, limit: 100, calendar: calendar)
        Logger.wrapped.debug("[WRAPPED-SYNC] top tracks count=\(topTracks.count, privacy: .public)")

        guard !topTracks.isEmpty else {
            store.setLastUpdatedMonth(thisMonth, serverId: serverId)
            Logger.wrapped.debug("[WRAPPED-SYNC] no data for year=\(syncYear, privacy: .public) — skipped")
            return SyncResult.skippedNoData
        }

        // Each server step names itself so a failure can be reported against it.
        var stage = "client init"
        let playlistID: String
        do {
            let client = try await clientProvider()
            stage = "getOrCreatePlaylist"
            playlistID = try await resolvePlaylistID(year: syncYear, serverId: serverId, client: client)
            stage = "replace playlist"
            try await overwriteTracks(ofPlaylist: playlistID, with: topTracks.map(\.trackId), using: client)
        } catch let stageError {
            Logger.wrapped.error("[WRAPPED-SYNC] \(stage, privacy: .public) failed: \(stageError.logSummary, privacy: .public)")
            return SyncResult.serverError(stageError.localizedDescription)
        }

        await attachCover(year: syncYear, playlistID: playlistID)

        store.setLastUpdatedMonth(thisMonth, serverId: serverId)
        store.setLastWrappedYear(syncYear, serverId: serverId)
        Logger.wrapped.info("[WRAPPED-SYNC] updated year=\(syncYear, privacy: .public) tracks=\(topTracks.count, privacy: .public) playlist=\(playlistID, privacy: .public)")
        return .updated(tracksCount: topTracks.count)
    }

    /// The server playlist id remembered for `year`, or `nil` before any sync created it.
    func playlistId(year: Int, serverId: String) -> String? {
        store.playlistId(year: year, serverId: serverId)
    }

    /// When the calendar year moved past the recorded one, forgets the monthly marker so
    /// the next sync starts fresh for the new year, and records the new year. Otherwise
    /// nothing changes.
    func handleYearTransitionIfNeeded(serverId: String, calendar: Calendar, currentDate: Date = Date()) async {
        let newYear = calendar.component(.year, from: currentDate)
        if let recorded = store.lastWrappedYear(serverId: serverId), recorded >= newYear { return }
        store.clearLastUpdatedMonth(serverId: serverId)
        store.setLastWrappedYear(newYear, serverId: serverId)
        Logger.wrapped.info("Year marker → \(newYear, privacy: .public) (serverId=\(serverId, privacy: .public))")
    }

    // MARK: - Server steps

    /// Sets the playlist's complete song list in one request: `createPlaylist` with an
    /// existing id replaces the contents, so the current list never has to be fetched.
    private func overwriteTracks(ofPlaylist id: String, with songIDs: [String], using client: any PlaylistSyncClient) async throws {
        _ = try await client.createPlaylist(name: nil, playlistId: id, songIds: songIDs)
        Logger.wrapped.debug("[WRAPPED-SYNC] replaced playlist=\(id, privacy: .public) with \(songIDs.count, privacy: .public) tracks")
    }

    /// Id of this year's playlist: the remembered one, else an existing playlist with the
    /// expected name, else a newly created empty one. Found or created ids are remembered.
    private func resolvePlaylistID(year: Int, serverId: String, client: any PlaylistSyncClient) async throws -> String {
        if let remembered = store.playlistId(year: year, serverId: serverId) { return remembered }

        let title = "Luma Wrapped \(year)"
        let onServer = try await client.getPlaylists(username: nil)
        if let existing = onServer.first(where: { $0.name == title }) {
            store.setPlaylistId(existing.id, year: year, serverId: serverId)
            Logger.wrapped.info("Found '\(title, privacy: .private)' id=\(existing.id, privacy: .public)")
            return existing.id
        }

        let fresh = try await client.createPlaylist(name: title, playlistId: nil, songIds: [])
        store.setPlaylistId(fresh.id, year: year, serverId: serverId)
        Logger.wrapped.info("Created '\(title, privacy: .private)' id=\(fresh.id, privacy: .public) (serverId=\(serverId, privacy: .public))")
        return fresh.id
    }

    // MARK: - Cover art

    /// Renders the year's cover and attaches it to the playlist. Jellyfin accounts signed
    /// in without a password go through Jellyfin's API, everything else through
    /// Navidrome's native API. Failures are logged and otherwise ignored.
    private func attachCover(year coverYear: Int, playlistID: String) async {
        guard let server else { return }
        let account = await MainActor.run { server.state.activeServer }
        guard let account, let baseURL = URL(string: account.baseURL) else { return }

        let cover = await MainActor.run { WrappedCoverRenderer.generateCoverData(year: coverYear) }
        guard let cover else {
            Logger.wrapped.warning("[WRAPPED] Cover generation failed for \(coverYear, privacy: .public)")
            return
        }

        do {
            let credentials = try await server.activeCredentials()
            let sentToJellyfin = try await JellyfinPlaylistArtwork.uploadIfPasswordless(
                credentials: credentials, baseURL: baseURL, playlistID: playlistID, data: cover
            )
            if sentToJellyfin { return }
            let navidrome = NavidromeNativeAPI(transport: CustomHeadersTransport(headers: credentials.customHeaders))
            let token = try await navidrome.authenticate(baseURL: baseURL, username: account.username, password: credentials.password)
            try await navidrome.uploadPlaylistCover(
                baseURL: baseURL, token: token, playlistId: playlistID, imageData: cover, mimeType: "image/jpeg"
            )
            Logger.wrapped.info("[WRAPPED] Cover uploaded for \(coverYear, privacy: .public) playlist")
        } catch let uploadError {
            Logger.wrapped.warning("[WRAPPED] Cover upload failed — \(uploadError.logSummary, privacy: .public)")
        }
    }
}
