// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// An artist as Music shows one: the picture first, then the latest release, the top songs, the
/// releases by kind and similar artists.
struct ArtistScreen: View {
    let id: String
    @Environment(WatchStore.self) private var store
    @State private var artist: WatchArtistPage?
    @State private var problem: WatchProblem?
    // Loaded after the page: a server may ask another service for these, which takes a while.
    @State private var topSongs = PagedList<WatchTrack>()
    @State private var similar = PagedList<WatchItem>()
    @State private var isShowingOptions = false

    var body: some View {
        Group {
            if let artist {
                pages(artist)
            } else {
                PageStatus(problem: problem, retry: load)
                    .nowPlayingButton()
            }
        }
        .task { await load() }
    }

    /// The top songs, or everything when the server knows of none.
    private var collection: WatchCollection {
        topSongs.elements.isEmpty ? .artist(id: id) : .topSongs(artistID: id)
    }

    private func pages(_ artist: WatchArtistPage) -> some View {
        DetailPages(artworkID: artist.artworkID) {
            store.play(collection)
        } showMore: {
            isShowingOptions = true
        } cover: {
            // Wide enough to pass behind the clock and the name, as in Music.
            GeometryReader { area in
                ArtworkSquare(artworkID: artist.artworkID, placeholderSymbol: "music.mic")
                    .clipShape(Circle())
                    .frame(width: area.size.width * WatchMetrics.portraitWidth,
                           height: area.size.width * WatchMetrics.portraitWidth)
                    .position(x: area.size.width / 2, y: area.size.height / 2)
            }
        } caption: {
            ScrollingLine(text: artist.name)
                .font(.headline)
        } rows: {
            if let latest = artist.latest {
                Section("Latest Release") { albumRow(latest) }
            }
            if !topSongs.elements.isEmpty { topSongRows }
            ForEach(artist.shelves) { shelf in
                Section {
                    ForEach(shelf.items) { albumRow($0) }
                    if shelf.hasMore {
                        SeeAllButton(route: .browse(.artistShelf(id: id, shelf.kind), title: nil))
                    }
                } header: {
                    Text(shelf.kind.title)
                }
            }
            if !similar.elements.isEmpty {
                Section("Similar Artists") {
                    ForEach(similar.elements) { other in
                        NavigationLink(value: WatchRoute.artist(id: other.id)) {
                            WatchRow(title: other.title, subtitle: nil, artworkID: other.artworkID,
                                     isRound: true, artworkSize: WatchMetrics.detailArtwork)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $isShowingOptions) {
            ArtistOptionsScreen(artist: artist) { self.artist?.isFavorite = $0 }
                .environment(store)
        }
    }

    private var topSongRows: some View {
        Section("Top Songs") {
            ForEach(topSongs.elements.prefix(WatchMetrics.topSongs)) { track in
                Button {
                    store.play(.topSongs(artistID: id), track: track)
                } label: {
                    WatchRow(title: track.title, subtitle: track.artist, artworkID: track.artworkID,
                             artworkSize: WatchMetrics.detailArtwork)
                }
            }
            if topSongs.elements.count > WatchMetrics.topSongs {
                SeeAllButton(route: .tracks(.topSongs(artistID: id), title: String(localized: "Top Songs")))
            }
        }
    }

    private func albumRow(_ album: WatchItem) -> some View {
        NavigationLink(value: WatchRoute.album(id: album.id)) {
            WatchRow(title: album.title, subtitle: album.yearText, artworkID: album.artworkID,
                     artworkSize: WatchMetrics.detailArtwork)
        }
    }

    private func load() async {
        guard artist == nil else { return }
        problem = nil
        do {
            artist = try await store.artist(id: id)
        } catch {
            guard !Task.isCancelled else { return }
            problem = WatchProblem(error)
            return
        }
        // Left out of the page when they cannot be had.
        await topSongs.reload { try await store.tracks(.tracks(.topSongs(artistID: id), offset: $0)) }
        await similar.reload { try await store.items(in: .similarArtists(id: id), offset: $0) }
    }
}

private struct SeeAllButton: View {
    let route: WatchRoute

    var body: some View {
        NavigationLink(value: route) {
            Text("See All")
                .frame(maxWidth: .infinity)
        }
        .listRowBackground(Capsule().fill(.quaternary).padding(.horizontal, WatchMetrics.rowSpacing))
    }
}

private struct ArtistOptionsScreen: View {
    let artist: WatchArtistPage
    let favoriteChanged: (Bool) -> Void
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            OptionsHeader(title: artist.name, subtitle: nil)
            Button {
                dismiss()
                store.play(.artist(id: artist.id), shuffled: true)
            } label: {
                OptionCard(title: "Shuffle", icon: .symbol("shuffle"))
            }
            FavoriteCard(subject: .artist(id: artist.id), isFavorite: artist.isFavorite, changed: favoriteChanged)
        }
    }
}
