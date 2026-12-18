// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import Foundation
import OSLog
import SwiftData

private nonisolated enum DownloadRemovalTarget {
    case song(String)
    case album(String)
    case playlist(String)
}

extension DownloadService {
    func removeUnreferencedAudio(_ path: String) {
        ManagedAudioStore.shared.withLock {
            let url = downloadsDirectory.appendingPathComponent(path)
            guard !ManagedAudioStore.shared.isLeased(url) else { return }
            do {
                let context = ModelContext(modelContainer)
                var pins = FetchDescriptor<DownloadedTrack>(predicate: #Predicate { $0.filePath == path })
                pins.fetchLimit = 1
                guard try context.fetch(pins).isEmpty else { return }
                if usesUnifiedAudio {
                    var assets = FetchDescriptor<CachedTrack>(predicate: #Predicate { $0.filePath == path })
                    assets.fetchLimit = 1
                    guard try context.fetch(assets).isEmpty else { return }
                }
                try FileManager.default.removeItem(at: url)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                // Another removal can already have reclaimed the file.
            } catch {
                Logger.download.error("Could not reclaim unreferenced audio: \(error, privacy: .private)")
            }
        }
    }

    func remove(songId: String, serverId: UUID) async throws {
        try await removeDownloads(.song(songId), serverId: serverId)
    }

    func remove(albumId: String, serverId: UUID) async throws {
        try await removeDownloads(.album(albumId), serverId: serverId)
    }

    func remove(playlistId: String, serverId: UUID) async throws {
        try await removeDownloads(.playlist(playlistId), serverId: serverId)
    }

    private func removeDownloads(_ target: DownloadRemovalTarget, serverId: UUID) async throws {
        let cache = cacheService as? CacheService
        await cache?.prepareUnifiedAudio()
        let unified = usesUnifiedAudio
        let paths = try await MainActor.run {
            try ManagedAudioStore.shared.withLock {
                try Task.checkCancellation()
                let context = ModelContext(modelContainer)
                let tracks = try context.fetch(FetchDescriptor<DownloadedTrack>(predicate: #Predicate {
                    $0.serverId == serverId
                }))
                let albums = try context.fetch(FetchDescriptor<DownloadedAlbum>(predicate: #Predicate {
                    $0.serverId == serverId
                }))
                let playlists = try context.fetch(FetchDescriptor<DownloadedPlaylist>(predicate: #Predicate {
                    $0.serverId == serverId
                }))
                let removedAlbums: [DownloadedAlbum]
                let removedPlaylists: [DownloadedPlaylist]
                let songIDs: Set<String>
                switch target {
                case .song(let id):
                    removedAlbums = []
                    removedPlaylists = []
                    songIDs = [id]
                case .album(let id):
                    removedAlbums = albums.filter { $0.albumId == id }
                    removedPlaylists = []
                    let owned = Set(removedAlbums.flatMap { $0.songIds ?? [] })
                        .union(tracks.filter { $0.albumId == id }.map(\.songId))
                    songIDs = Self.exclusiveSongIDs(owned, tracks: tracks,
                        albums: albums.filter { $0.albumId != id }, playlists: playlists)
                case .playlist(let id):
                    removedAlbums = []
                    removedPlaylists = playlists.filter { $0.playlistId == id }
                    let owned = Set(removedPlaylists.flatMap(\.songIds))
                    songIDs = Self.exclusiveSongIDs(owned, tracks: tracks,
                        albums: albums, playlists: playlists.filter { $0.playlistId != id })
                }

                let removedTracks = tracks.filter { songIDs.contains($0.songId) }
                let paths = Set(removedTracks.map(\.filePath))
                if unified, !songIDs.isEmpty {
                    let ids = Array(songIDs)
                    let assets = try context.fetch(FetchDescriptor<CachedTrack>(predicate: #Predicate {
                        $0.serverId == serverId && ids.contains($0.songId)
                    }))
                    assets.forEach { $0.isPinned = false }
                }
                if case .song(let id) = target {
                    Self.reconcileManifests(removing: id, physicalAlbumIDs: Set(removedTracks.compactMap(\.albumId)),
                        remaining: tracks.filter { $0.songId != id }, albums: albums, playlists: playlists, context: context)
                }
                removedTracks.forEach { context.delete($0) }
                removedAlbums.forEach { context.delete($0) }
                removedPlaylists.forEach { context.delete($0) }
                // Save membership and pins together so a failed save leaves the selection retryable.
                if context.hasChanges { try context.save() }
                return paths
            }
        }
        if !unified {
            for path in paths { removeUnreferencedAudio(path) }
        }
        await cache?.enforceAutomaticLimit()
        await MainActor.run { NotificationCenter.default.post(name: .lumaOfflineMetadataChanged, object: nil) }
    }

    @MainActor
    private static func exclusiveSongIDs(_ owned: Set<String>, tracks: [DownloadedTrack],
                                         albums: [DownloadedAlbum], playlists: [DownloadedPlaylist]) -> Set<String> {
        let referencedIDs = Set(albums.flatMap { $0.songIds ?? [] } + playlists.flatMap(\.songIds))
        let physicalAlbumIDs = Set(albums.map(\.albumId))
        let sharedTracks = tracks.filter { track in
            track.albumId.map(physicalAlbumIDs.contains) == true
                || referencedIDs.contains(track.songId)
                || track.currentRemoteID.map(referencedIDs.contains) == true
                || track.legacyRemoteIDs?.contains(where: referencedIDs.contains) == true
        }
        return owned.subtracting(referencedIDs).subtracting(sharedTracks.map(\.songId))
    }

    @MainActor
    private static func reconcileManifests(removing songID: String, physicalAlbumIDs: Set<String>,
                                           remaining: [DownloadedTrack], albums: [DownloadedAlbum],
                                           playlists: [DownloadedPlaylist], context: ModelContext) {
        let remainingIDs = Set(remaining.flatMap {
            [$0.songId, $0.currentRemoteID].compactMap { $0 } + ($0.legacyRemoteIDs ?? [])
        })
        for album in albums where album.songIds?.contains(songID) == true || physicalAlbumIDs.contains(album.albumId) {
            let count = album.songIds.map { $0.filter(remainingIDs.contains).count }
                ?? remaining.filter { $0.albumId == album.albumId }.count
            if count == 0 { context.delete(album) } else { album.tracksCount = count }
        }
        // Removing an individual song should also remove the playlist's auto-download intent for it.
        for playlist in playlists where playlist.songIds.contains(songID) {
            playlist.songIds.removeAll { $0 == songID }
            playlist.tracksCount = playlist.songIds.count
        }
    }
}
