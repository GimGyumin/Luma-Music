// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// One row of the offline album list (and the Settings storage list). It represents either an album the user
/// downloaded as a whole (`DownloadedAlbum`) or an album pieced together from loose `DownloadedTrack` rows.
nonisolated struct DownloadedAlbumDisplay: Identifiable, Sendable, Hashable {
    let id: String              // Unique across servers for SwiftUI; `albumId` is what the API understands.
    let albumId: String
    let serverId: UUID
    let name: String
    let artist: String?
    let coverArtId: String?
    /// How many `DownloadedTrack` rows currently belong to this album on this server.
    let downloadedTracksCount: Int
    /// Track total recorded when the album was downloaded; `nil` when the album only exists through loose tracks.
    let totalTracksCount: Int?
    /// Whether a `DownloadedAlbum` record backs this row, i.e. the whole album was requested.
    let hasFullDownloadIntent: Bool
}

enum DownloadedAlbumMerger {
    /// Album ids are only unique within one server, so the key pairs both.
    private struct AlbumKey: Hashable {
        let serverId: UUID
        let albumId: String

        /// The `id` exposed to SwiftUI: "<server uuid>:<album id>".
        var rowIdentity: String { "\(serverId.uuidString):\(albumId)" }
    }

    /// Combines album records and loose tracks into one list with a single row per album and server.
    /// A record wins over loose tracks for the same album and contributes its `totalTracksCount`; tracks
    /// whose album has no record become partial rows. The result is ordered by name, ignoring case.
    static func merge(
        records: [DownloadedAlbum],
        tracks: [DownloadedTrack]
    ) -> [DownloadedAlbumDisplay] {
        // Bucket the tracks a single time so each album lookup is a dictionary hit.
        var tracksByAlbum: [AlbumKey: [DownloadedTrack]] = [:]
        for track in tracks {
            guard let albumId = track.albumId else { continue }
            tracksByAlbum[AlbumKey(serverId: track.serverId, albumId: albumId), default: []].append(track)
        }

        var rows: [AlbumKey: DownloadedAlbumDisplay] = [:]
        for album in records {
            let key = AlbumKey(serverId: album.serverId, albumId: album.albumId)
            rows[key] = makeRow(
                key: key,
                title: album.name,
                artist: album.artist,
                cover: album.coverArtId,
                presentTracks: tracksByAlbum[key]?.count ?? 0,
                expectedTracks: album.totalTracksCount
            )
        }
        for (key, albumTracks) in tracksByAlbum where rows[key] == nil {
            // Without a record, the album's details come from the first of its tracks.
            guard let sample = albumTracks.first else { continue }
            rows[key] = makeRow(
                key: key,
                title: sample.album ?? "Unknown Album",
                artist: sample.artist,
                cover: sample.coverArtId,
                presentTracks: albumTracks.count,
                expectedTracks: nil
            )
        }

        return rows.values.sorted(by: isOrderedBefore)
    }

    /// Builds one row. Only rows backed by a `DownloadedAlbum` know their expected track total, so a non-nil
    /// `expectedTracks` is also what marks a whole-album download.
    private static func makeRow(
        key: AlbumKey,
        title: String,
        artist: String?,
        cover: String?,
        presentTracks: Int,
        expectedTracks: Int?
    ) -> DownloadedAlbumDisplay {
        DownloadedAlbumDisplay(
            id: key.rowIdentity,
            albumId: key.albumId,
            serverId: key.serverId,
            name: title,
            artist: artist,
            coverArtId: cover,
            downloadedTracksCount: presentTracks,
            totalTracksCount: expectedTracks,
            hasFullDownloadIntent: expectedTracks != nil
        )
    }

    /// Case-insensitive name order; equal names are kept deterministic by comparing row ids.
    nonisolated private static func isOrderedBefore(_ lhs: DownloadedAlbumDisplay, _ rhs: DownloadedAlbumDisplay) -> Bool {
        let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        guard nameOrder != .orderedSame else { return lhs.id < rhs.id }
        return nameOrder == .orderedAscending
    }
}
