// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// What was played and what arrived lately.
struct HomeScreen: View {
    @Environment(WatchStore.self) private var store
    @State private var played = PagedList<WatchItem>()
    @State private var added = PagedList<WatchItem>()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: WatchMetrics.rowSpacing) {
                if isEmpty {
                    status
                } else {
                    section("Recently Played", albums: played.elements)
                    section("Recently Added", albums: Array(added.elements.prefix(WatchMetrics.homeAlbums)))
                }
            }
        }
        .musicTitle(Text("Home"))
        .nowPlayingButton()
        .task {
            if played.elements.isEmpty { await played.reload(fetch: playedPage) }
            if added.elements.isEmpty { await added.reload(fetch: addedPage) }
        }
    }

    private var isEmpty: Bool { played.elements.isEmpty && added.elements.isEmpty }

    @ViewBuilder
    private var status: some View {
        if played.isLoading || added.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
        } else if let problem = added.problem ?? played.problem {
            EmptyMessage(title: problem.title, explanation: problem.explanation)
            Button("Try Again") {
                Task {
                    await played.reload(fetch: playedPage)
                    await added.reload(fetch: addedPage)
                }
            }
        } else {
            EmptyMessage(title: "No Music", explanation: "Music you play in Luma on your iPhone appears here.")
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, albums: [WatchItem]) -> some View {
        if !albums.isEmpty {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            AlbumGrid(albums: albums) { album in
                store.play(.album(id: album.id))
            }
        }
    }

    private func playedPage(_ offset: Int) async throws -> WatchPage<WatchItem> {
        try await store.items(in: .recentlyPlayed, offset: offset)
    }

    private func addedPage(_ offset: Int) async throws -> WatchPage<WatchItem> {
        try await store.items(in: .recentAlbums, offset: offset)
    }
}

/// A centred title and sentence, as Music shows when a screen has nothing.
struct EmptyMessage: View {
    let title: LocalizedStringKey
    let explanation: LocalizedStringKey

    var body: some View {
        VStack(spacing: WatchMetrics.spacing) {
            Text(title)
                .font(.title3)
            Text(explanation)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
