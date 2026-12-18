// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import SwiftSonic

/// Finds the songs behind a pinned item. The server answers when it can; otherwise the songs
/// downloaded to this device stand in, so a pin keeps working offline.
@MainActor
struct PinnedSongsLoader {
    let library: any LibraryServiceProtocol
    let downloads: any DownloadServiceProtocol
    let serverState: ServerState
    let dataContext: ModelContext

    /// Enough of an artist for a queue without reading a whole discography.
    private static let artistAlbumLimit = 5
    private static let artistSongTarget = 40

    /// Throws `CancellationError` when the account changed while the songs were loading.
    func songs(for pin: PinnedItem) async throws -> [DisplayableSong] {
        let serverID = pin.serverId
        let request = try serverState.requestIdentity(for: serverID)
        let songs: [DisplayableSong]
        switch PinnedItemType(rawValue: pin.itemType) ?? .album {
        case .album: songs = await albumSongs(pin.itemId, serverID: serverID)
        case .playlist: songs = await playlistSongs(pin.itemId, serverID: serverID)
        case .artist: songs = try await artistSongs(pin.itemId, serverID: serverID)
        case .song: songs = [await song(for: pin, title: pin.displayName)]
        }
        guard serverState.requestIsCurrent(request), !Task.isCancelled else { throw CancellationError() }
        return songs
    }

    func song(for pin: PinnedItem, title: String) async -> DisplayableSong {
        DisplayableSong(
            id: pin.itemId, title: title,
            artist: pin.displaySubtitle.isEmpty ? nil : pin.displaySubtitle,
            isDownloaded: await downloads.isDownloaded(songId: pin.itemId, serverId: pin.serverId),
            coverArtId: pin.coverArtId
        )
    }

    private func albumSongs(_ id: String, serverID: UUID) async -> [DisplayableSong] {
        if serverState.isOnline, let album = try? await library.album(id: id) {
            return (album.song ?? []).map { DisplayableSong(from: $0) }
        }
        return await downloads.localAlbumData(albumId: id, serverId: serverID)?.songs ?? []
    }

    private func playlistSongs(_ id: String, serverID: UUID) async -> [DisplayableSong] {
        if serverState.isOnline, let playlist = try? await library.playlist(id: id) {
            return (playlist.entry ?? []).map { DisplayableSong(from: $0) }
        }
        return await downloads.localPlaylistData(playlistId: id, serverId: serverID)?.songs ?? []
    }

    private func artistSongs(_ id: String, serverID: UUID) async throws -> [DisplayableSong] {
        guard serverState.isOnline, let artist = try? await library.artist(id: id) else {
            return await downloadedSongs(byArtist: id, serverID: serverID)
        }
        var songs: [DisplayableSong] = []
        for album in (artist.album ?? []).prefix(Self.artistAlbumLimit) where songs.count < Self.artistSongTarget {
            guard !Task.isCancelled, serverState.activeServer?.id == serverID else { throw CancellationError() }
            let detail = try? await library.album(id: album.id)
            songs += (detail?.song ?? []).map { DisplayableSong(from: $0) }
        }
        return songs
    }

    private func downloadedSongs(byArtist id: String, serverID: UUID) async -> [DisplayableSong] {
        let playable = await downloads.downloadedSongIds(serverId: serverID)
        let tracks = FetchDescriptor<DownloadedTrack>(predicate: #Predicate { $0.artistId == id && $0.serverId == serverID })
        return ((try? dataContext.fetch(tracks)) ?? [])
            .filter { playable.contains($0.songId) }
            .map { DisplayableSong(from: $0) }
    }
}

extension PinnedSongsLoader {
    init(container: AppContainer, dataContext: ModelContext) {
        self.init(library: container.libraryService, downloads: container.downloadService,
                  serverState: container.serverState, dataContext: dataContext)
    }
}
