// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import OSLog

// MARK: - READ BEFORE EDITING — keep observation out of SearchView's body
//
// SearchView is where every .navigationDestination of the Search tab is declared. If its body
// (or one of those destination closures) reads anything observable — an @Observable object, an
// @Query, an @Bindable — the body runs again each time that value changes. Destinations loading
// artwork and SearchHistoryService saving to SwiftData are enough to trigger it.
//
// A new body pass rebuilds every destination closure. When SwiftUI decides the rebuilt value is a
// different view, it throws away the view that is already pushed and inserts a fresh one, and the
// push animation then shows the wrong page on top.
//
// That bug has come back FIVE times. Please don't make it six.
//
// AUDIT (2026-05-27): the @Query in SearchHistoryListView is a confirmed source of the cascade.
//
// SearchHistoryListView holds a @Query<SearchHistoryEntry>. That query re-runs on every save of
// mainContext (modelContainer.mainContext), whatever entity the save touched. Two background
// sources were confirmed:
//
//   Source 1: PinService.modelContext *is* mainContext. Any pin or unpin anywhere in the app saves
//   it, the @Query re-runs, SwiftData writes every SearchHistoryEntry property back from the store
//   through the @Observable setters of @Model, and coverArtId / serverId report a change for EVERY
//   entry held in memory.
//
//   Source 2: PlaybackSessionService.savePosition() saves every 5 s during playback on a background,
//   actor-isolated context. SwiftData merges that save into mainContext, causing the same cascade.
//
// On top of that, SearchHistoryService.record() inserting a NEW entry merges into mainContext and
// sets each @Model property through its setter for the first time, so observation fires once per
// new history entry (this one is triggered by the user).
//
// Planned direction (not done here): keep SearchHistoryListView away from mainContext saves by
// giving it its own background context.
//
// Regression 1: historyEntries @Query read in SearchView's body.
//   Fixed by moving it into the SearchHistoryListView child (Option C).
// Regression 2: the @Observable artworkImageCache read inside destination closures.
//   Fixed by having AlbumDetailView read @Environment(ArtworkImageCache.self) itself.
// Regression 3: allFavorites @Query read in SearchView's body.
//   Fixed by moving it into the SearchSongResultsSection child.
// Regression 4: a SearchHistoryEntry @Model used as a .navigationDestination(item:) binding.
//   @Model hashes by ObjectIdentifier; a concurrent SearchHistoryService write refreshes the managed
//   object and can invalidate the reference, so SwiftUI sees a new item and rebuilds the destination.
//   Fixed with SearchHistoryNavTarget, a plain value struct.
// Regression 5: .navigationDestination(item:) used for a page that pushes further pages. iOS
//   re-evaluates the binding-based modifier during nested pushes and tears down and rebuilds the
//   source page even when the item is a stable value. Fixed by always using
//   .navigationDestination(for: Type.self) with a NavigationPath for multi-level flows.
//
// Rules that keep it safe:
// - State observed only by the results UI lives in a child view.
// - Data a destination needs is read by that destination from its own @Environment, never handed
//   in from this body.
// - Navigation items are plain values (struct / enum), never a @Model.
// - A destination that can push further uses .navigationDestination(for:) + NavigationPath, never
//   .navigationDestination(item:).
// - Field focus, query text and the ViewModel belong to SearchTabContent only. Keeping
//   isSearchActive or the search text on the view that owns .navigationDestination rebuilt every
//   destination on focus and caused heavy jank.
//
// PERFORMANCE / REGRESSION GUARD (2026-07):
// No @Query, no @Observable reads and no artwork-cache observation in SearchView.body or in any
// .navigationDestination closure declared here. The destination owner must stay a thin shell; this
// rule has been broken five times with layered pushes as the result, so treat it as non-negotiable.

/// Plain-value copy of a SearchHistoryEntry, pushed onto the navigation path.
/// A struct hashes by its contents, unlike a @Model reference (hashed by ObjectIdentifier), so the
/// destination stays stable while history is written; see the guard comment above.
struct SearchHistoryNavTarget: Hashable {
    let itemId: String
    let itemType: String
    let displayName: String
    let coverArtId: String?
}

private extension SearchHistoryNavTarget {
    /// History record for an artist page opened from search.
    init(artist: ArtistID3) {
        self.init(itemId: artist.id, itemType: "artist", displayName: artist.name, coverArtId: artist.coverArt)
    }

    /// History record for an album page opened from search.
    init(album: AlbumID3) {
        self.init(itemId: album.id, itemType: "album", displayName: album.name, coverArtId: album.coverArt)
    }
}

