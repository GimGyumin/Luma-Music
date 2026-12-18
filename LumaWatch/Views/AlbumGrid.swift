// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Albums two across, each cover carrying the music badge.
struct AlbumGrid: View {
    let albums: [WatchItem]
    let open: (WatchItem) -> Void

    private let columns = [
        GridItem(.flexible(), spacing: WatchMetrics.rowSpacing, alignment: .top),
        GridItem(.flexible(), alignment: .top)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: WatchMetrics.rowSpacing) {
            ForEach(albums) { album in
                Button {
                    open(album)
                } label: {
                    AlbumTile(album: album)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct AlbumTile: View {
    let album: WatchItem
    @Environment(WatchStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: WatchMetrics.spacing) {
            ArtworkSquare(artworkID: album.artworkID, showsBadge: true)
            Text(album.title)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .task(id: album.artworkID) {
            await store.loadArtwork(album.artworkID, pixels: WatchMetrics.gridPixels)
        }
    }
}

/// A square cover, or Luma's note on grey while there is none, as on the iPhone.
struct ArtworkSquare: View {
    let artworkID: String?
    /// A system symbol to show in place of the note.
    var placeholderSymbol: String?
    var showsBadge = false
    @Environment(WatchStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        placeholder
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let artworkID, let image = store.artwork[artworkID] {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: WatchMetrics.artworkCornerRadius))
            .overlay(alignment: .bottomTrailing) {
                if showsBadge { badge }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var placeholder: some View {
        if let placeholderSymbol {
            MusicPlaceholderArtwork.background(colorScheme)
                .overlay {
                    GeometryReader { square in
                        Image(systemName: placeholderSymbol)
                            .resizable()
                            .scaledToFit()
                            .padding(square.size.width * WatchMetrics.placeholderInset)
                            .foregroundStyle(MusicPlaceholderArtwork.note(colorScheme))
                    }
                }
        } else {
            MusicPlaceholderArtwork()
        }
    }

    private var badge: some View {
        BeamedNoteShape()
            .fill(.black)
            .frame(width: WatchMetrics.badgeNoteWidth, height: WatchMetrics.badgeNoteHeight)
            .frame(width: WatchMetrics.badgeSize, height: WatchMetrics.badgeSize)
            .background(.white, in: Circle())
            .padding(WatchMetrics.spacing)
    }
}
