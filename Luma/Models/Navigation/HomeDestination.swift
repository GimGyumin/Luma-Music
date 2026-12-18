// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// Every value that can be pushed onto the Home tab's navigation path.
/// HomeView resolves them in its `.navigationDestination(for: HomeDestination.self)` handler.
nonisolated enum HomeDestination: Hashable {

    // MARK: - Library sections (pushed on iOS; the macOS sidebar shows these directly)
    case libraryAlbums
    case libraryArtists
    case librarySongs
    case libraryPlaylists
    case libraryFavorites
    case libraryDownloads

    /// A "see all" shelf grid; it shares the path with the album pages it opens.
    case albumCollection(AlbumShelfCollection)

    // MARK: - Content destinations (both platforms)
    /// An album with its full metadata, e.g. from the Recently Added / Recently Played rows.
    case album(AlbumID3)
    case zoomAlbum(AlbumZoomDestination)
    /// An artist with its full metadata.
    case artist(ArtistID3)
    /// A playlist with its full metadata.
    case playlist(Playlist)
    /// An offline album row, opened from the downloaded-content rows.
    case downloadedAlbum(DownloadedAlbumDisplay)

    // MARK: - Lightweight destinations (identifiers plus display snapshot)
    /// For callers that only hold ids and cached labels, such as pinned items and HomeDownloadedItemCard.
    case albumById(id: String, name: String, subtitle: String, coverArtId: String?)
    case playlistById(id: String, name: String, coverArtId: String?)
    case artistById(id: String, name: String, coverArtId: String?)

    // MARK: - Unique in-page pushes
    /// An album opened from another detail page, where no zoom transition source exists. The value stays
    /// small and fixed so it does not change while the artist's albums reload during an interactive pop.
    case albumPush(id: String, name: String, coverArtId: String?, token: UUID)
    /// An artist opened from within another page (album or playlist header, Now Playing).
    ///
    /// Equal path values are treated by `NavigationStack` as the same entry. Because `artistById` compares
    /// by content, pushing an artist that is already further down the path would pop back to it rather than
    /// add an entry, and the back button would then target an entry that no longer exists (an empty page,
    /// or a back button that does nothing). `token` gives each push its own identity: the pushing page keeps
    /// it in `@State`, and each notification payload creates one `UUID()`. It is fixed for as long as the
    /// entry lives and distinct along the path, so every push really adds an entry.
    case artistPush(id: String, name: String, coverArtId: String?, token: UUID)

    // MARK: - Replay (Wrapped)
    /// Replay's main page. It is a path value so artists and albums opened from it push on top of it.
    case replay
    /// Replay showing one particular month or year.
    case replayPeriod(WrappedPeriod)

    // MARK: - Offline-derived destinations
    /// An artist built from downloaded music, opened from OfflineBrowseContent.
    case offlineArtist(OfflineArtistSummary)
    /// An album built from downloaded music, opened from OfflineArtistAlbumsView.
    case offlineAlbum(OfflineAlbumSummary)

    // MARK: - Personal mixes (Home “Made for You”)
    /// A mix that Luma assembles and refreshes itself; it has no server playlist behind it.
    case personalMix(PersonalMixKind)
}

/// A frozen copy of a shelf's albums, so a Home refresh never swaps out a grid that is already on screen.
nonisolated struct AlbumShelfCollection: Hashable {
    struct Item: Hashable, Identifiable {
        let album: AlbumID3
        let destination: HomeDestination
        var id: String { album.id }
    }
    let title: String
    let items: [Item]
}
