// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftSonic
import SwiftUI

struct ArtistIPadCatalogShelves: View {
    let essentials: [AlbumID3]
    let albums: [AlbumID3]
    let singles: [AlbumID3]
    let compilations: [AlbumID3]
    let live: [AlbumID3]
    let placeholderTint: Color

    @State private var albumRouteToken = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.xxxl) {
            releaseShelf("Essential Albums", releases: essentials, side: ArtistIPadLayout.albumArtworkSide)
            releaseShelf("Albums", releases: albums, showsCollection: true)
            releaseShelf("Singles & EPs", releases: singles)
            releaseShelf("Compilations", releases: compilations)
            releaseShelf(String.LocalizationValue(ArtistAlbumCategorizer.Section.live.rawValue), releases: live)
        }
    }

    @ViewBuilder
    private func releaseShelf(
        _ title: String.LocalizationValue,
        releases: [AlbumID3],
        side: CGFloat = ArtistIPadLayout.standardReleaseSide,
        showsCollection: Bool = false
    ) -> some View {
        if !releases.isEmpty {
            let collectionAlbums = showsCollection ? releases : []
            shelf {
                if collectionAlbums.isEmpty {
                    heading(title)
                } else {
                    let collection = AlbumShelfCollection(title: localized(title), items: collectionAlbums.map {
                        .init(album: $0, destination: destination(for: $0))
                    })
                    DetailNavigationLink(destination: .albumCollection(collection)) {
                        heading(title, showsChevron: true)
                    }
                    .buttonStyle(.plain)
                }
            } cards: {
                ForEach(releases) { release in
                    releaseTile(release, side: side)
                        .frame(width: side)
                }
            }
        }
    }

    private func shelf<Header: View, Cards: View>(
        @ViewBuilder header: () -> Header,
        @ViewBuilder cards: () -> Cards
    ) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.m) {
            header()
                .padding(.horizontal, ArtistIPadLayout.pageInset)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: LumaSpacing.xl, content: cards)
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, ArtistIPadLayout.pageInset, for: .scrollContent)
        }
    }

    private func heading(_ title: String.LocalizationValue, showsChevron: Bool = false) -> some View {
        HStack(spacing: LumaSpacing.xs) {
            Text(localized(title))
                .font(.lumaSectionTitle)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.lumaCaption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }

    private func localized(_ title: String.LocalizationValue) -> String {
        String(localized: title, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    private func destination(for album: AlbumID3) -> HomeDestination {
        .albumPush(id: album.id, name: album.name, coverArtId: album.coverArt, token: albumRouteToken)
    }

    private func releaseTile(_ album: AlbumID3, side: CGFloat) -> some View {
        let year = ReleaseDateFormatting.yearOnly(from: album.releaseDate ?? album.originalReleaseDate) ?? album.year
        return DetailNavigationLink(destination: destination(for: album)) {
            ArtistIPadShelfTile(title: album.shownName, year: year) {
                CoverArtView(id: album.coverArt ?? album.id, size: Int(side) * 2, tier: .thumb,
                             fillsFrame: true, placeholderTint: placeholderTint)
            }
        }
        .buttonStyle(.plain)
        .albumLongPressMenu(album)
        .accessibilityIdentifier("artist.album.\(album.id)")
    }
}

private struct ArtistIPadShelfTile<Artwork: View>: View {
    let title: String
    let year: Int?
    @ViewBuilder var artwork: Artwork

    var body: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { artwork }
                .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.standard))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let year {
                    Text(ReleaseDateFormatting.yearLabel(year))
                        .font(.lumaCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}
