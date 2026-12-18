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
    func isDownloading(songId: String, serverId: UUID) async -> Bool {
        audioFlights.keys.contains(downloadKey(songId: songId, serverId: serverId))
    }

    func isDownloadingAlbum(_ albumId: String) async -> Bool {
        guard let sid = await MainActor.run(body: { serverService.state.activeServer?.id }) else { return false }
        return albumBatchTasks[downloadKey(songId: albumId, serverId: sid)] != nil
    }

    func isDownloadingPlaylist(_ playlistId: String) async -> Bool {
        guard let sid = await MainActor.run(body: { serverService.state.activeServer?.id }) else { return false }
        return playlistBatchTasks[downloadKey(songId: playlistId, serverId: sid)] != nil
    }

    func cancelAlbumDownload(albumId: String, serverId: UUID) async {
        let key = downloadKey(songId: albumId, serverId: serverId)
        let flight = albumBatchTasks.removeValue(forKey: key)
        flight?.task.cancel()
        _ = await flight?.task.result
    }

    func cancelPlaylistDownload(playlistId: String, serverId: UUID) async {
        let key = downloadKey(songId: playlistId, serverId: serverId)
        let flight = playlistBatchTasks.removeValue(forKey: key)
        flight?.task.cancel()
        _ = await flight?.task.result
    }

    // MARK: - Cancel

    func cancelAllDownloads() async {
        if let cancellationTask { await cancellationTask.value; return }
        downloadGeneration &+= 1
        let tasks = Array(audioFlights.values) + Array(albumBatchTasks.values) + Array(playlistBatchTasks.values)
        let covers = Array(inFlightCoverTasks.values)
        for flight in tasks { flight.task.cancel() }
        for task in covers { task.cancel() }
        let cancellation = Task {
            for flight in tasks { _ = await flight.task.result }
            for task in covers { _ = await task.result }
            await self.backgroundDownloads.cancelAll()
            self.journal.removeAll()
            self.progressFeed?.yield([])
        }
        cancellationTask = cancellation
        await cancellation.value
        cancellationTask = nil
    }

    /// Keep submissions fenced until both transfer draining and local cleanup finish.
    func removeAllDownloads() async {
        defer { Task { @MainActor in NotificationCenter.default.post(name: .lumaOfflineMetadataChanged, object: nil) } }
        if let cache = cacheService as? CacheService { await cache.prepareUnifiedAudio() }
        if let storageRemovalTask { await storageRemovalTask.value; return }
        let task = Task {
            await self.cancelAllDownloads()
            self.clearDownloadedStore()
            if let cache = self.cacheService as? CacheService { await cache.enforceAutomaticLimit() }
        }
        storageRemovalTask = task
        await task.value
        storageRemovalTask = nil
    }

    private func clearDownloadedStore() {
        ManagedAudioStore.shared.withLock {
            do {
                if !usesUnifiedAudio, FileManager.default.fileExists(atPath: downloadsDirectory.path) {
                    try FileManager.default.removeItem(at: downloadsDirectory)
                }
                try FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
                let context = ModelContext(modelContainer)
                if usesUnifiedAudio {
                    for asset in try context.fetch(FetchDescriptor<CachedTrack>()) { asset.isPinned = false }
                }
                try context.delete(model: DownloadedTrack.self)
                try context.delete(model: DownloadedAlbum.self)
                try context.delete(model: DownloadedPlaylist.self)
                try context.save()
            } catch {
                // Retain metadata if cleanup fails; file availability checks hide invalid rows.
                Logger.download.error("Could not clear offline downloads: \(error.localizedDescription)")
            }
        }
    }

    func cancelDownload(songId: String, serverId: UUID) async {
        journal.remove(songID: songId, serverID: serverId)
        let flightKey = downloadKey(songId: songId, serverId: serverId)
        audioFlights.removeValue(forKey: flightKey)?.task.cancel()
        backgroundDownloads.cancel(clientKey: flightKey)
    }

    func downloadGenerationIsCurrent(_ generation: UInt64) -> Bool {
        !Task.isCancelled && generation == downloadGeneration && cancellationTask == nil && storageRemovalTask == nil
    }

    func checkDownloadGeneration(_ generation: UInt64) throws {
        guard downloadGenerationIsCurrent(generation) else { throw CancellationError() }
    }

    /// Automatic playback work and an explicit user download can share the same
    /// transfer. Cancelling one caller must not cancel the other's download.
    func awaitSharedDownload(_ flight: Flight, key: String, consumer: UUID) async throws {
        defer { releaseDownloadConsumer(key: key, id: flight.id, consumer: consumer) }
        try await withTaskCancellationHandler {
            try await flight.task.value
            if Task.isCancelled { throw CancellationError() }
        } onCancel: {
            Task { await self.releaseDownloadConsumer(key: key, id: flight.id, consumer: consumer) }
        }
    }

    private func releaseDownloadConsumer(key: String, id: UUID, consumer: UUID) {
        guard var flight = audioFlights[key], flight.id == id,
              flight.consumers.remove(consumer) != nil else { return }
        audioFlights[key] = flight
        if flight.consumers.isEmpty { flight.task.cancel() }
    }

    func awaitOwnedDownload(_ owned: Task<Void, Error>) async throws {
        try await withTaskCancellationHandler {
            try await owned.value
            if Task.isCancelled { throw CancellationError() }
        } onCancel: { owned.cancel() }
    }
}
