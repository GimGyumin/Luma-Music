// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import UIKit

/// Registers `HomeDestination` only when no parent stack already owns that type.
struct HomeDestinationRegistrar: ViewModifier {
    let isActive: Bool
    let recentlyAddedZoomNamespace: Namespace.ID
    let playlistZoomNamespace: Namespace.ID
    let pinnedZoomNamespace: Namespace.ID

    func body(content: Content) -> some View {
        if isActive {
            content.navigationDestination(for: HomeDestination.self) { page(for: $0) }
        } else {
            content
        }
    }

    /// Id-only pushes resolve to the same page as the matching lookup case. Server playlists zoom from
    /// the playlist grid; id-only playlists (pins) zoom from the pinned tiles.
    @ViewBuilder
    private func page(for destination: HomeDestination) -> some View {
        switch destination {
        // Library sections
        case .libraryAlbums: AlbumsListView()
        case .libraryArtists: ArtistListView()
        case .librarySongs: SongsListView()
        case .libraryPlaylists: PlaylistListView(zoomNamespace: playlistZoomNamespace)
        case .libraryFavorites: FavoritesView()
        case .libraryDownloads: DownloadedView()
        case .albumCollection(let shelf): AlbumShelfCollectionView(collection: shelf)
        // Albums
        case .zoomAlbum(let zoomRoute): AlbumZoomDestinationView(route: zoomRoute)
        case .album(let fullAlbum): AlbumDetailView(album: fullAlbum, coverArtId: fullAlbum.coverArt)
        case .albumPush(let id, let name, let coverArtId, _), .albumById(let id, let name, _, let coverArtId):
            AlbumDetailView(albumId: id, albumName: name, coverArtId: coverArtId)
        case .downloadedAlbum(let row):
            AlbumDetailView(albumId: row.albumId, albumName: row.name, coverArtId: row.coverArtId, mode: .downloadedOnly)
        case .offlineAlbum(let summary):
            AlbumDetailView(albumId: summary.albumId, albumName: summary.albumName, coverArtId: summary.coverArtId)
        // Artists
        case .artist(let fullArtist): ArtistDetailView(artist: fullArtist)
        case .artistById(let id, let name, let coverArtId), .artistPush(let id, let name, let coverArtId, _):
            ArtistDetailView(artist: ArtistID3(id: id, name: name, coverArt: coverArtId))
        case .offlineArtist(let summary): OfflineArtistAlbumsView(artist: summary)
        // Playlists and generated collections
        case .playlist(let serverPlaylist):
            PlaylistDetailView(
                playlist: serverPlaylist,
                coverArtId: serverPlaylist.coverArt ?? serverPlaylist.id,
                zoomSourceId: serverPlaylist.id,
                zoomNamespace: playlistZoomNamespace
            )
        case .playlistById(let id, let name, let coverArtId):
            PlaylistDetailView(playlistId: id, name: name, coverArtId: coverArtId, zoomSourceId: id, zoomNamespace: pinnedZoomNamespace)
        case .personalMix(let mixKind): PlaylistDetailView(generatedSource: .personalMix(mixKind))
        case .replay: WrappedView()
        case .replayPeriod(let period): WrappedView(initialPeriod: period)
        }
    }
}
