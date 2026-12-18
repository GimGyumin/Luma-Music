// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import OSLog

/// The account's starred songs, albums and artists, each in its own list section.
struct FavoritesView: View {
    @Environment(\.appContainer) private var container
    @State private var favoritesModel: LibraryPageModel<FavoritesContent>?
    @State private var songToAddToPlaylist: DisplayableSong?
    @Namespace private var zoomNamespace

    var body: some View {
        VStack(spacing: 0) {

            Group {
                if let vm = favoritesModel {
                    content(vm)
                        .transition(.opacity)
                } else {
                    LoadingStateView()
                }
            }
        }
        .lumaContentReveal(isReady: favoritesModel.map { !($0.isLoading && $0.content.isEmpty) } ?? false)
        .lumaContentWidth()
        .navigationTitle(String(localized: "Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .navigationBarTitleDisplayModeInline()
        .onAppear {
            if favoritesModel == nil, let library = container?.libraryService {
                favoritesModel = LibraryPageModel.favorites(from: library)
            }
        }
        .task { await favoritesModel?.load() }
    }

    @ViewBuilder
    private func content(_ model: LibraryPageModel<FavoritesContent>) -> some View {
        let nothingYet = model.content.isEmpty
        if nothingYet, model.isLoading {
            LoadingStateView()
        } else if nothingYet, let loadError = model.error {
            LoadFailureView(
                title: String(localized: "Unable to Load Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                error: loadError) { await model.load() }
        } else if nothingYet {
            EmptyStateView(systemImage: "star", title: "No favorites yet", subtitle: "Songs, albums, and artists you favorite will appear here.")
        } else {
            List {
                songsSection(model.content.songs.map { DisplayableSong(from: $0) })
                albumsSection(model.content.albums)
                artistsSection(model.content.artists)
            }
            .listStyle(.plain)
            .refreshable { await model.load() }
            .miniPlayerBottomMargin()
            .sheet(item: $songToAddToPlaylist) { song in
                AddToPlaylistSheet(song: song)
            }
            .transition(.opacity)
        }
    }

    // MARK: - Songs

    @ViewBuilder
    private func songsSection(_ songs: [DisplayableSong]) -> some View {
        if !songs.isEmpty {
            Section {
                quickPlayRow(for: songs)

                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    Button {
                        Task {
                            do {
                                try await container?.playerService.play(tracks: songs, startIndex: index)
                            } catch {
                                Logger.player.error("[PLAYBACK] play failed: \(error.logSummary, privacy: .public)")
                            }
                        }
                    } label: {
                        SongRow(song: song, index: index + 1, showCoverArt: true, isFavorite: true, onAddToPlaylist: { s in songToAddToPlaylist = s })
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(String(localized: "Play", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                }
            } header: {
                Text("Songs")
            }
        }
    }

    /// The Play and Shuffle buttons shown above the favourite songs.
    private func quickPlayRow(for songs: [DisplayableSong]) -> some View {
        HStack(spacing: 12) {
            Button {
                Task { await startPlayback(of: songs, shuffled: false) }
            } label: {
                Label("Play", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
                    .padding(EdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0))
            }
            .favoritesQuickPlayStyle()

            Button {
                Task { await startPlayback(of: songs, shuffled: true) }
            } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .frame(maxWidth: .infinity)
            }
            .favoritesQuickPlayStyle()
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
    }

    /// Plays `songs` from the top, or from a random song with shuffle switched on.
    private func startPlayback(of songs: [DisplayableSong], shuffled: Bool) async {
        guard let container else { return }
        let firstIndex = shuffled ? (songs.indices.randomElement() ?? 0) : 0
        try? await container.playerService.play(tracks: songs, startIndex: firstIndex)
        if shuffled, !container.playerState.isShuffled {
            await container.playerService.toggleShuffle()
        }
    }

    // MARK: - Albums and artists

    @ViewBuilder
    private func albumsSection(_ favouriteAlbums: [AlbumID3]) -> some View {
        if !favouriteAlbums.isEmpty {
            Section {
                ForEach(favouriteAlbums) { entry in
                    AlbumNavigationLink(album: entry, namespace: zoomNamespace) { sourceID, namespace in
                        AlbumRow(albumId: entry.id, name: entry.shownName, artist: entry.shownArtist,
                                 year: entry.year, coverArtId: entry.coverArt,
                                 zoomSourceId: sourceID, zoomNamespace: namespace)
                    }
                }
            } header: {
                Text("Albums")
            }
        }
    }

    @ViewBuilder
    private func artistsSection(_ favouriteArtists: [ArtistID3]) -> some View {
        if !favouriteArtists.isEmpty {
            Section {
                ForEach(favouriteArtists) { entry in
                    NavigationLink(value: HomeDestination.artistById(id: entry.id, name: entry.name, coverArtId: entry.coverArt)) {
                        ArtistRow(artist: entry)
                    }
                    .artistLongPressMenu(entry)
                }
            } header: {
                Text("Artists")
            }
        }
    }
}

private extension View {
    /// White bordered look shared by the Play and Shuffle buttons.
    func favoritesQuickPlayStyle() -> some View {
        buttonStyle(.bordered)
            .tint(.white)
            .foregroundStyle(.white)
    }
}
