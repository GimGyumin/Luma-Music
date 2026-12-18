// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import CryptoKit
import SwiftData
import SwiftSonic
import OSLog
import Synchronization

extension DownloadService {
    func performAlbumDownload(_ album: AlbumID3, serverId: UUID, generation: UInt64) async throws {
        guard let albumSongs = album.song else { return }
        let batchID = activity.beginAlbum(album.id, server: serverId, pending: Set(albumSongs.map(\.id)))
        defer { activity.endAlbum(album.id, server: serverId, attempt: batchID) }
        let trackCount = albumSongs.count
        let normalizedAlbumCoverArtID: String? = {
            guard let trimmed = album.coverArt?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty else { return nil }
            return trimmed
        }()
        let succeeded = try await DownloadBatchRunner.run(albumSongs, shouldContinue: {
            await self.downloadGenerationIsCurrent(generation)
        }) { song in
            defer { self.activity.dequeue(song.id, from: album.id, server: serverId, attempt: batchID) }
            do {
                try await self.downloadAudio(song: song, serverId: serverId,
                    albumCoverArtID: normalizedAlbumCoverArtID, generation: generation)
                return true
            } catch { return false }
        }
        try checkDownloadGeneration(generation)

        var savedCoverPath: String?
        let coverArtIDs = Self.albumCoverArtIDs(
            albumCoverArtID: normalizedAlbumCoverArtID,
            songCoverArtIDs: albumSongs.map(\.coverArt)
        )
        for coverID in coverArtIDs {
            try checkDownloadGeneration(generation)
            do {
                try await fetchOriginalCover(id: coverID, serverId: serverId)
                if coverID == normalizedAlbumCoverArtID { savedCoverPath = Self.coverStorageName(for: OriginalArtwork.storageID(coverID), serverId: serverId) }
            } catch let coverError {
                Logger.download.error("Cover art download failed for album '\(album.id, privacy: .public)' (coverArtId: \(coverID, privacy: .public)): \(coverError.logSummary, privacy: .public)")
            }
        }

        try checkDownloadGeneration(generation)
        let savedAlbumID = album.id
        let savedSongIDs = albumSongs.map(\.id)
        let coverPath = savedCoverPath

        await MainActor.run {
            guard !Task.isCancelled, serverService.state.activeServer?.id == serverId,
                  !serverService.state.isSigningOut else { return }
            let context = ModelContext(modelContainer)
            let wantedServer = serverId
            let match = (try? context.fetch(FetchDescriptor<DownloadedAlbum>(predicate: #Predicate {
                $0.albumId == savedAlbumID && $0.serverId == wantedServer
            })))?.first

            if let match {
                match.tracksCount = succeeded
                match.songIds = savedSongIDs
                match.totalTracksCount = trackCount
                match.downloadedAt = Date()
                if let coverPath { match.localCoverArtPath = coverPath }
            } else {
                context.insert(DownloadedAlbum(
                    albumId: savedAlbumID,
                    serverId: serverId,
                    name: album.name,
                    artist: album.artist,
                    tracksCount: succeeded,
                    totalTracksCount: trackCount,
                    coverArtId: album.coverArt,
                    localCoverArtPath: coverPath,
                    songIds: savedSongIDs
                ))
            }
            do {
                try context.save()
            } catch let saveError {
                Logger.download.debug("DownloadService: album record save failed — \(saveError)")
            }
        }
        try checkDownloadGeneration(generation)
        Logger.download.info("Album '\(album.id, privacy: .public)': \(succeeded)/\(trackCount) tracks downloaded.")
        await announceBatchOutcome(named: album.name, succeeded: succeeded, total: trackCount)
    }

    /// Success toast only for a complete batch, error toast only when nothing landed.
    private func announceBatchOutcome(named name: String, succeeded: Int, total: Int) async {
        guard total > 0 else { return }
        if succeeded == total {
            let template = String(localized: "Downloaded “%@”.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            await toastService.showSuccess(String(format: template, name))
        } else if succeeded == 0 {
            await toastService.showError(UserFacingError.downloadFailed.displayMessage)
        }
    }

    func performPlaylistDownload(_ playlist: PlaylistWithSongs, serverId: UUID, generation: UInt64) async throws {
        let playlistSongs = playlist.entry ?? []
        _ = try await downloadSongs(playlistSongs, serverId: serverId, generation: generation)
        try checkDownloadGeneration(generation)
        let onDisk = await downloadedSongIds(serverId: serverId)
        let finishedIDs = playlistSongs.map(\.id).filter { onDisk.contains($0) }

        var savedCoverPath: String?
        if let coverID = playlist.coverArt {
            do {
                try await fetchOriginalCover(id: coverID, serverId: serverId)
                savedCoverPath = Self.coverStorageName(for: OriginalArtwork.storageID(coverID), serverId: serverId)
            } catch let coverError {
                Logger.download.error("Cover art download failed for playlist '\(playlist.id, privacy: .public)' (coverArtId: \(coverID, privacy: .public)): \(coverError.logSummary, privacy: .public)")
            }
        }

        try checkDownloadGeneration(generation)
        let savedPlaylistID = playlist.id
        let finishedCount = finishedIDs.count
        let trackCount = playlistSongs.count
        let coverPath = savedCoverPath

        await MainActor.run {
            guard !Task.isCancelled, serverService.state.activeServer?.id == serverId,
                  !serverService.state.isSigningOut else { return }
            let context = ModelContext(modelContainer)
            let wantedServer = serverId
            let match = (try? context.fetch(FetchDescriptor<DownloadedPlaylist>(predicate: #Predicate {
                $0.playlistId == savedPlaylistID && $0.serverId == wantedServer
            })))?.first

            if let match {
                match.tracksCount = finishedCount
                match.totalTracksCount = trackCount
                match.downloadedAt = Date()
                match.songIds = finishedIDs
                if let coverPath { match.localCoverArtPath = coverPath }
            } else {
                context.insert(DownloadedPlaylist(
                    playlistId: savedPlaylistID,
                    serverId: serverId,
                    name: playlist.name,
                    comment: playlist.comment,
                    tracksCount: finishedCount,
                    totalTracksCount: trackCount,
                    coverArtId: playlist.coverArt,
                    localCoverArtPath: coverPath,
                    songIds: finishedIDs
                ))
            }
            do {
                try context.save()
            } catch let saveError {
                Logger.download.debug("DownloadService: playlist record save failed — \(saveError)")
            }
        }
        try checkDownloadGeneration(generation)
        Logger.download.info("Playlist '\(savedPlaylistID, privacy: .public)': \(finishedCount)/\(trackCount) tracks downloaded.")
        await announceBatchOutcome(named: playlist.name, succeeded: finishedCount, total: trackCount)
    }

    func downloadSongs(_ songs: [Song], serverId: UUID, generation: UInt64) async throws -> Int {
        try checkDownloadGeneration(generation)
        return try await DownloadBatchRunner.run(songs, shouldContinue: {
            await self.downloadGenerationIsCurrent(generation)
        }) { song in
            do {
                try await self.checkDownloadGeneration(generation)
                try await self.download(song: song, serverId: serverId, formatOverride: nil)
                return true
            } catch { return false }
        }
    }

    func runBatch(key: String, playlist: Bool, operation: @escaping @Sendable () async throws -> Void) async throws {
        if let existing = playlist ? playlistBatchTasks[key] : albumBatchTasks[key], !existing.task.isCancelled {
            try await existing.task.value
            if Task.isCancelled { throw CancellationError() }
            return
        }
        let batchID = UUID()
        let task = Task {
            defer {
                if playlist {
                    if self.playlistBatchTasks[key]?.id == batchID { self.playlistBatchTasks[key] = nil }
                } else if self.albumBatchTasks[key]?.id == batchID { self.albumBatchTasks[key] = nil }
            }
            if Task.isCancelled { throw CancellationError() }
            try await operation()
        }
        let flight = Flight(id: batchID, task: task)
        if playlist { playlistBatchTasks[key] = flight } else { albumBatchTasks[key] = flight }
        try await awaitOwnedDownload(task)
    }

    /// Returns one stable request per artwork identity, preserving album-first ordering. A track
    /// whose cover equals the album cover adds no work; only genuinely different track covers do.
    nonisolated static func albumCoverArtIDs(albumCoverArtID: String?, songCoverArtIDs: [String?]) -> [String] {
        ArtworkIdentity.distinct(([albumCoverArtID] + songCoverArtIDs).compactMap { $0 })
    }
}
