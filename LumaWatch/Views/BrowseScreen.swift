// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Playlists, artists, albums or radio stations.
struct BrowseScreen: View {
    let source: WatchBrowseSource
    /// The artist's name; nil for the top-level lists.
    let title: String?
    @Environment(WatchStore.self) private var store
    @State private var list = PagedList<WatchItem>()

    var body: some View {
        List {
            ForEach(list.elements) { item in
                row(item)
                    .onAppear { list.loadMoreIfLast(item, fetch: page) }
            }
            ListStatusRow(list: list, emptyTitle: emptyTitle) {
                await list.reload(fetch: page)
            }
        }
        .musicTitle(title.map { Text($0) } ?? Text(sourceTitle))
        .nowPlayingButton()
        .task {
            if list.elements.isEmpty { await list.reload(fetch: page) }
        }
    }

    @ViewBuilder
    private func row(_ item: WatchItem) -> some View {
        let label = WatchRow(title: item.title, subtitle: subtitle(of: item), artworkID: item.artworkID,
                             isRound: item.kind == .artist,
                             artworkSize: isShelf ? WatchMetrics.detailArtwork : WatchMetrics.rowArtwork)
        switch item.kind {
        // Stations play at once; the rest open.
        case .album:
            NavigationLink(value: WatchRoute.album(id: item.id)) { label }
                .swipeActions { downloadAction(.album(id: item.id), item) }
        case .station:
            Button { store.playStation(item) } label: { label }
        case .playlist:
            NavigationLink(value: WatchRoute.tracks(.playlist(id: item.id), title: item.title)) { label }
                .swipeActions { downloadAction(.playlist(id: item.id), item) }
        case .artist:
            NavigationLink(value: WatchRoute.artist(id: item.id)) { label }
        }
    }

    /// An artist's own list says when, the others say who.
    private func subtitle(of item: WatchItem) -> String? {
        isShelf ? item.yearText : item.subtitle
    }

    private var isShelf: Bool {
        if case .artistShelf = source { true } else { false }
    }

    private func downloadAction(_ collection: WatchCollection, _ item: WatchItem) -> some View {
        Button("Download", systemImage: "arrow.down.circle") {
            Task { await store.downloads.save(collection, title: item.title, artworkID: item.artworkID) }
        }
        .tint(.blue)
    }

    private var sourceTitle: LocalizedStringKey {
        switch source {
        case .playlists: "Playlists"
        case .artists: "Artists"
        case .recentAlbums: "Recently Added"
        case .recentlyPlayed: "Recently Played"
        case .albums: "Albums"
        case .artistShelf(_, let kind): kind.title
        case .similarArtists: "Similar Artists"
        case .suggestions: "Suggestions"
        case .radio: "Radio"
        case .search: "Search"
        }
    }

    private var emptyTitle: LocalizedStringKey {
        switch source {
        case .playlists: "No Playlists"
        case .artists, .similarArtists: "No Artists"
        case .recentAlbums, .recentlyPlayed, .albums, .artistShelf, .suggestions: "No Albums"
        case .radio: "No Stations"
        case .search: "No Results"
        }
    }

    private func page(_ offset: Int) async throws -> WatchPage<WatchItem> {
        try await store.items(in: source, offset: offset)
    }
}
