// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The songs of a playlist, Favorites or an artist, with Play and Shuffle above them.
struct TrackListScreen: View {
    let collection: WatchCollection
    let title: String?
    @Environment(WatchStore.self) private var store
    @State private var list = PagedList<WatchTrack>()

    var body: some View {
        List {
            if !list.elements.isEmpty {
                PlayButtons {
                    store.play(collection)
                } shuffle: {
                    store.play(collection, shuffled: true)
                } extra: {
                    downloadButton
                }
            }
            ForEach(list.elements) { track in
                Button {
                    store.play(collection, track: track)
                } label: {
                    TrackRow(track: track, isCurrent: track.trackID == store.nowPlaying?.trackID)
                }
                .onAppear { list.loadMoreIfLast(track, fetch: page) }
            }
            ListStatusRow(list: list, emptyTitle: "No Songs") {
                await list.reload(fetch: page)
            }
        }
        .musicTitle(title.map { Text($0) } ?? Text("Favorites"))
        .nowPlayingButton()
        .task {
            if list.elements.isEmpty { await list.reload(fetch: page) }
        }
        .onChange(of: store.staleListRevision) {
            Task { await list.reload(fetch: page) }
        }
    }

    @ViewBuilder
    private var downloadButton: some View {
        if store.downloads.isComplete(collection) {
            Button("Downloaded", systemImage: "checkmark") {}
                .disabled(true)
        } else if store.downloads.isDownloading(collection) {
            ProgressView()
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text("Downloading"))
        } else {
            Button("Download", systemImage: "arrow.down") {
                Task {
                    await store.downloads.save(
                        collection, title: title ?? String(localized: "Favorites"), artworkID: nil)
                }
            }
        }
    }

    private func page(_ offset: Int) async throws -> WatchPage<WatchTrack> {
        try await store.tracks(.tracks(collection, offset: offset))
    }
}
