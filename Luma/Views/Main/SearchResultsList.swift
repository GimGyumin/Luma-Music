// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import OSLog

struct SearchResultsList: View {
    let viewModel: SearchViewModel
    let category: SearchCategory
    let query: String
    let showsSuggestions: Bool
    let downloadsOnly: Bool
    let onSuggestion: (String) -> Void
    let onRetry: () async -> Void

    @Environment(\.appContainer) private var container
    @State private var songToAdd: DisplayableSong?
    @State private var creditsSong: DisplayableSong?
    @State private var completedDownloads: Set<String> = []
    @State private var pendingDownloads: Set<String> = []

    private var resultRowInsets: EdgeInsets {
        EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20)
    }
    nonisolated private var rowSeparatorLeading: CGFloat {
        74
    }
    private var suggestionVerticalPadding: CGFloat {
        12
    }
    private var moreButtonSize: CGFloat {
        44
    }

    private var items: [SearchResultItem] {
        let filter: SearchCategory = showsSuggestions && !downloadsOnly ? .all : category
        guard filter != .all else { return viewModel.rankedItems }
        return viewModel.filteredItems.filter {
            switch $0 {
            case .song: filter == .songs
            case .artist: filter == .artists
            case .album: filter == .albums
            case .playlist: filter == .playlists
            }
        }
    }

    var body: some View {
        let rows = items
        List {
            if showsSuggestions {
                ForEach(viewModel.suggestions, id: \.self) { suggestion in
                    Button { onSuggestion(suggestion) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "magnifyingglass")
                                .font(.title2)
                            Text(suggestion)
                                .font(.title3)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, suggestionVerticalPadding)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if viewModel.isLocalOnly && !downloadsOnly {
                Text(String(localized: "Searching downloads and indexed music. The server is unreachable.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .font(.footnote).foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach(rows) { item in
                resultRow(item)
                    .listRowInsets(resultRowInsets)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in rowSeparatorLeading }
            }
            if viewModel.isSearching {
                progressRow
            } else if showsFailurePage(rows) {
                EmptyView()
            } else if let error = viewModel.searchError {
                VStack(spacing: 10) {
                    Text(error.localizedDescription).font(.footnote).foregroundStyle(.secondary)
                    Button("Retry") {
                        Task {
                            if viewModel.searchResults == nil { await onRetry() }
                            else { await viewModel.loadMore(category: category) }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
            } else if viewModel.isIndexing && viewModel.searchResults == nil {
                progressRow
            } else if rows.isEmpty {
                EmptyStateView(systemImage: "magnifyingglass", title: "No results", subtitle: "Try a different search term.")
                    .listRowSeparator(.hidden)
            }
            if viewModel.canLoadMore(category), viewModel.searchError == nil {
                Button {
                    Task { await viewModel.loadMore(category: category) }
                } label: {
                    HStack {
                        Spacer()
                        if viewModel.isLoadingMore { ProgressView() }
                        else { Text(String(localized: "Load More", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) }
                        Spacer()
                    }
                    .padding(.vertical, 14)
                }
                .disabled(viewModel.isLoadingMore)
                .listRowSeparator(.hidden)
                .onAppear { Task { await viewModel.loadMore(category: category) } }
            }
        }
        .listStyle(.plain)
        .overlay {
            if showsFailurePage(rows), let error = viewModel.searchError {
                LoadFailureView(
                    title: String(localized: "Unable to Load", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    error: error) { await onRetry() }
                    .background { PlatformColors.systemBackground }
            }
        }
        .tint(.primary)
        .scrollDismissesKeyboard(.immediately)
        .sheet(item: $songToAdd) { AddToPlaylistSheet(song: $0) }
        .songCreditsSheet($creditsSong)
    }

    /// A search that returned nothing but an error takes the whole page; an error while
    /// loading more keeps the results and its own Retry row.
    private func showsFailurePage(_ rows: [SearchResultItem]) -> Bool {
        viewModel.searchError != nil && !viewModel.isSearching && rows.isEmpty
            && (!showsSuggestions || viewModel.suggestions.isEmpty)
    }

    private var progressRow: some View {
        HStack { Spacer(); ProgressView(); Spacer() }
            .padding(.vertical, 18).listRowSeparator(.hidden)
    }

    @ViewBuilder private func resultRow(_ item: SearchResultItem) -> some View {
        switch item {
        case .song(let song):
            HStack(spacing: 0) {
                Button { play(song) } label: { SearchResultLabel(item: item) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search.song.play.\(song.id)")
                Menu {
                    Button("Play", systemImage: "play.fill") { play(song) }
                    Button {
                        Task { await container?.playerService.playNext(song) }
                    } label: {
                        DestinationMenuLabel.playNext(after: container?.playerState.currentTrack?.shownTitle)
                    }
                    Button {
                        Task { await container?.playerService.addToQueue(song) }
                    } label: {
                        DestinationMenuLabel.addToQueue(systemImage: "text.badge.plus")
                    }
                    Button {
                        songToAdd = song
                    } label: {
                        DestinationMenuLabel.addToPlaylist()
                    }
                    ViewCreditsButton { creditsSong = song }
                    Button(song.isDownloaded || completedDownloads.contains(song.id) ? "Downloaded" : "Download",
                           systemImage: "arrow.down.circle") {
                        guard let container, let serverID = container.serverState.activeServer?.id else { return }
                        pendingDownloads.insert(song.id)
                        Task {
                            defer { pendingDownloads.remove(song.id) }
                            do {
                                try await container.downloadService.download(song: song.asSong(), serverId: serverID)
                                completedDownloads.insert(song.id)
                            } catch {
                                container.toastService.showError(UserFacingError.downloadFailed.displayMessage)
                            }
                        }
                    }
                    .disabled(song.isDownloaded || completedDownloads.contains(song.id) || pendingDownloads.contains(song.id))
                    .accessibilityIdentifier("search.song.download.\(song.id)")

                    Divider()

                    Button {
                        postNavigateToAlbum(track: song)
                    } label: {
                        DestinationMenuLabel(
                            title: String(localized: "Go to Album", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                            subtitle: song.shownAlbumName,
                            systemImage: "square.stack"
                        )
                    }
                    .disabled(song.albumId == nil)
                    .accessibilityIdentifier("search.song.goToAlbum.\(song.id)")

                    Button {
                        postNavigateToArtist(track: song)
                    } label: {
                        DestinationMenuLabel(
                            title: String(localized: "Go to Artist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                            subtitle: song.shownArtist,
                            systemImage: "music.mic"
                        )
                    }
                    .disabled(song.artistId == nil)
                    .accessibilityIdentifier("search.song.goToArtist.\(song.id)")
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: moreButtonSize, height: moreButtonSize).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .tint(.primary)
                .foregroundStyle(.primary)
                .accessibilityLabel(String(localized: "More Options", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                .accessibilityValue(song.isDownloaded || completedDownloads.contains(song.id)
                    ? String(localized: "Downloaded", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale) : song.title)
                .accessibilityIdentifier("search.song.more.\(song.id)")
            }
            .songLongPressMenu(song)
        case .artist(let artist):
            NavigationLink(value: SearchHistoryNavTarget(itemId: artist.id, itemType: "artist", displayName: artist.name, coverArtId: artist.coverArtId)) {
                SearchResultLabel(item: item)
            }
            .accessibilityIdentifier("search.artist.open.\(artist.id)")
        case .album(let album):
            // The route artist rows use. It also records the search history, which
            // took a tap gesture here before and kept the row from opening.
            NavigationLink(value: SearchHistoryNavTarget(itemId: album.id, itemType: "album",
                                                         displayName: album.name, coverArtId: album.coverArtId)) {
                SearchResultLabel(item: item)
            }
            .accessibilityIdentifier("search.album.open.\(album.id)")
            .albumLongPressMenu(id: album.id, name: album.name, artist: album.artist, coverArtId: album.coverArtId)
        case .playlist(let playlist):
            NavigationLink { PlaylistDetailView(playlistId: playlist.id, name: playlist.name) } label: {
                SearchResultLabel(item: item)
            }
            .playlistLongPressMenu(id: playlist.id, name: playlist.name, coverArtId: playlist.coverArtId)
        }
    }

    private func play(_ song: DisplayableSong) {
        let songs = viewModel.songs
        guard let index = songs.firstIndex(where: { $0.id == song.id }) else { return }
        Task {
            do {
                try await container?.playerService.play(tracks: songs, startIndex: index)
            }
            catch { Logger.player.error("[SEARCH] play failed: \(error.logSummary, privacy: .public)") }
        }
    }
}
