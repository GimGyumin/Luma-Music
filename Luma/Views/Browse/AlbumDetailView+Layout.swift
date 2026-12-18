// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import OSLog
import UIKit

extension AlbumDetailContentView {
    // MARK: - Compact (phone) body

    var compactAlbumBody: some View {
        ScrollView {
            LazyVStack(spacing: .zero) {
                let visibleTracks = displaySongs()
                albumHeader(vm: viewModel, songs: visibleTracks)
                    .frame(maxWidth: .infinity)
                    .animation(reduceMotion ? nil : AlbumDetailRevealStage.artwork.animation,
                               value: appleImmersiveArtwork?.resource.kind)
                    .albumSectionReveal(albumContentVisible, stage: .header)
                    .background {
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: AlbumScrollOffsetKey.self,
                                value: geo.frame(in: .named(AlbumScrollCoordinateSpace.name)).minY
                            )
                        }
                    }
                revealedTrackContent(visibleTracks)
            }
        }
        .scrollContentBackground(.hidden)
        .contentMargins(.top, appleTallHeightRatio == nil ? nil : 0, for: .scrollContent)
        // When the related shelf owns the strip behind the player, its own tone is
        // painted there; the system's soft bottom edge is tinted with the page
        // background, so leaving it on lays a lighter band over that tone again.
        .lumaSoftBottomScrollEdge(isHidden: showsMoreByShelf)
        .coordinateSpace(name: AlbumScrollCoordinateSpace.name)
        .onPreferenceChange(AlbumScrollOffsetKey.self) { minY in
            guard viewModel?.acceptsPresentationUpdates != false else { return }
            // minY starts ~0 under the nav bleed; rises negative as the cover scrolls away.
            let distance = max(0, -minY)
            // Only publish a chrome boundary crossing, not every scrolling frame.
            let progress: CGFloat = distance > heroHeight * 0.55 ? 1 : 0
            if navChromeProgress != progress {
                navChromeProgress = progress
            }
        }
        .modifier(AlbumTopBleedModifier(bleed: usesFullBleedArtwork && appleTallHeightRatio == nil))
        .scrollIndicators(.hidden)
    }

    // MARK: - Regular-width iPad

    var wideIPadAlbumBody: some View {
        ScrollView {
            LazyVStack(spacing: .zero) {
                let visibleTracks = displaySongs()
                wideIPadAlbumHeader(for: visibleTracks)
                    .padding(.top, LumaSpacing.xxl)
                    .padding(.bottom, LumaSpacing.xxxl)
                    .albumSectionReveal(albumContentVisible, stage: .header)

                revealedTrackContent(visibleTracks)
            }
            .padding(.horizontal, LumaSpacing.xxxl)
        }
        .scrollContentBackground(.hidden)
        .lumaSoftBottomScrollEdge(isHidden: showsMoreByShelf)
        .accessibilityIdentifier("album.ipad.content")
    }

    private func wideIPadAlbumHeader(for tracks: [DisplayableSong]) -> some View {
        let model = viewModel
        let coverSize = min(LumaWideLayout.heroCoverArtSize, max(1, pageWidth - 2 * LumaSpacing.xxxl))
        let coverHeight = coverSize * (appleTallHeightRatio ?? 1)

        return VStack(alignment: .leading, spacing: LumaSpacing.l) {
            AlbumIPadHeaderLayout(coverSize: CGSize(width: coverSize, height: coverHeight)) {
                // Keep this runtime boundary shallow. Duplicating these views in
                // ViewThatFits overflowed the Swift metadata stack on iPad.
                AnyView(wideAlbumArtwork(edge: coverSize))
                AnyView(albumTitleBlock(vm: model, songs: tracks, alignment: .leading))
                AnyView(albumActionBar(vm: model, songs: tracks, playMaxWidth: LumaAlbumLayout.insetPlayWidth))
            }

            if let notes = model?.albumDescription, !notes.isEmpty {
                albumAboutPreview(notes)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Sidebar layout

    var desktopAlbumBody: some View {
        let visibleTracks = displaySongs()
        return HStack(alignment: .top, spacing: LumaSpacing.xxl) {
            desktopAlbumSidebar(for: visibleTracks)
                .frame(width: LumaWideLayout.detailSidebarWidth, alignment: .top)

            ScrollView {
                LazyVStack(spacing: .zero) {
                    revealedTrackContent(visibleTracks)
                }
                .padding(.trailing, LumaSpacing.l)
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, LumaSpacing.xl)
        .padding(.top, LumaSpacing.l)
    }

    // MARK: - Expanded iPhone canvas (iPhone Duo inner display)

    /// Music on the iPhone Duo inner display: cover, title and play actions
    /// centred in one half, the track list scrolling in the other half beside
    /// the fold. Folding to the outer display returns to `compactAlbumBody`;
    /// the view model and playback state live above both.
    var expandedPhoneAlbumBody: some View {
        let visibleTracks = displaySongs()
        return LumaExpandedDetailSplit {
            LumaExpandedHeaderColumn { region in
                expandedAlbumHeader(for: visibleTracks, region: region)
            }
        } secondary: {
            ScrollView {
                LazyVStack(spacing: .zero) {
                    revealedTrackContent(visibleTracks)
                }
                .padding(.top, LumaSpacing.l)
                .padding(.trailing, LumaSpacing.l)
            }
            .scrollContentBackground(.hidden)
            .lumaSoftBottomScrollEdge(isHidden: showsMoreByShelf)
            .accessibilityIdentifier("album.expanded.tracks")
        }
    }

    private func expandedAlbumHeader(for tracks: [DisplayableSong], region: CGSize) -> some View {
        let model = viewModel
        return VStack(spacing: LumaSpacing.l) {
            wideAlbumArtwork(edge: LumaExpandedCanvas.headerArtworkEdge(for: region))
                .albumSectionReveal(albumContentVisible, stage: .header)

            Group {
                albumTitleBlock(vm: model, songs: tracks, alignment: .center)
                albumActionBar(vm: model, songs: tracks, playMaxWidth: LumaAlbumLayout.insetPlayWidth)

                if let notes = model?.albumDescription, !notes.isEmpty {
                    albumAboutPreview(notes)
                }
            }
            .albumSectionReveal(albumContentVisible, stage: .header)
        }
        .frame(maxWidth: .infinity)
    }

    private func desktopAlbumSidebar(for tracks: [DisplayableSong]) -> some View {
        let model = viewModel
        return VStack(alignment: .leading, spacing: LumaSpacing.l) {
            wideAlbumArtwork(edge: LumaWideLayout.heroCoverArtSize)
                .albumSectionReveal(albumContentVisible, stage: .header)

            Group {
                albumTitleBlock(vm: model, songs: tracks, alignment: .leading)
                albumActionBar(vm: model, songs: tracks, playMaxWidth: .infinity)

                if let notes = model?.albumDescription, !notes.isEmpty {
                    albumAboutPreview(notes)
                }
            }
            .albumSectionReveal(albumContentVisible, stage: .header)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func wideAlbumArtwork(edge: CGFloat) -> some View {
        let motion = MotionArtworkLayer(selection: albumMotionSelection, allowNetwork: albumMotionAllowsNetwork)
        let artworkCorners = RoundedRectangle(cornerRadius: LumaCornerRadius.large)
        return Group {
            if let appleImmersiveImage {
                Image(platformImage: appleImmersiveImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: edge, height: edge * (appleTallHeightRatio ?? 1))
                    .overlay { motion }
                    .clipShape(artworkCorners)
                    .mask {
                        if appleTallHeightRatio != nil { AlbumTallArtworkMask.gradient }
                        else { Color.white }
                    }
                    .accessibilityLabel(Text(albumDisplayName))
                    .accessibilityIdentifier(appleTallHeightRatio != nil ? "album.artwork.tall" : "album.artwork.immersive")
            } else {
                CoverArtView(
                    id: albumCoverId,
                    size: 600,
                    cornerRadius: LumaCornerRadius.large,
                    initialImage: effectiveInitialImage,
                    contentMode: .fill,
                    reveal: albumArtworkReveal
                )
                .frame(width: edge, height: edge)
                .overlay {
                    motion.clipShape(artworkCorners)
                }
                .modifier(AlbumCoverDepth(
                    effects: reduceAlbumTransparency || usesFullBleedArtwork ? nil : nativeAlbumTheme?.artworkVisualEffects,
                    cornerRadius: LumaCornerRadius.large
                ))
            }
        }
        .animation(reduceMotion ? nil : AlbumDetailRevealStage.artwork.animation,
                   value: appleImmersiveArtwork?.resource.kind)
        .overlay(alignment: .bottom) {
            if usesFullBleedArtwork && appleTallHeightRatio == nil {
                LinearGradient(colors: [.clear, atmosphere.pageColor], startPoint: .top, endPoint: .bottom)
                    .frame(height: edge * LumaAlbumLayout.fadedBottomBlend)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .shadow(color: appleTallHeightRatio == nil ? albumArtworkShadow(fallback: .black.opacity(0.35)) : .clear, radius: 24, y: 12)
    }

    /// Every layout shows the same track list and fades it in at the track stage.
    private func revealedTrackContent(_ tracks: [DisplayableSong]) -> some View {
        albumTrackContent(tracks)
            .albumSectionReveal(albumContentVisible, stage: .tracks)
    }

    @ViewBuilder
    private func albumTrackContent(_ tracks: [DisplayableSong]) -> some View {
        let awaitingFirstPayload = viewModel?.isPrimaryContentReady != true && viewModel?.isLoading == true
        if let model = viewModel, !awaitingFirstPayload {
            let serverId = container?.serverState.activeServer?.id ?? UUID()
            Group {
                if tracks.isEmpty {
                    albumEmptyState(model)
                } else {
                    AlbumTrackDivider(color: albumDividerColor ?? headerTextColor.opacity(0.22))
                        .padding(.horizontal, usesWideIPadAlbum ? 0 : LumaSpacing.xl)

                    albumTrackRows(tracks, model: model, serverId: serverId)

                    albumMetadataFooter(vm: model, songs: tracks)
                }

                if !tracks.isEmpty, mode == .full, model.artistId != nil,
                   !(model.otherAlbumVersions.isEmpty && model.moreAlbumsByArtist.isEmpty) {
                    relatedAlbumSections(model)
                }
            }
        } else {
            // The background remains visible while the primary payload arrives.
            EmptyView()
        }
    }

    /// Explains an empty track list: nothing downloaded, a failed load, or a server
    /// album that really has no tracks.
    @ViewBuilder
    private func albumEmptyState(_ model: AlbumDetailViewModel) -> some View {
        if mode == .downloadedOnly {
            EmptyStateView(
                systemImage: "arrow.down.circle",
                title: String(localized: "No Downloaded Tracks", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                subtitle: String(localized: "No tracks from this album have been downloaded.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )
        } else if let loadError = model.error {
            LoadFailureView(
                title: String(localized: "Unable to Load Album", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                error: loadError,
                isPage: false) { await model.load() }
        } else {
            EmptyStateView(
                systemImage: "music.note",
                title: String(localized: "No Tracks", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                subtitle: String(localized: "This album doesn't have any tracks yet.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )
        }
    }

    private func albumTrackRows(
        _ tracks: [DisplayableSong],
        model: AlbumDetailViewModel,
        serverId: UUID
    ) -> some View {
        // Single-track downloads are hidden offline, in the downloads-only view and
        // while the whole album is already being fetched.
        let offersTrackDownload = mode != .downloadedOnly && !model.isOffline && !model.isDownloadingAlbum
        return AlbumSongRows(
            songs: tracks,
            albumId: albumId,
            serverId: serverId,
            albumArtist: model.artistName,
            downloadingIds: model.downloadingIds,
            downloadIndicators: downloadIndicators,
            titleColor: headerTextColor,
            secondaryColor: headerSecondaryColor,
            dividerColor: albumDividerColor,
            accessoryColor: albumBodyColors.map { Color(albumRGB: $0.ink.tertiary) },
            usesWideIPadLayout: usesWideIPadAlbum,
            onTap: { index in
                Task {
                    do {
                        try await container?.playerService.play(tracks: tracks, startIndex: index)
                    } catch {
                        Logger.player.error("[PLAYBACK] play failed: \(error.logSummary, privacy: .public)")
                    }
                }
            },
            onDownload: offersTrackDownload ? { trackID in
                Task { await model.downloadSong(id: trackID) }
            } : nil,
            onRemoveDownload: { trackID in
                Task { try? await container?.downloadService.remove(songId: trackID, serverId: serverId) }
            },
            onAddToPlaylist: { picked in songToAddToPlaylist = picked }
        )
    }

    /// Other editions come first; the other-versions shelf owns the bottom inset
    /// only when no "More by" shelf follows it.
    @ViewBuilder
    private func relatedAlbumSections(_ model: AlbumDetailViewModel) -> some View {
        let versions = model.otherAlbumVersions
        let moreByArtist = model.moreAlbumsByArtist
        if !versions.isEmpty {
            otherVersionsSection(vm: model, ownsBottomInset: moreByArtist.isEmpty)
        }
        if !moreByArtist.isEmpty {
            moreByArtistSection(vm: model)
        }
    }
}

private extension View {
    func albumSectionReveal(_ visible: Bool, stage: AlbumDetailRevealStage) -> some View {
        modifier(AlbumDetailSectionReveal(visible: visible, stage: stage))
    }
}

struct AlbumDetailSectionReveal: ViewModifier {
    let visible: Bool
    let stage: AlbumDetailRevealStage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .animation(reduceMotion ? nil : stage.animation, value: visible)
    }
}

/// Fast loads never flash a spinner. Removing this view cancels its delay and
/// discards its state, so a later retry starts with the quiet backdrop again.
struct AlbumDetailLoadingIndicator: View {
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsSpinner = false

    var body: some View {
        ZStack {
            if showsSpinner {
                ProgressView()
                    .tint(tint)
                    .accessibilityLabel(String(localized: "Loading", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .task {
            do {
                try await Task.sleep(for: .milliseconds(750))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : AlbumDetailRevealStage.artwork.animation) {
                    showsSpinner = true
                }
            } catch { /* The page left or finished loading before the delay. */ }
        }
    }
}
