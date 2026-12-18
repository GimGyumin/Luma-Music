// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import UIKit

extension MainTabView {
    /// A pinned album, artist or playlist opens on the same page its lightweight destination resolves to.
    @ViewBuilder
    func pinnedItemRootView(_ pin: PinnedItem) -> some View {
        if let destination = pinRootDestination(pin) {
            signedInLibraryDestination(destination)
        } else {
            EmptyView()
        }
    }

    /// Songs (and unknown pin types) have no page of their own.
    private func pinRootDestination(_ pin: PinnedItem) -> HomeDestination? {
        switch PinnedItemType(rawValue: pin.itemType) {
        case .album: .albumById(id: pin.itemId, name: pin.displayName, subtitle: "", coverArtId: pin.coverArtId)
        case .artist: .artistById(id: pin.itemId, name: pin.displayName, coverArtId: pin.coverArtId)
        case .playlist: .playlistById(id: pin.itemId, name: pin.displayName, coverArtId: pin.coverArtId)
        case .song, .none: nil
        }
    }

    @ViewBuilder
    func homeDestinationView(_ destination: HomeDestination) -> some View {
        libraryDestinationView(destination)
    }

    @ViewBuilder
    func libraryDestinationView(_ destination: HomeDestination) -> some View {
        if activeAccountID == nil {
            accountAccess
        } else {
            signedInLibraryDestination(destination)
        }
    }

    /// One page per destination. Id-only pushes (with or without a token) resolve to the
    /// same detail page as their full-metadata counterparts.
    @ViewBuilder
    private func signedInLibraryDestination(_ destination: HomeDestination) -> some View {
        switch destination {
        // Library sections
        case .libraryAlbums: AlbumsListView()
        case .libraryArtists: ArtistListView()
        case .librarySongs: SongsListView()
        case .libraryPlaylists: PlaylistListView()
        case .libraryFavorites: FavoritesView()
        case .libraryDownloads: DownloadedView()
        case .albumCollection(let shelf): AlbumShelfCollectionView(collection: shelf)
        // Albums
        case .zoomAlbum(let zoomRoute): AlbumZoomDestinationView(route: zoomRoute)
        case .album(let fullAlbum): AlbumDetailView(album: fullAlbum)
        case .albumPush(let id, let name, let coverArtId, _), .albumById(let id, let name, _, let coverArtId):
            AlbumDetailView(albumId: id, albumName: name, coverArtId: coverArtId)
        case .downloadedAlbum(let row):
            AlbumDetailView(albumId: row.albumId, albumName: row.name, coverArtId: row.coverArtId, mode: .downloadedOnly)
        case .offlineAlbum(let summary):
            AlbumDetailView(albumId: summary.albumId, albumName: summary.albumName, coverArtId: summary.coverArtId)
        // Artists
        case .artist(let fullArtist): ArtistDetailView(artist: fullArtist)
        case .artistById(let id, let name, let coverArtId), .artistPush(let id, let name, let coverArtId, _):
            ArtistDetailView(artistId: id, artistName: name, coverArtId: coverArtId)
        case .offlineArtist(let summary): OfflineArtistAlbumsView(artist: summary)
        // Playlists and generated collections
        case .playlist(let fullPlaylist): PlaylistDetailView(playlist: fullPlaylist)
        case .playlistById(let id, let name, let coverArtId):
            PlaylistDetailView(playlistId: id, name: name, coverArtId: coverArtId)
        case .personalMix(let mixKind): PlaylistDetailView(generatedSource: .personalMix(mixKind))
        case .replay: WrappedView()
        case .replayPeriod(let period): WrappedView(initialPeriod: period)
        }
    }

    @ViewBuilder
    var libraryTabRoot: some View {
        if showsSidebarLibrarySections {
            lazySidebarRoot(when: .library) { RecentlyAddedAlbumsView() }
        } else {
            HomeView(librarySyncStatus: librarySyncStatus, onLibrarySyncRetry: retryLibrarySync)
                .environment(\.registersHomeDestinations, false)
        }
    }
}