struct SearchView: View {
    @Binding var path: NavigationPath
    /// Query binding supplied by a parent `.searchable` (macOS / iPad). When absent, the query exists only
    /// inside `SearchTabContent`, so typing and focus never cause this view's destinations to be rebuilt.
    private var externalSearchQuery: Binding<String>?

    @Environment(\.registersHomeDestinations) private var registersHomeDestinations

    init(path: Binding<NavigationPath>) {
        self.init(path: path, parentQuery: nil)
    }

    init(searchQuery: Binding<String>, path: Binding<NavigationPath>) {
        self.init(path: path, parentQuery: searchQuery)
    }

    private init(path: Binding<NavigationPath>, parentQuery: Binding<String>?) {
        _path = path
        externalSearchQuery = parentQuery
    }

    var body: some View {
        // Only destinations are declared here; focus, query and the ViewModel live in SearchTabContent,
        // so focusing the field or typing never re-runs these .navigationDestination closures.
        //
        // Do not read `container` or server state here or inside a destination closure either. Such a read
        // re-runs every destination when the server state changes and rebuilds the pushed page (an empty
        // page, a back button aimed at a removed entry). HistoryRecordingView reads the environment on its
        // own; the guard comment at the top of this file explains why.
        SearchTabContent(path: $path, externalSearchQuery: externalSearchQuery)
            .navigationDestination(for: LibraryBrowseRoute.self) { route in
                LibraryBrowseView(route: route)
            }
            .navigationDestination(for: ArtistID3.self) { artist in
                HistoryRecordingView(visit: SearchHistoryNavTarget(artist: artist)) {
                    ArtistDetailView(artist: artist)
                }
            }
            .navigationDestination(for: AlbumID3.self) { album in
                HistoryRecordingView(visit: SearchHistoryNavTarget(album: album)) {
                    AlbumDetailView(album: album)
                }
            }
            .modifier(SearchHomeDestinationRegistrar(enabled: registersHomeDestinations))
            .navigationDestination(for: SearchHistoryNavTarget.self) { visit in
                HistoryRecordingView(visit: visit) {
                    if visit.itemType == "artist" {
                        ArtistDetailView(artistId: visit.itemId, artistName: visit.displayName, coverArtId: visit.coverArtId)
                    } else {
                        AlbumDetailView(albumId: visit.itemId, albumName: visit.displayName, coverArtId: visit.coverArtId)
                    }
                }
            }
    }
}

// MARK: - History recording wrapper

/// Shows `content` and logs the visit with `searchHistoryService`. Reading `appContainer` here, rather
/// than in `SearchView`'s destination closures, means a server-state change can't make the stack owner's
/// body run again and rebuild the page that is already pushed.
private struct HistoryRecordingView<Content: View>: View {
    let visit: SearchHistoryNavTarget

    @Environment(\.appContainer) private var container
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().task { await recordVisit() }
    }

    /// Stores the visit under the active server; does nothing when no server is selected.
    private func recordVisit() async {
        guard let container, let activeServerId = container.serverState.activeServer?.id.uuidString else { return }
        await container.searchHistoryService.record(
            itemId: visit.itemId,
            itemType: visit.itemType,
            displayName: visit.displayName,
            coverArtId: visit.coverArtId,
            serverId: activeServerId
        )
    }
}

/// Adds the `HomeDestination` handler to Search's stack, unless a parent stack already handles it.
private struct SearchHomeDestinationRegistrar: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.navigationDestination(for: HomeDestination.self) { destination in
                page(for: destination)
            }
        } else {
            content
        }
    }

    /// Search only pushes album, album-grid and artist pages; any other value shows nothing.
    @ViewBuilder
    private func page(for destination: HomeDestination) -> some View {
        switch destination {
        case .zoomAlbum(let route):
            AlbumZoomDestinationView(route: route)
        case .albumCollection(let collection):
            AlbumShelfCollectionView(collection: collection)
        case .album(let album):
            AlbumDetailView(album: album, coverArtId: album.coverArt)
        case let .albumPush(albumId, title, cover, _), let .albumById(albumId, title, _, cover):
            AlbumDetailView(albumId: albumId, albumName: title, coverArtId: cover)
        case .artist(let artist):
            ArtistDetailView(artist: artist)
        case let .artistById(artistId, title, cover), let .artistPush(artistId, title, cover, _):
            ArtistDetailView(artistId: artistId, artistName: title, coverArtId: cover)
        default:
            EmptyView()
        }
    }
}
