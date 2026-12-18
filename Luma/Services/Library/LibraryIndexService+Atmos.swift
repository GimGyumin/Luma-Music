// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog
import SwiftSonic

/// Lightweight local catalog index for faster search + AI context.
/// Persists songs, artists, albums and playlists per server; search never needs a catalog request.

extension LibraryIndexService {
    func presentedAlbums(_ values: [AlbumID3]) -> [AlbumID3] {
        if loadedServerID == serverID(), lastIndexedAt != nil { return variants.presented(values) }
        return AtmosAlbumPolicy.presented(values)
    }

    func variantAlbums(for album: AlbumID3) -> [AlbumID3] {
        guard loadedServerID == serverID() else { return [] }
        let baseID = variants.albumPairs[album.id] ?? album.id
        return variants.albums.filter { $0.id == baseID || variants.albumPairs[$0.id] == baseID }
    }

    func primaryAlbumID(for id: String) -> String {
        guard loadedServerID == serverID() else { return id }
        return variants.albumPairs[id] ?? id
    }

    func playbackCoverID(for song: DisplayableSong) -> String {
        if let explicit = song.explicitCoverArtId { return explicit }
        if loadedServerID == serverID(), loadedServerID != nil {
            if let cover = variants.songsByID[song.id]?.explicitCoverArtId { return cover }
            if let cover = variants.coverArtID(forAlbumID: song.albumId) { return cover }
        }
        if detailServerID == serverID(), detailServerID != nil, let albumID = song.albumId,
           let catalog = detailVariants[albumID]?.catalog {
            if let cover = catalog.songsByID[song.id]?.explicitCoverArtId { return cover }
            if let cover = catalog.coverArtID(forAlbumID: albumID) { return cover }
        }
        return song.effectiveCoverArtId
    }

    func preferredAtmosSong(for song: DisplayableSong, serverId: UUID) -> DisplayableSong? {
        guard serverId == serverID() else { return nil }
        _ = atmosSelectionRevision
        // Selection is automatic only. The manual version picker was retired;
        // stale per-song overrides are removed by `retireManualAtmosSelections`.
        if detailServerID == serverId, let album = song.albumId,
           let candidate = detailVariants[album]?.catalog.preferred(for: song) { return candidate }
        return loadedServerID == serverId ? variants.preferred(for: song) : nil
    }

    func registerAlbumVersions(_ albums: [AlbumID3], serverId: UUID) async {
        guard serverId == serverID(), !albums.isEmpty else { return }
        let token = generation
        let revision = accountRevision()
        let worker = Task.detached(priority: .utility) {
            AtmosVariantCatalogue(songs: albums.flatMap { ($0.song ?? []).map { DisplayableSong(from: $0) } }, albums: albums)
        }
        let catalog = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard token == generation, revision == accountRevision(), serverId == serverID(), !Task.isCancelled else { return }
        if detailServerID != serverId { detailVariants = [:]; detailServerID = serverId }
        let detail = DetailVariantCatalog(catalog: catalog)
        for album in albums { detailVariants[album.id] = detail }
    }

    static func retireManualAtmosSelections(defaults: UserDefaults = .standard) {
        let flag = "luma.atmos.manualSelectionsRetired.v1"
        guard !defaults.bool(forKey: flag) else { return }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("luma.atmos.matches.") {
            defaults.removeObject(forKey: key)
        }
        defaults.set(true, forKey: flag)
    }

    func clearAtmosSelections(serverId: UUID) {
        defaults.removeObject(forKey: Self.manualKey(serverId))
        atmosSelectionRevision &+= 1
    }

    static func manualKey(_ serverId: UUID) -> String { "luma.atmos.matches.\(serverId.uuidString)" }
}
