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
    // MARK: - Lookup

    func downloadedURL(forSongId songId: String, serverId: UUID) async -> URL? {
        await downloadedURL(forSongId: songId, serverId: serverId, requiresOriginal: false)
    }

    func downloadedOriginalURL(forSongId songId: String, serverId: UUID) async -> URL? {
        await downloadedURL(forSongId: songId, serverId: serverId, requiresOriginal: true)
    }

    func downloadedURL(forSongId songId: String, serverId: UUID, requiresOriginal: Bool) async -> URL? {
        if let cache = cacheService as? CacheService { await cache.prepareUnifiedAudio() }
        let candidates = await mediaIdentityService?.candidateRemoteIDsInBackground(
            for: songId, serverId: serverId, entityType: .song
        ) ?? [songId]
        guard !Task.isCancelled else { return nil }
        let candidateSet = Set(candidates)
        let entry: (filePath: String, fileSize: Int64)? = {
            let context = ModelContext(modelContainer)
            let sid = serverId
            var descriptor = FetchDescriptor<DownloadedTrack>(predicate: #Predicate {
                $0.serverId == sid && candidates.contains($0.songId)
            })
            descriptor.fetchLimit = 1
            var match = try? context.fetch(descriptor).first
            if match == nil {
                for candidate in candidates {
                    var current = FetchDescriptor<DownloadedTrack>(predicate: #Predicate {
                        $0.serverId == sid && $0.currentRemoteID == candidate
                    })
                    current.fetchLimit = 1
                    match = try? context.fetch(current).first
                    if match != nil { break }
                }
            }
            if match == nil {
                // Only legacy alias rows need an in-memory membership check.
                let aliases = FetchDescriptor<DownloadedTrack>(predicate: #Predicate {
                    $0.serverId == sid && $0.legacyRemoteIDs != nil
                })
                match = (try? context.fetch(aliases))?.first {
                    !candidateSet.isDisjoint(with: $0.legacyRemoteIDs ?? [])
                }
            }
            guard let track = match else { return nil }
            let legacyOriginal: Bool = track.isOriginalAudio == nil
                && ["audio/eac3", "audio/ec3", "audio/ac3", "audio/flac", "audio/x-flac", "audio/alac", "audio/wav", "audio/x-wav"].contains(track.mimeType.lowercased())
            guard !requiresOriginal || track.isOriginalAudio == true || legacyOriginal else { return nil }
            // Older downloads kept source surround metadata even after lossy transcoding.
            // Keep that file on disk, but allow a new original download to replace it.
            let mime = track.mimeType.lowercased()
            if (track.channelCount ?? 0) > 2,
               !["mp3", "opus", "ogg", "oga"].contains(track.suffix?.lowercased() ?? ""),
               ["audio/mpeg", "audio/mp3", "audio/opus", "audio/ogg"].contains(mime) {
                return nil
            }
            return (track.filePath, track.fileSize)
        }()
        guard let record = entry else { return nil }
        let localURL = downloadsDirectory.appendingPathComponent(record.filePath)
        // A missing, empty, or size-mismatched file must fall through to cache/stream —
        // never hand a broken local file to the player. The file is NOT deleted here
        // (permanent downloads are user data); the record's size 0 means a legacy entry
        // whose size read failed at write time, where only non-emptiness can be checked.
        let bytesOnDisk = Self.diskByteCount(at: localURL)
        let sizeMatches = record.fileSize == 0 || bytesOnDisk == record.fileSize
        guard bytesOnDisk > 0, sizeMatches else {
            Logger.download.warning("Downloaded track record exists but file missing or invalid (disk \(bytesOnDisk) bytes, record \(record.fileSize)): \(record.filePath, privacy: .public)")
            return nil
        }
        do { try LocalAudioFileStore.validate(localURL, size: bytesOnDisk, mimeType: nil, songID: songId) }
        catch { return nil } // Permanent user data remains available for explicit replacement.
        return localURL
    }

    /// Size reported by the file system, or 0 when the attributes can't be read.
    nonisolated static func diskByteCount(at url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? Int64) ?? 0
    }

    func isDownloaded(songId: String, serverId: UUID) async -> Bool {
        let located = await downloadedURL(forSongId: songId, serverId: serverId)
        return located != nil
    }

    /// Extract values once on this service's executor; no models escape or cross an await.
    private func offlineTracks(serverId sid: UUID, candidates: Set<String>? = nil) -> [OfflineTrack] {
        let context = ModelContext(modelContainer)
        let rows: [DownloadedTrack]
        if let candidates {
            let ids = Array(candidates)
            let direct = (try? context.fetch(FetchDescriptor<DownloadedTrack>(predicate: #Predicate {
                $0.serverId == sid && ids.contains($0.songId)
            }))) ?? []
            let aliases = (try? context.fetch(FetchDescriptor<DownloadedTrack>(predicate: #Predicate {
                $0.serverId == sid && ($0.currentRemoteID != nil || $0.legacyRemoteIDs != nil)
            }))) ?? []
            var seen = Set<UUID>()
            rows = (direct + aliases.filter {
                $0.currentRemoteID.map(candidates.contains) == true || !candidates.isDisjoint(with: $0.legacyRemoteIDs ?? [])
            })
                .filter { seen.insert($0.id).inserted }
        } else {
            rows = (try? context.fetch(FetchDescriptor<DownloadedTrack>(predicate: #Predicate { $0.serverId == sid }))) ?? []
        }
        return rows.map { track in
            let downmixedSurround = (track.channelCount ?? 0) > 2
                && !["mp3", "opus", "ogg", "oga"].contains(track.suffix?.lowercased() ?? "")
                && ["audio/mpeg", "audio/mp3", "audio/opus", "audio/ogg"].contains(track.mimeType.lowercased())
            return OfflineTrack(song: DisplayableSong(from: track),
                ids: [track.songId, track.currentRemoteID].compactMap { $0 } + (track.legacyRemoteIDs ?? []),
                owningAlbumID: track.albumId, filePath: track.filePath, fileSize: track.fileSize, compatible: !downmixedSurround)
        }
    }

    private func isPlayable(_ track: OfflineTrack) -> Bool {
        guard track.compatible, !Task.isCancelled else { return false }
        let url = downloadsDirectory.appendingPathComponent(track.filePath)
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true, let size = values?.fileSize, size > 0 else { return false }
        return track.fileSize == 0 || Int64(size) == track.fileSize
    }

    func downloadedSongIds(serverId: UUID) async -> Set<String> {
        if let running = downloadedSongIDFlights[serverId] { return await running.value }
        let flight = Task { await self.scanDownloadedSongIds(serverId: serverId) }
        downloadedSongIDFlights[serverId] = flight
        let result = await flight.value
        if downloadedSongIDFlights[serverId] == flight { downloadedSongIDFlights[serverId] = nil }
        return result
    }

    private func scanDownloadedSongIds(serverId: UUID) async -> Set<String> {
        if let cache = cacheService as? CacheService { await cache.prepareUnifiedAudio() }
        let generation = downloadGeneration
        let tracks = offlineTracks(serverId: serverId).filter(isPlayable)
        let ids = Set(tracks.flatMap(\.ids))
        let expanded = await mediaIdentityService?.candidateRemoteIDsInBackground(for: ids, serverId: serverId, entityType: .song) ?? ids
        guard !Task.isCancelled, generation == downloadGeneration else { return [] }
        await reconcileDownloadCounts(serverId: serverId, tracks: tracks, usableIDs: expanded, generation: generation)
        guard !Task.isCancelled, generation == downloadGeneration else { return [] }
        return expanded
    }

    private func reconcileDownloadCounts(serverId sid: UUID, tracks: [OfflineTrack], usableIDs: Set<String>, generation: UInt64) async {
        let albumIDs: Set<String> = {
            let context = ModelContext(modelContainer)
            let rows = (try? context.fetch(FetchDescriptor<DownloadedAlbum>(predicate: #Predicate { $0.serverId == sid }))) ?? []
            return Set(rows.map(\.albumId))
        }()
        let aliases = await mediaIdentityService?.candidateRemoteIDMapInBackground(for: albumIDs, serverId: sid, entityType: .album)
            ?? Dictionary(uniqueKeysWithValues: albumIDs.map { ($0, [$0]) })
        guard !Task.isCancelled, generation == downloadGeneration else { return }
        var albumCounts: [String: Int] = [:]
        for track in tracks { if let id = track.owningAlbumID { albumCounts[id, default: 0] += 1 } }
        let context = ModelContext(modelContainer)
        var changed = false
        for album in (try? context.fetch(FetchDescriptor<DownloadedAlbum>(predicate: #Predicate { $0.serverId == sid }))) ?? [] {
            let count = album.songIds.map { $0.filter(usableIDs.contains).count }
                ?? Set(aliases[album.albumId] ?? [album.albumId]).reduce(0) { $0 + (albumCounts[$1] ?? 0) }
            if count != album.tracksCount { album.tracksCount = count; changed = true }
        }
        for playlist in (try? context.fetch(FetchDescriptor<DownloadedPlaylist>(predicate: #Predicate { $0.serverId == sid }))) ?? [] {
            let count = playlist.songIds.filter(usableIDs.contains).count
            if count != playlist.tracksCount { playlist.tracksCount = count; changed = true }
        }
        if changed { try? context.save() }
    }

    func localAlbumData(albumId: String, serverId: UUID) async -> LocalAlbumData? {
        if let cache = cacheService as? CacheService { await cache.prepareUnifiedAudio() }
        let generation = downloadGeneration
        let albumIDs = Set(await mediaIdentityService?.candidateRemoteIDsInBackground(
            for: albumId, serverId: serverId, entityType: .album) ?? [albumId])
        let metadata: (String, String?, String?, [String]?)? = {
            let context = ModelContext(modelContainer)
            let sid = serverId
            let ids = Array(albumIDs)
            let row = try? context.fetch(FetchDescriptor<DownloadedAlbum>(predicate: #Predicate {
                $0.serverId == sid && ids.contains($0.albumId)
            })).first
            return row.map { ($0.name, $0.artist, $0.coverArtId, $0.songIds) }
        }()
        let tracks = offlineTracks(serverId: serverId).filter(isPlayable)
        let songs: [DisplayableSong]
        if let orderedIDs = metadata?.3 {
            var byID: [String: DisplayableSong] = [:]
            for track in tracks { for id in track.ids where byID[id] == nil { byID[id] = track.song } }
            songs = orderedIDs.compactMap { byID[$0] }
        } else {
            songs = tracks.filter { $0.owningAlbumID.map(albumIDs.contains) == true }.map(\.song)
                .sorted(by: AlbumDetailViewModel.albumTrackOrder)
        }
        guard let first = songs.first, !Task.isCancelled, generation == downloadGeneration else { return nil }
        return LocalAlbumData(albumId: albumId, albumName: metadata?.0 ?? first.albumName ?? albumId,
            artistName: metadata?.1 ?? first.artist, coverArtId: metadata?.2 ?? first.coverArtId, songs: songs)
    }

    func localPlaylistData(playlistId: String, serverId: UUID) async -> LocalPlaylistData? {
        if let cache = cacheService as? CacheService { await cache.prepareUnifiedAudio() }
        let generation = downloadGeneration
        let playlistIDs = await mediaIdentityService?.candidateRemoteIDsInBackground(
            for: playlistId, serverId: serverId, entityType: .playlist) ?? [playlistId]
        let metadata: (id: String, name: String, cover: String?, ids: [String])? = {
            let context = ModelContext(modelContainer)
            let sid = serverId
            let row = try? context.fetch(FetchDescriptor<DownloadedPlaylist>(predicate: #Predicate {
                $0.serverId == sid && playlistIDs.contains($0.playlistId)
            })).first
            return row.map { ($0.playlistId, $0.name, $0.coverArtId, $0.songIds) }
        }()
        guard let metadata, !Task.isCancelled else { return nil }
        let requested = Set(metadata.ids)
        let aliases = await mediaIdentityService?.candidateRemoteIDMapInBackground(
            for: requested, serverId: serverId, entityType: .song)
            ?? Dictionary(uniqueKeysWithValues: requested.map { ($0, [$0]) })
        let candidates = Set(aliases.values.flatMap { $0 })
        var byID: [String: DisplayableSong] = [:]
        for track in offlineTracks(serverId: serverId, candidates: candidates) where isPlayable(track) {
            for id in track.ids where byID[id] == nil { byID[id] = track.song }
        }
        // Linear assembly preserves playlist order and repeated occurrences.
        let songs = metadata.ids.compactMap { id in
            (aliases[id] ?? [id]).lazy.compactMap { byID[$0] }.first
        }
        guard !Task.isCancelled, generation == downloadGeneration else { return nil }
        return LocalPlaylistData(playlistId: metadata.id, name: metadata.name, coverArtId: metadata.cover, songs: songs)
    }

    func backfillPlaylistSongIds(playlistId: String, serverId: UUID, orderedSongIds: [String]) async {
        await MainActor.run {
            let context = ModelContext(modelContainer)
            let wantedPlaylist = playlistId
            let wantedServer = serverId
            var lookup = FetchDescriptor<DownloadedPlaylist>(
                predicate: #Predicate { $0.playlistId == wantedPlaylist && $0.serverId == wantedServer }
            )
            lookup.fetchLimit = 1
            // Only repair records that are actually missing their order. DownloadedTrack carries
            // no playlist link, so membership cannot be recovered from disk alone — the order must
            // come from the authoritative API list, intersected with what is actually downloaded.
            guard let stored = try? context.fetch(lookup).first, stored.songIds.isEmpty else { return }
            let localTracks = (try? context.fetch(FetchDescriptor<DownloadedTrack>(
                predicate: #Predicate { $0.serverId == wantedServer }
            ))) ?? []
            let onDisk = Set(localTracks.map(\.songId))
            let restoredOrder = orderedSongIds.filter { onDisk.contains($0) }
            if restoredOrder.isEmpty { return }
            stored.songIds = restoredOrder
            do {
                try context.save()
                Logger.download.info("Back-filled \(restoredOrder.count, privacy: .public) songId(s) for playlist '\(playlistId, privacy: .public)'")
            } catch let saveError {
                Logger.download.debug("DownloadService: songIds back-fill save failed — \(saveError)")
            }
        }
    }
}
