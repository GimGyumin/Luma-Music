// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// Maps Luma's playback model (`DisplayableSong`) onto the `.audio.song` schema.
///
/// Kept out of the entity type so the entity stays a pure value and the mapping
/// rules stay testable in isolation.
@available(iOS 27.0, macOS 27.0, *)
extension LumaSongEntity {
    /// - Parameter loadRelations: `false` builds a flat entity without artist /
    ///   album relations. List queries use it to avoid materializing the whole
    ///   relation graph for results Siri may never display.
    init(song: DisplayableSong, serverId: UUID, loadRelations: Bool = true) {
        id = LumaEntityID(serverId: serverId, localId: song.id).rawValue
        duration = song.duration
        title = LocalizedTitleIndex.song(song.id, song.title)
        artistName = LumaEntityDisplay.artistName(song.artist.map(LocalizedTitleIndex.artist))
        albumTitle = song.albumName.map { LocalizedTitleIndex.album(song.albumId, $0) }
        internationalStandardRecordingCode = song.isrc

        if loadRelations {
            let songArtist = song.artist
            if let songArtist, !songArtist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                artists = [Self.artistEntity(artist: songArtist, artistId: song.artistId, serverId: serverId)]
            } else {
                artists = []
            }
            album = Self.albumEntity(for: song, serverId: serverId)
            composers = Self.composerEntities(composerName: song.displayComposer, serverId: serverId)
            composerName = song.displayComposer
        } else {
            artists = []
            album = nil
            composers = []
            composerName = nil
        }
    }

    private static func artistEntity(artist: String, artistId: String?, serverId: UUID) -> LumaArtistEntity {
        if let artistId, !artistId.isEmpty {
            return LumaArtistEntity(
                id: LumaEntityID(serverId: serverId, localId: artistId).rawValue,
                name: LocalizedTitleIndex.artist(artist)
            )
        }
        return LumaArtistEntity(serverId: serverId, name: artist)
    }

    private static func albumEntity(for song: DisplayableSong, serverId: UUID) -> LumaAlbumEntity? {
        guard let albumId = song.albumId, !albumId.isEmpty else { return nil }
        return LumaAlbumEntity(
            id: LumaEntityID(serverId: serverId, localId: albumId).rawValue,
            title: LocalizedTitleIndex.album(albumId, song.albumName ?? ""),
            artistName: LumaEntityDisplay.artistName(song.artist.map(LocalizedTitleIndex.artist)),
            artists: song.artist.map { [Self.artistEntity(artist: $0, artistId: song.artistId, serverId: serverId)] } ?? []
        )
    }

    private static func composerEntities(composerName: String?, serverId: UUID) -> [LumaArtistEntity] {
        guard let composerName, !composerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        // Navidrome exposes composers as display strings only — no composer ids.
        return [LumaArtistEntity(serverId: serverId, name: composerName)]
    }
}
