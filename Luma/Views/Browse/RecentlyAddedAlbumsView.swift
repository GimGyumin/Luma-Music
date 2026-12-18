// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftSonic
import SwiftUI

/// The newest albums in the library: a grid where there is room, a list otherwise.
struct RecentlyAddedAlbumsView: View {
    @Environment(\.appContainer) private var container
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var page: LibraryPageModel<[AlbumID3]>?
    @Namespace private var albumZoomNamespace

    private var albums: [AlbumID3] { page?.content ?? [] }
    private var isWaiting: Bool { albums.isEmpty && page?.isLoading != false }

    var body: some View {
        Group {
            if isWaiting {
                LoadingStateView()
            } else if albums.isEmpty, let error = page?.error {
                LoadFailureView(title: String(localized: "Unable to Load", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                                error: error) { await load() }
            } else if albums.isEmpty {
                EmptyStateView(systemImage: "clock",
                               title: String(localized: "No Recent Albums", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                               subtitle: String(localized: "Newly added albums will appear here.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            } else if horizontalSizeClass == .regular {
                albumGrid.transition(.opacity)
            } else {
                albumList.transition(.opacity)
            }
        }
        .lumaContentReveal(isReady: !isWaiting)
        .navigationTitle(String(localized: "Recently Added", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .task { await load() }
        .refreshable { await load() }
    }

    private var albumGrid: some View {
        ScrollView {
            // As many covers as fit at any window width, without breakpoints.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 16)], spacing: 24) {
                ForEach(albums) { album in
                    AlbumNavigationLink(album: album, namespace: albumZoomNamespace) { sourceID, namespace in
                        AlbumGridCell(album: album, zoomSourceId: sourceID, zoomNamespace: namespace)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .miniPlayerBottomMargin()
    }

    private var albumList: some View {
        List(albums) { album in
            AlbumNavigationLink(album: album, namespace: albumZoomNamespace) { sourceID, namespace in
                AlbumRow(albumId: album.id, name: album.shownName, artist: album.shownArtist, year: album.year,
                         coverArtId: album.coverArt, zoomSourceId: sourceID, zoomNamespace: namespace)
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomMargin()
    }

    private func load() async {
        guard let library = container?.libraryService else { return }
        let model = page ?? .recentlyAddedAlbums(from: library)
        page = model
        await model.load()
    }
}
