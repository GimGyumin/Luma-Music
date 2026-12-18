// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import SwiftSonic
import OSLog

/// Server playlists for the active account, with small in-memory caches that are
/// updated optimistically and rolled back when the server rejects a change.
actor PlaylistService: PlaylistServiceProtocol {
    private let servers: any ServerServiceProtocol
    private let store: ModelContainer
    private let downloads: DownloadService

    private var sessionClient: SwiftSonicClient?
    private var sessionServerID: UUID?
    private var sessionIdentity: ServerRequestIdentity?
    /// Bumped by every change that can make an in-flight read or rollback stale.
    private var epoch: UInt64 = 0

    private var cachedList: [Playlist]?
    private var cachedDetails: [String: PlaylistWithSongs] = [:]

    init(serverService: any ServerServiceProtocol, modelContainer: ModelContainer, downloadService: DownloadService) {
        servers = serverService
        store = modelContainer
        downloads = downloadService
    }

    // MARK: - Client

    private func activeClient() async throws -> (SwiftSonicClient, ServerRequestIdentity) {
        let activeID = await MainActor.run(body: { servers.state.activeServer?.id })
        guard let activeID else { throw LumaError.serverNotConfigured }
        let identity = try await MainActor.run { try servers.state.requestIdentity(for: activeID) }
        if let reusable = sessionClient, sessionIdentity == identity { return (reusable, identity) }

        let made = try await servers.makeSwiftSonicClient()
        try await requireIdentity(identity)
        // A different account or new credentials: nothing cached so far applies any more.
        bumpEpoch()
        dropCaches()
        sessionClient = made
        sessionServerID = identity.serverID
        sessionIdentity = identity
        return (made, identity)
    }

    func invalidateClientCache() async {
        bumpEpoch()
        sessionClient = nil
        sessionIdentity = nil
        sessionServerID = nil
        dropCaches()
    }

    private func bumpEpoch() {
        epoch &+= 1
    }

    private func dropCaches() {
        cachedList = nil
        cachedDetails = [:]
    }

    // MARK: - Read

    func listPlaylists() async throws -> [Playlist] {
        let (api, identity) = try await activeClient()
        let startedAt = epoch
        if let hit = cachedList { return hit }
        let serverPlaylists = try await api.getPlaylists()
        try await ensureFresh(identity, since: startedAt)
        cachedList = serverPlaylists
        return serverPlaylists
    }

    /// Opened playlists kept their full song arrays for the life of the app.
    /// They are refetched on demand, so a memory warning can drop them.
    func trimCaches() {
        cachedDetails.removeAll()
    }

    func getPlaylist(id: String) async throws -> PlaylistWithSongs {
        let (api, identity) = try await activeClient()
        let startedAt = epoch
        if let hit = cachedDetails[id] { return hit }
        let loaded = try await api.getPlaylist(id: id)
        try await ensureFresh(identity, since: startedAt)
        // Keep at most a couple dozen opened playlists; start over rather than track recency.
        if cachedDetails.count >= 24 { cachedDetails.removeAll(keepingCapacity: true) }
        cachedDetails[id] = loaded
        return loaded
    }

    // MARK: - Create / Delete

    @discardableResult
    func createPlaylist(name: String, description: String?) async throws -> PlaylistWithSongs {
        let (api, identity) = try await activeClient()
        bumpEpoch()
        let created = try await api.createPlaylist(name: name)
        try await requireIdentity(identity)
        if let note = description, !note.isEmpty {
            try await api.updatePlaylist(id: created.id, comment: note)
            try await requireIdentity(identity)
        }
        bumpEpoch()
        cachedList = nil
        cachedDetails[created.id] = description.map { revised(created, comment: $0) } ?? created
        await publishMetadataChange(identity)
        return created
    }

    func deletePlaylist(id: String, purgeDownloads: Bool) async throws {
        let (api, identity) = try await activeClient()
        bumpEpoch()
        let startedAt = epoch
        let listBefore = cachedList
        let detailBefore = cachedDetails[id]
        cachedList?.removeAll { $0.id == id }
        cachedDetails[id] = nil
        do {
            try await api.deletePlaylist(id: id)
            try await requireIdentity(identity)
        } catch let failure where Self.isMissingOnServer(failure) {
            // Already gone on the server: treat as deleted, as long as the account is unchanged.
            try await requireIdentity(identity)
        } catch {
            if startedAt == epoch, await isStillCurrent(identity) {
                cachedList = listBefore
                cachedDetails[id] = detailBefore
            }
            throw error
        }
        bumpEpoch()
        cachedList = nil
        cachedDetails[id] = nil
        if purgeDownloads {
            // The original account owns every local side effect, including after an await.
            let owner = identity.serverID
            try await downloads.remove(playlistId: id, serverId: owner)
            await MainActor.run {
                PlaylistCoverStore(modelContainer: store).remove(playlistId: id, serverId: owner)
            }
        }
        await publishMetadataChange(identity)
    }

    /// Strictly a "not found" server response (Subsonic error code 70 or HTTP 404) — makes deletePlaylist
    /// idempotent for an already-removed playlist. Deliberately NOT a broad catch.
    private nonisolated static func isMissingOnServer(_ error: Error) -> Bool {
        switch error as? SwiftSonicError {
        case .api(let failure)?:
            return failure.code == .notFound
        case .httpError(let status, _, _)?:
            return status == 404
        default:
            return false
        }
    }

    // MARK: - Metadata updates

    func renamePlaylist(id: String, newName: String) async throws {
        let (api, identity) = try await activeClient()
        try await applyOptimistically(to: id, identity: identity, localEdit: {
            if let index = cachedList?.firstIndex(where: { $0.id == id }), let old = cachedList?[index] {
                cachedList?[index] = revised(old, name: newName)
            }
            if let old = cachedDetails[id] {
                cachedDetails[id] = revised(old, name: newName)
            }
        }, request: {
            try await api.updatePlaylist(id: id, name: newName)
        })
        Logger.playlist.info("Renamed playlist id=\(id, privacy: .public) to '\(newName, privacy: .private)'")
        await publishMetadataChange(identity)
    }

    func updateDescription(id: String, description: String) async throws {
        let (api, identity) = try await activeClient()
        try await applyOptimistically(to: id, identity: identity, restoringList: false, localEdit: {
            if let old = cachedDetails[id] {
                cachedDetails[id] = revised(old, comment: description)
            }
        }, request: {
            try await api.updatePlaylist(id: id, comment: description)
        })
        Logger.playlist.info("Updated description for playlist id=\(id, privacy: .public)")
        await publishMetadataChange(identity)
    }

    func updateVisibility(id: String, isPublic: Bool) async throws {
        let (api, identity) = try await activeClient()
        try await applyOptimistically(to: id, identity: identity, localEdit: {
            if let index = cachedList?.firstIndex(where: { $0.id == id }), let old = cachedList?[index] {
                cachedList?[index] = revised(old, isPublic: isPublic)
            }
            if let old = cachedDetails[id] {
                cachedDetails[id] = revised(old, isPublic: isPublic)
            }
        }, request: {
            try await api.updatePlaylist(id: id, isPublic: isPublic)
        })
        Logger.playlist.info("Updated visibility for playlist id=\(id, privacy: .public) public=\(isPublic, privacy: .public)")
        await publishMetadataChange(identity)
    }

    /// Shows an edit in the caches before the server confirms it.
    ///
    /// `localEdit` runs at once; `request` then performs the server call. On failure the
    /// previous cache entries come back, but only while no newer change has happened and
    /// the account is still the same one. The error is always rethrown.
    private func applyOptimistically(
        to playlistId: String,
        identity: ServerRequestIdentity,
        restoringList: Bool = true,
        localEdit: () -> Void,
        request: () async throws -> Void
    ) async throws {
        bumpEpoch()
        let startedAt = epoch
        let listBefore = cachedList
        let detailBefore = cachedDetails[playlistId]
        localEdit()
        do {
            try await request()
            try await requireIdentity(identity)
            bumpEpoch()
        } catch {
            if startedAt == epoch, await isStillCurrent(identity) {
                if restoringList { cachedList = listBefore }
                cachedDetails[playlistId] = detailBefore
            }
            throw error
        }
    }

    // MARK: - Track mutations

    func addTracks(playlistId: String, songs: [Song]) async throws {
        let (api, identity) = try await activeClient()
        let serverID = identity.serverID
        let addedSeconds = songs.reduce(0) { total, song in total + (song.duration ?? 0) }
        try await applyOptimistically(to: playlistId, identity: identity, localEdit: {
            if let old = cachedDetails[playlistId] {
                cachedDetails[playlistId] = revised(old, songCountDelta: songs.count, durationDelta: addedSeconds,
                                                    entry: (old.entry ?? []) + songs)
            }
            if let index = cachedList?.firstIndex(where: { $0.id == playlistId }), let old = cachedList?[index] {
                cachedList?[index] = revised(old, songCountDelta: songs.count, durationDelta: addedSeconds)
            }
        }, request: {
            try await api.updatePlaylist(id: playlistId, songIdsToAdd: songs.map(\.id))
        })
        Logger.playlist.info("Added \(songs.count, privacy: .public) track(s) to playlist id=\(playlistId, privacy: .public)")
        await syncDownloadedPlaylistAfterAdd(playlistId: playlistId, serverID: serverID, addedSongs: songs)
        await publishMetadataChange(identity)
    }

    func removeTracks(playlistId: String, indices: [Int]) async throws {
        let (api, identity) = try await activeClient()
        let serverID = identity.serverID
        let current = try await getPlaylist(id: playlistId)
        try await requireIdentity(identity)
        let tracks = current.entry ?? []
        let doomed = Set(indices)
        guard doomed.allSatisfy({ tracks.indices.contains($0) }) else { throw URLError(.badURL) }
        let kept = tracks.enumerated().compactMap { pair -> Song? in
            doomed.contains(pair.offset) ? nil : pair.element
        }
        bumpEpoch()
        try await api.updatePlaylist(id: playlistId, songIndexesToRemove: doomed.sorted())
        try await requireIdentity(identity)
        bumpEpoch()
        let removedSeconds = doomed.reduce(0) { total, index in total + (tracks[index].duration ?? 0) }
        cachedDetails[playlistId] = revised(current, songCountDelta: -doomed.count,
                                            durationDelta: -removedSeconds, entry: kept)
        cachedList = nil
        await syncDownloadedPlaylistOrder(playlistId: playlistId, serverID: serverID, orderedIDs: kept.map(\.id))
        await publishMetadataChange(identity)
    }

    func reorderTracks(playlistId: String, orderedSongIds: [String]) async throws {
        let (api, identity) = try await activeClient()
        let serverID = identity.serverID
        bumpEpoch()
        try await api.createPlaylist(playlistId: playlistId, songIds: orderedSongIds)
        try await requireIdentity(identity)
        bumpEpoch()
        if let cached = cachedDetails[playlistId], let tracks = cached.entry {
            // First occurrence wins when the same song appears more than once.
            var bySongID: [String: Song] = [:]
            for track in tracks where bySongID[track.id] == nil {
                bySongID[track.id] = track
            }
            cachedDetails[playlistId] = revised(cached, entry: orderedSongIds.compactMap { bySongID[$0] })
        }
        await syncDownloadedPlaylistOrder(playlistId: playlistId, serverID: serverID, orderedIDs: orderedSongIds)
        await publishMetadataChange(identity)
    }

    private func publishMetadataChange(_ identity: ServerRequestIdentity) async {
        cachedList = nil
        let changedServer = identity.serverID
        await MainActor.run {
            guard servers.state.requestIsCurrent(identity) else { return }
            NotificationCenter.default.post(name: .lumaPlaylistMetadataChanged, object: nil,
                                            userInfo: ["serverID": changedServer])
        }
    }

    private func isStillCurrent(_ identity: ServerRequestIdentity) async -> Bool {
        await MainActor.run(body: { servers.state.requestIsCurrent(identity) })
    }

    private func requireIdentity(_ identity: ServerRequestIdentity) async throws {
        if Task.isCancelled { throw CancellationError() }
        let stillCurrent = await isStillCurrent(identity)
        guard stillCurrent else { throw CancellationError() }
    }

    /// Like `requireIdentity`, and also fails when the caches changed since `startedAt`.
    private func ensureFresh(_ identity: ServerRequestIdentity, since startedAt: UInt64) async throws {
        try await requireIdentity(identity)
        guard startedAt == epoch else { throw CancellationError() }
    }

    // MARK: - Offline sync

    /// The downloaded copy of `playlistId` on `serverID`, if there is one.
    @MainActor
    private static func downloadedRecord(_ playlistId: String, serverID: UUID,
                                         in context: ModelContext) -> DownloadedPlaylist? {
        let request = FetchDescriptor<DownloadedPlaylist>(predicate: #Predicate { record in
            record.playlistId == playlistId && record.serverId == serverID
        })
        return (try? context.fetch(request))?.first
    }

    private func syncDownloadedPlaylistAfterAdd(playlistId: String, serverID: UUID, addedSongs: [Song]) async {
        let generation = await downloads.currentDownloadGeneration()
        let recordChanged = await MainActor.run { () -> Bool in
            guard servers.state.activeServer?.id == serverID, !Task.isCancelled else { return false }
            let context = store.mainContext
            guard let record = Self.downloadedRecord(playlistId, serverID: serverID, in: context) else { return false }
            record.songIds += addedSongs.map(\.id)
            record.totalTracksCount += addedSongs.count
            return (try? context.save()) != nil
        }
        guard recordChanged else { return }
        Task { [weak self] in await self?.downloadSongsBounded(addedSongs, serverId: serverID, generation: generation) }
    }

    private func syncDownloadedPlaylistOrder(playlistId: String, serverID: UUID, orderedIDs: [String]) async {
        await MainActor.run {
            guard servers.state.activeServer?.id == serverID, !Task.isCancelled else { return }
            let context = store.mainContext
            guard let record = Self.downloadedRecord(playlistId, serverID: serverID, in: context) else { return }
            // Server indices identify occurrences. Preserve surviving duplicates and their order.
            let stillDownloaded = Set(record.songIds)
            record.songIds = orderedIDs.filter { stillDownloaded.contains($0) }
            record.tracksCount = min(record.tracksCount, record.songIds.count)
            record.totalTracksCount = orderedIDs.count
            _ = try? context.save()
        }
    }

    func retryMissingPlaylistDownloads() async {
        let generation = await downloads.currentDownloadGeneration()
        // Only the active server can provide authoritative playlist contents. Querying records
        // from other servers through the active client wasted requests and could never pass the
        // DownloadService server-identity guard.
        guard let serverID = await MainActor.run(body: {
            servers.state.activeServer?.id
        }) else { return }

        let pending = await MainActor.run { () -> [(playlistId: String, songIds: [String])] in
            let request = FetchDescriptor<DownloadedPlaylist>(predicate: #Predicate { $0.serverId == serverID })
            let rows = (try? store.mainContext.fetch(request)) ?? []
            return rows.filter { !$0.songIds.isEmpty }.map { (playlistId: $0.playlistId, songIds: $0.songIds) }
        }
        if pending.isEmpty { return }

        // Every record is scoped to one server, so a single SwiftData lookup is enough.
        let alreadyLocal = await downloads.downloadedSongIds(serverId: serverID)
        var queued = Set<String>()
        var batch: [Song] = []

        for entry in pending {
            let missing = entry.songIds.filter { !alreadyLocal.contains($0) }
            if missing.isEmpty { continue }
            let playlistID = entry.playlistId
            Logger.playlist.info("Retrying \(missing.count, privacy: .public) missing track(s) for playlist '\(playlistID, privacy: .public)'")

            guard let (api, identity) = try? await activeClient(), identity.serverID == serverID else { return }
            guard let remote = try? await api.getPlaylist(id: playlistID),
                  (try? await requireIdentity(identity)) != nil else {
                Logger.playlist.warning("Failed to fetch playlist '\(playlistID, privacy: .public)' for retry — skipping.")
                continue
            }

            let wanted = Set(missing)
            for song in remote.entry ?? [] where wanted.contains(song.id) && queued.insert(song.id).inserted {
                batch.append(song)
            }
        }

        if batch.isEmpty { return }
        await downloadSongsBounded(batch, serverId: serverID, generation: generation)
    }

    /// Bounds repair/add downloads so large playlists do not create one URLSession task per song
    /// at once. DownloadService still coalesces duplicate track requests across other callers.
    private func downloadSongsBounded(_ songs: [Song], serverId: UUID, generation: UInt64) async {
        _ = try? await downloads.downloadSongs(songs, serverId: serverId, generation: generation)
    }

    // MARK: - Copy helpers

    /// `source` with the given fields replaced; counts and durations never go below zero.
    private func revised(_ source: Playlist, name: String? = nil, comment: String? = nil, isPublic: Bool? = nil,
                         songCountDelta: Int = 0, durationDelta: Int = 0) -> Playlist {
        Playlist(id: source.id, name: name ?? source.name,
                 songCount: max(0, source.songCount + songCountDelta),
                 duration: max(0, source.duration + durationDelta),
                 comment: comment ?? source.comment, owner: source.owner,
                 isPublic: isPublic ?? source.isPublic,
                 created: source.created, changed: source.changed, coverArt: source.coverArt)
    }

    /// Same as the `Playlist` overload, plus an optional replacement song list.
    private func revised(_ source: PlaylistWithSongs, name: String? = nil, comment: String? = nil,
                         isPublic: Bool? = nil, songCountDelta: Int = 0, durationDelta: Int = 0,
                         entry: [Song]? = nil) -> PlaylistWithSongs {
        PlaylistWithSongs(id: source.id, name: name ?? source.name,
                          songCount: max(0, source.songCount + songCountDelta),
                          duration: max(0, source.duration + durationDelta),
                          comment: comment ?? source.comment, owner: source.owner,
                          isPublic: isPublic ?? source.isPublic,
                          created: source.created, changed: source.changed, coverArt: source.coverArt,
                          entry: entry ?? source.entry)
    }
}
