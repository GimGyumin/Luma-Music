// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// One artist in the "Similar Artists" shelf. Artists in the library use their server artwork and are
/// wrapped in a link by the caller; the others show an external portrait and act as a button.
struct SimilarArtistCell: View {
    let recommendation: SimilarArtistRecommendation
    let externalImageURL: URL?
    let onOutOfLibraryTap: () -> Void
    let sectionVisible: Bool
    let loadImage: () async -> Void

    @Environment(\.appContainer) private var container
    @State private var isOnScreen = false

    private static let portraitSide: CGFloat = 64

    /// Portraits are fetched only for cells the listener can see.
    private var mayLoadArtwork: Bool { sectionVisible && isOnScreen }

    private struct ImageRequest: Equatable {
        let allowed: Bool
        let networkRevision: UInt64
    }

    var body: some View {
        tappableCell
            .onScrollVisibilityChange(threshold: 0.15) { isOnScreen = $0 }
            .task(id: ImageRequest(allowed: mayLoadArtwork,
                                   networkRevision: container?.serverState.artworkNetworkRevision ?? 0)) {
                let online = container?.serverState.isOnline == true
                guard mayLoadArtwork, online, externalImageURL == nil else { return }
                await loadImage()
            }
    }

    @ViewBuilder
    private var tappableCell: some View {
        if recommendation.inLibrary {
            cell
        } else {
            Button(action: onOutOfLibraryTap) { cell }
                .buttonStyle(.plain)
        }
    }

    private var cell: some View {
        VStack(spacing: LumaSpacing.xs) {
            portrait
                .frame(width: Self.portraitSide, height: Self.portraitSide)
                .clipShape(Circle())
            Text(recommendation.name)
                .font(.lumaCaption)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var portrait: some View {
        if recommendation.inLibrary, let coverId = recommendation.coverArt {
            CoverArtView(id: coverId, size: Int(Self.portraitSide * 2), placeholderSystemImage: "person.fill",
                         loadingEnabled: mayLoadArtwork)
        } else {
            ExternalCoverView(url: externalImageURL) {
                ArtistPlaceholderView(name: recommendation.name, size: Self.portraitSide)
            }
        }
    }
}
