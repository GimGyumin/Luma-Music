// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// An album as Music shows it: the cover first, its songs below.
struct AlbumScreen: View {
    let id: String
    @Environment(WatchStore.self) private var store
    @State private var album: WatchAlbumPage?
    @State private var problem: WatchProblem?
    @State private var list = PagedList<WatchTrack>()
    @State private var isShowingOptions = false

    private var collection: WatchCollection { .album(id: id) }

    var body: some View {
        Group {
            if let album {
                pages(album)
            } else {
                PageStatus(problem: problem, retry: load)
                    .nowPlayingButton()
            }
        }
        .task { await load() }
        .onChange(of: store.staleListRevision) {
            Task { await list.reload(fetch: page) }
        }
    }

    private func pages(_ album: WatchAlbumPage) -> some View {
        DetailPages(artworkID: album.artworkID) {
            store.play(collection)
        } showMore: {
            isShowingOptions = true
        } cover: {
            GeometryReader { area in
                ArtworkSquare(artworkID: album.artworkID)
                    .frame(width: area.size.width * WatchMetrics.coverWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } caption: {
            VStack(spacing: 0) {
                ScrollingLine(text: album.title)
                if let artist = album.artist {
                    Text(artist)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text([album.title, album.artist].compactMap(\.self).joined(separator: ", ")))
        } rows: {
            ForEach(list.elements) { track in
                Button {
                    store.play(collection, track: track)
                } label: {
                    NumberedRow(track: track, isCurrent: track.trackID == store.nowPlaying?.trackID)
                }
                .onAppear { list.loadMoreIfLast(track, fetch: page) }
            }
            ListStatusRow(list: list, emptyTitle: "No Songs") {
                await list.reload(fetch: page)
            }
        }
        .sheet(isPresented: $isShowingOptions) {
            AlbumOptionsScreen(album: album) { self.album?.isFavorite = $0 }
                .environment(store)
        }
    }

    private func load() async {
        guard album == nil else { return }
        problem = nil
        do {
            album = try await store.album(id: id)
            await list.reload(fetch: page)
        } catch {
            guard !Task.isCancelled else { return }
            problem = WatchProblem(error)
        }
    }

    private func page(_ offset: Int) async throws -> WatchPage<WatchTrack> {
        try await store.tracks(.tracks(collection, offset: offset))
    }
}

private struct NumberedRow: View {
    let track: WatchTrack
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: WatchMetrics.rowSpacing) {
            Group {
                if isCurrent {
                    Image(systemName: "speaker.wave.2.fill")
                        .accessibilityLabel(Text("Now Playing"))
                } else {
                    Text(track.index + 1, format: .number)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: WatchMetrics.numberWidth)
            Text(track.title)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: WatchMetrics.menuRowHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// What can be done with an album, in Music's order.
private struct AlbumOptionsScreen: View {
    private enum Page: String, Identifiable {
        case playlists, share
        var id: Self { self }
    }

    let album: WatchAlbumPage
    let favoriteChanged: (Bool) -> Void
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var page: Page?

    private var collection: WatchCollection { .album(id: album.id) }

    var body: some View {
        List {
            OptionsHeader(title: album.title, subtitle: album.artist)
            Button {
                page = .playlists
            } label: {
                OptionCard(title: "Add to Playlist…", icon: .symbol("text.badge.plus"))
            }
            Button {
                dismiss()
                store.play(collection, shuffled: true)
            } label: {
                OptionCard(title: "Shuffle", icon: .symbol("shuffle"))
            }
            // The watch's own queue cannot take more songs.
            if !store.isPlayingOnWatch {
                Button {
                    dismiss()
                    store.enqueue(collection, next: true)
                } label: {
                    OptionCard(title: "Play Next", icon: .symbol("text.line.first.and.arrowtriangle.forward"))
                }
                Button {
                    dismiss()
                    store.enqueue(collection, next: false)
                } label: {
                    OptionCard(title: "Play Later", subtitle: store.nowPlaying?.album,
                               icon: .symbol("text.line.last.and.arrowtriangle.forward"))
                }
            }
            downloadRow
            Button {
                page = .share
            } label: {
                OptionCard(title: "Share Album…", icon: .symbol("square.and.arrow.up"))
            }
            FavoriteCard(subject: .album(id: album.id), isFavorite: album.isFavorite, changed: favoriteChanged)
            if let artistID = album.artistID {
                Button {
                    dismiss()
                    store.path.append(.artist(id: artistID))
                } label: {
                    OptionCard(title: "Go to Artist", icon: .symbol("music.mic"))
                }
            }
        }
        .sheet(item: $page) { page in
            Group {
                switch page {
                case .playlists: PlaylistPicker(subject: .album(id: album.id))
                case .share: ShareScreen(subject: .album(id: album.id), title: album.title)
                }
            }
            .environment(store)
        }
    }

    @ViewBuilder
    private var downloadRow: some View {
        if store.downloads.isComplete(collection) {
            OptionCard(title: "Downloaded", icon: .symbol("checkmark"))
        } else if store.downloads.isDownloading(collection) {
            OptionCard(title: "Downloading", icon: .symbol("arrow.down.circle.dotted"))
        } else {
            Button {
                dismiss()
                Task { await store.downloads.save(collection, title: album.title, artworkID: album.artworkID) }
            } label: {
                OptionCard(title: "Download", icon: .symbol("arrow.down"))
            }
        }
    }
}
