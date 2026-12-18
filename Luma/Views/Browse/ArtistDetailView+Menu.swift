// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AppIntents
import SwiftSonic
import SwiftUI

extension ArtistDetailView {
    /// Lets Siri AI resolve “this artist” while the artist page is on screen.
    var onscreenEntityIdentifier: EntityIdentifier? {
        guard #available(iOS 27.0, macOS 27.0, *) else { return nil }
        return OnscreenEntityAnnotation.artistIdentifier(
            id: artist.id,
            name: artist.name,
            serverId: container?.serverState.activeServer?.id
        )
    }

    func toggleArtistFavorite() {
        container?.toggleFavorite(.artist, id: artist.id, isFavorite: isArtistFavorite)
    }

    // MARK: - More menu

    var artistMoreMenu: some View {
        Menu {
            Button { playInstantMix(container: container, itemID: artist.id, source: .artist) } label: {
                Label(String(localized: "Instant Mix", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "wand.and.stars")
            }
            .disabled(!isOnline)

            Divider()

            HomePinMenuButton(
                pin: HomePin(kind: .artist, id: artist.id, title: artistModel?.artist?.name ?? artist.name,
                             coverID: heroArtworkID),
                limitAlertShown: $isPinLimitAlertPresented
            )
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuOrder(.fixed)
        .accessibilityLabel(String(localized: "More options", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }

    // MARK: - Similar artists

    func relatedArtistsShelf(model: ArtistDetailViewModel) -> some View {
        let sideInset = usesWideIPadProfile ? 0 : LumaSpacing.m
        return VStack(alignment: .leading, spacing: LumaSpacing.s) {
            Text("Similar Artists")
                .font(.lumaSectionTitle)
                .padding(.horizontal, sideInset)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: LumaSpacing.m) {
                    if model.isLoadingSimilarArtists {
                        ForEach(0..<8, id: \.self) { _ in similarArtistPlaceholder }
                    } else {
                        ForEach(model.similarArtists) { similarArtistEntry($0, model: model) }
                    }
                }
                .padding(.horizontal, sideInset)
            }
            .allowsHitTesting(!model.isLoadingSimilarArtists)
        }
        .onScrollVisibilityChange(threshold: 0.10) { similarArtistsVisible = $0 }
    }

    private var similarArtistPlaceholder: some View {
        VStack(spacing: LumaSpacing.xs) {
            SkeletonBlock(width: 64, height: 64, cornerRadius: 32)
            SkeletonBlock(width: 72, height: 10)
        }
        .frame(width: 80)
    }

    private func similarArtistEntry(_ suggestion: SimilarArtistRecommendation, model: ArtistDetailViewModel) -> some View {
        Group {
            if suggestion.inLibrary {
                DetailNavigationLink(destination: HomeDestination.artistPush(
                    id: suggestion.id, name: suggestion.name, coverArtId: nil, token: similarArtistRouteToken
                )) {
                    similarArtistTile(suggestion, model: model)
                }
                .buttonStyle(.plain)
            } else {
                similarArtistTile(suggestion, model: model)
            }
        }
        .frame(width: 80)
    }

    /// Library artists open their page through the surrounding link; the others open
    /// the out-of-library sheet from the cell itself.
    private func similarArtistTile(_ suggestion: SimilarArtistRecommendation, model: ArtistDetailViewModel) -> some View {
        SimilarArtistCell(
            recommendation: suggestion,
            externalImageURL: model.outOfLibraryArtistImages[suggestion.id],
            onOutOfLibraryTap: { presentedExternalArtist = suggestion },
            sectionVisible: similarArtistsVisible,
            loadImage: { await model.loadSimilarArtistImage(suggestion) }
        )
    }
}
