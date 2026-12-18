// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import OSLog
import UIKit

extension View {
    func songContextMenu(song: DisplayableSong, coverImage: PlatformImage? = nil) -> some View {
        let songMenu = SongContextMenuModifier(song: song, coverImage: coverImage)
        return modifier(songMenu)
    }

    /// - Parameters:
    ///   - coverImage: Pre-loaded image from ArtworkImageCache. Pass nil to show a placeholder.
    ///   - songs: Pre-loaded tracks. Pass `[]` (default) on list rows to hide play actions.
    ///   - favoriteType: Pass `.album` for albums; `nil` for playlists (not supported by Subsonic).
    func collectionContextMenu(
        itemType: PinnedItemType, itemId: String,
        displayName: String, displaySubtitle: String = "",
        coverArtId: String? = nil, coverImage: PlatformImage? = nil,
        songs: [DisplayableSong] = [], favoriteType: FavoriteType? = nil,
        onEdit: (() -> Void)? = nil, onDelete: (() -> Void)? = nil
    ) -> some View {
        let collectionMenu = CollectionContextMenuModifier(
            itemType: itemType, itemId: itemId,
            displayName: displayName, displaySubtitle: displaySubtitle,
            coverArtId: coverArtId, coverImage: coverImage,
            songs: songs, favoriteType: favoriteType,
            onEdit: onEdit, onDelete: onDelete
        )
        return modifier(collectionMenu)
    }

    /// Variant for items where songs must be fetched on demand.
    /// `songLoader` is called lazily when a play action is tapped.
    func lazyCollectionContextMenu(
        itemType: PinnedItemType, itemId: String,
        displayName: String, displaySubtitle: String = "",
        coverArtId: String? = nil, coverImage: PlatformImage? = nil,
        favoriteType: FavoriteType? = nil,
        songLoader: @escaping () async throws -> [DisplayableSong]
    ) -> some View {
        let lazyMenu = LazyCollectionContextMenuModifier(
            itemType: itemType, itemId: itemId,
            displayName: displayName, displaySubtitle: displaySubtitle,
            coverArtId: coverArtId, coverImage: coverImage,
            favoriteType: favoriteType, songLoader: songLoader
        )
        return modifier(lazyMenu)
    }

    /// Long-press menu for albums: Play / Pin to Home / Favorite (loads tracks on demand).
    func albumLongPressMenu(_ album: AlbumID3) -> some View {
        albumLongPressMenu(id: album.id, name: album.name, artist: album.artist, coverArtId: album.coverArt)
    }

    /// Long-press menu for albums identified by raw ids (downloaded / search history).
    func albumLongPressMenu(
        id: String, name: String,
        artist: String? = nil, coverArtId: String? = nil
    ) -> some View {
        modifier(AlbumMenuModifier(albumID: id, title: name, artistName: artist ?? "", artworkID: coverArtId))
    }

    /// Long-press menu for playlists: Play / Pin to Home (loads tracks on demand).
    func playlistLongPressMenu(id: String, name: String, coverArtId: String? = nil) -> some View {
        modifier(PlaylistMenuModifier(playlistID: id, title: name, artworkID: coverArtId))
    }

    /// Long-press menu for artists: Play / Pin to Home / Favorite.
    func artistLongPressMenu(_ artist: ArtistID3) -> some View {
        modifier(ArtistMenuModifier(artistID: artist.id, title: artist.name, artworkID: artist.coverArt))
    }

    /// Long-press pin/play menu for a song tile (favorites shelf, etc.).
    func songLongPressMenu(_ song: DisplayableSong) -> some View {
        modifier(SongLongPressMenuModifier(song: song))
    }
}

// MARK: - Convenience long-press modifiers

/// Album menu whose tracks come from the album detail request.
private struct AlbumMenuModifier: ViewModifier {
    let albumID: String
    let title: String
    let artistName: String
    let artworkID: String?

    @Environment(\.appContainer) private var container

    func body(content: Content) -> some View {
        content.lazyCollectionContextMenu(
            itemType: .album, itemId: albumID,
            displayName: title, displaySubtitle: artistName,
            coverArtId: artworkID, favoriteType: .album
        ) {
            guard let container else { return [] }
            let album = try await container.libraryService.displayAlbum(id: albumID)
            return album.song?.map { DisplayableSong(from: $0, isDownloaded: false) } ?? []
        }
    }
}

/// Playlist menu; playlists have no subtitle and cannot be favorited.
private struct PlaylistMenuModifier: ViewModifier {
    let playlistID: String
    let title: String
    let artworkID: String?

    @Environment(\.appContainer) private var container

    func body(content: Content) -> some View {
        content.lazyCollectionContextMenu(
            itemType: .playlist, itemId: playlistID,
            displayName: title, coverArtId: artworkID
        ) {
            guard let container else { return [] }
            let playlist = try await container.libraryService.playlist(id: playlistID)
            return playlist.entry?.map { DisplayableSong(from: $0, isDownloaded: false) } ?? []
        }
    }
}

/// Artist menu. Its tracks are a sample: the first albums, stopping once about 40 songs are in.
private struct ArtistMenuModifier: ViewModifier {
    let artistID: String
    let title: String
    let artworkID: String?

    @Environment(\.appContainer) private var container

    func body(content: Content) -> some View {
        // The preview reads the row's already-cached thumbnail when it opens. Loading
        // the 1200 px hero for every artist row as it scrolled in only fed a preview
        // that is rarely shown.
        content.lazyCollectionContextMenu(
            itemType: .artist, itemId: artistID,
            displayName: title, coverArtId: artworkID,
            coverImage: nil, favoriteType: .artist
        ) {
            guard let container else { return [] }
            let artistDetail = try await container.libraryService.artist(id: artistID)
            var sample: [DisplayableSong] = []
            for albumSummary in (artistDetail.album ?? []).prefix(5) {
                guard sample.count < 40 else { break }
                let albumDetail = try await container.libraryService.album(id: albumSummary.id)
                sample += (albumDetail.song ?? []).map { DisplayableSong(from: $0) }
            }
            return sample
        }
    }
}

private struct SongLongPressMenuModifier: ViewModifier {
    let song: DisplayableSong

    func body(content: Content) -> some View {
        content.songContextMenu(song: song)
    }
}
