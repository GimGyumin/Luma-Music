// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import AppIntents
import OSLog
import UIKit

extension ArtistDetailView {
    func compactHero(model: ArtistDetailViewModel) -> some View {
        ZStack(alignment: .bottom) {
            artistBackdrop
            VStack(spacing: LumaSpacing.l) {
                artistNameHeading
                artistActions(model: model)
            }
            .padding(.horizontal, LumaSpacing.l)
            .padding(.bottom, LumaSpacing.l)
        }
        .frame(minHeight: heroHeight, alignment: .bottom)
    }

    func wideProfileHeader(model: ArtistDetailViewModel) -> some View {
        let side = ArtistIPadLayout.portraitSide
        return VStack(spacing: LumaSpacing.l) {
            Group {
                if let visiblePortrait {
                    Image(platformImage: visiblePortrait)
                        .resizable()
                        .scaledToFill()
                        .frame(width: side, height: side)
                } else {
                    ArtistPlaceholderView(name: artist.name, size: side)
                }
            }
            .clipShape(Circle())
            .overlay { Circle().strokeBorder(Color.primary.opacity(0.12)) }
            .accessibilityHidden(true)
            .padding(.bottom, LumaSpacing.m)

            artistNameHeading
            artistActions(model: model)
        }
        .padding(.horizontal, ArtistIPadLayout.pageInset)
        .padding(.top, LumaSpacing.xxxl)
        .padding(.bottom, LumaSpacing.xxl)
        .frame(maxWidth: .infinity)
    }

    private var artistNameHeading: some View {
        Text(artist.shownName)
            .font(.system(size: artistTitleSize, weight: .bold))
            .foregroundStyle(heroInk)
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
    }

    private func artistActions(model: ArtistDetailViewModel) -> some View {
        let albums = model.artist?.album ?? artist.album ?? []
        return HStack(spacing: LumaSpacing.xl) {
            // Info — mirrors the favorite star on the right so Play stays centred.
            Button {
                HapticFeedback.light.trigger()
                showBiographySheet = true
            } label: {
                Image(systemName: "info")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(heroInk)
                    .frame(width: 50, height: 50)
                    .background(heroInk.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "About", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))

            // High-contrast Play disc with the glyph cut out of its center.
            Button {
                Task { await playEntireCatalog() }
            } label: {
                Circle()
                    .fill(heroInk)
                    .frame(width: 72, height: 72)
                    .overlay {
                        // Reveal the themed hero through the glyph.
                        Image(systemName: "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .disabled(model.isPlayLoading || albums.isEmpty)
            .accessibilityLabel(String(localized: "Play", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .accessibilityHint(String(localized: "Shuffles this artist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))

            // Smaller favorite star.
            Button {
                toggleArtistFavorite()
            } label: {
                Image(systemName: isArtistFavorite ? "star.fill" : "star")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isArtistFavorite ? .white : heroInk)
                    .frame(width: 50, height: 50)
                    .background(isArtistFavorite ? Color.lumaAccent : heroInk.opacity(0.12),
                                in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(container?.serverState.activeServer == nil)
            .accessibilityLabel(
                isArtistFavorite
                    ? String(localized: "Remove from Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                    : String(localized: "Add to Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )
        }
    }

    private var artistBackdrop: some View {
        GeometryReader { geo in
            let y = geo.frame(in: .scrollView).minY
            let stretch = max(0, y)
            let height = geo.size.height + stretch
            let progress = min(1, max(0, -y / max(1, geo.size.height * 0.72)))
            let blend = progress * progress * (3 - 2 * progress)
            let shift = reduceMotion ? 0 : min(max(0, -y) * 0.12, geo.size.height * 0.09)
            ZStack {
                if let visiblePortrait {
                    Image(platformImage: visiblePortrait).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: height)
                        .offset(y: shift)
                        .transition(.opacity)
                    if appleArtistArtwork == nil, let blurred = portrait?.blurred {
                        Image(decorative: blurred, scale: 1).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: height)
                            .offset(y: shift)
                            .mask(LinearGradient(stops: [
                                .init(color: .black.opacity(0.65 * blend), location: 0),
                                .init(color: .black.opacity(0.65 * blend), location: 0.50 - 0.26 * blend),
                                .init(color: .black, location: 0.83 - 0.15 * blend)
                            ], startPoint: .top, endPoint: .bottom))
                    }
                }
                if let artistMotionSelection {
                    MotionArtworkLayer(
                        selection: artistMotionSelection,
                        allowNetwork: artistMotionAllowsNetwork,
                        isVisible: catalogSheet == nil && !showBiographySheet
                            && presentedExternalArtist == nil,
                        requiresViewportVisibility: false,
                        onPlaybackStopped: {
                            if firstVideoColor?.selection == artistMotionSelection { firstVideoColor = nil }
                        },
                        onFirstFrameColor: { color in
                            withAnimation(reduceMotion ? nil : LumaAnimation.theme) {
                                firstVideoColor = (artistMotionSelection, color)
                            }
                        }
                    )
                        .frame(width: geo.size.width, height: height)
                        .offset(y: shift)
                }
                LinearGradient(stops: [.init(color: pageBackground.opacity(0), location: 0.55 - 0.12 * blend),
                                       .init(color: pageBackground.opacity(0.46), location: 0.77 - 0.08 * blend),
                                       .init(color: pageBackground, location: 0.98 - 0.06 * blend)],
                               startPoint: .top, endPoint: .bottom)
            }
            .lumaContentReveal(isReady: visiblePortrait != nil || artistMotionSelection != nil)
            .frame(width: geo.size.width, height: height)
            .clipped()
            .offset(y: -stretch)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    // MARK: - Body sections (Gate 2)

    /// The most recent release — featured + the hero fallback cover.
    func newestRelease(_ model: ArtistDetailViewModel) -> AlbumID3? {
        model.latestRelease
    }

    func shelfHeading(_ title: String) -> some View {
        Text(String(localized: String.LocalizationValue(title), bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .font(.lumaSectionTitle)
            .foregroundStyle(heroInk)
            .padding(.horizontal, shelfInset)
    }
}
