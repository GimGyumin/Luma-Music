// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import AppIntents
import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import AVKit
import AVFoundation

extension FullPlayerView {
    /// Player, lyrics and queue share this entire hierarchy. Only upper content
    /// visibility changes; the seek/transport/volume/output views stay mounted.
    func portraitPlayer(_ state: PlayerState, coverArtId: String, backgroundColor: Color) -> some View {
        GeometryReader { geometry in
            let top = geometry.safeAreaInsets.top
            let bottom = geometry.safeAreaInsets.bottom
            let size = CGSize(width: geometry.size.width, height: geometry.size.height + top + bottom)
            let artworkTopFill = brightDedicatedArtworkBackground
            let metrics = ImmersivePlayerMetrics(size: size, topInset: top, bottomInset: bottom,
                                                brightArtwork: artworkTopFill != nil)
            let hideChrome = showLyrics && (lyricsViewModel?.prefersHiddenChrome == true)
            let lowerEdge = container?.artworkImageCache.preparedPalette(for: coverArtId)?.edgeAnalysis?.packedBottomBackground
            // The standard player sits on the flat page; the immersive sleeve
            // keeps deriving its controls from the sleeve's lower edge.
            let sliderBackground = immersiveArtworkEnabled
                ? (container?.artworkImageCache.preparedPalette(for: coverArtId)?.edgeAnalysis?.bottomBackground
                    ?? vm.atmosphereBottom)
                : vm.playerPageMid
            let sliderPalette = ImmersiveSliderPalette.make(background: sliderBackground, tint: vm.atmosphereMid)
            ImmersivePlayerControlsLayout(topInset: top, bottomInset: bottom, expandedPanel: hideChrome,
                panelBottomSpacing: surface == .queue ? 0 : LumaSpacing.l,
                panelTopLift: ImmersivePlayerMetrics.panelLift(for: surface)) {
                TrackInfoSection(
                    playerState: state, container: container,
                    contentColor: ImmersivePlayerInk.primary,
                    secondaryContentColor: dedicatedArtworkInk(1, background: backgroundColor,
                        fallback: sliderPalette.artist),
                    glassTint: vm.glassTint, layout: .immersivePortrait,
                    showsFavoriteStar: true, lyricsViewModel: lyricsViewModel,
                    favoriteActiveColor: ImmersivePlayerInk.primary
                )
                .dynamicTypeSize(...DynamicTypeSize.large)
                .animation(reduceMotion ? PortraitPlayerSurfaceMotion.reduced : PortraitPlayerSurfaceMotion.header) {
                    $0.opacity(surface == .player ? 1 : 0)
                }
                .allowsHitTesting(surface == .player)
                .accessibilityHidden(surface != .player)
                ZStack {
                    if !state.isLiveStream {
                        ScrubberView(playerState: state, playerService: playbackService,
                            contentColor: ImmersivePlayerInk.controls,
                            secondaryContentColor: ImmersivePlayerInk.timing,
                            immersivePortrait: true,
                            sliderPalette: sliderPalette,
                            playerSurface: surface)
                            // Music's player chrome keeps one size at every text
                            // setting (20 pt title/artist measured at xLarge).
                            .dynamicTypeSize(...DynamicTypeSize.large)
                            .animation(reduceMotion ? nil : LumaAnimation.trackChange, value: sliderPalette)
                            .disabled(!state.isPlaybackAvailable || !state.isSeekable)
                            .opacity(state.isPlaybackAvailable && state.isSeekable ? 1 : 0.4)
                    }
                }
                .modifier(lyricsChromeTransform(hideChrome))
                PlaybackControlsView(playerState: state, playerService: playbackService,
                    isPlaybackAvailable: state.isPlaybackAvailable, contentColor: ImmersivePlayerInk.primary,
                    secondaryContentColor: ImmersivePlayerInk.controls, spreadsTransport: true, phonePortraitControls: true)
                    .modifier(lyricsChromeTransform(hideChrome))
                VolumeSection(contentColor: ImmersivePlayerInk.controls,
                    secondaryContentColor: ImmersivePlayerInk.controls,
                    immersivePortrait: true,
                    sliderPalette: sliderPalette)
                    .animation(reduceMotion ? nil : LumaAnimation.trackChange, value: sliderPalette)
                    .modifier(lyricsChromeTransform(hideChrome))
                BottomToolbar(surface: $surface, isLiveStream: state.isLiveStream,
                    lyricsEnabled: lyricsViewModel?.isLyricsButtonEnabled ?? false,
                    lyricsViewModel: lyricsViewModel, translateEnabled: false,
                    contentColor: ImmersivePlayerInk.primary,
                    secondaryContentColor: ImmersivePlayerInk.controls,
                    playerState: state, showsRouteName: true, phonePortrait: true,
                    controlPalette: sliderPalette, animatesPortraitLayers: true)
                    .animation(reduceMotion ? nil : LumaAnimation.trackChange, value: sliderPalette)
                    .modifier(lyricsChromeTransform(hideChrome))
                portraitPanels(state, hideChrome: hideChrome)
            }
            .frame(width: size.width, height: size.height)
            .background {
                ZStack {
                    ZStack {
                        if showsImmersivePlayer {
                            ImmersiveNowPlayingBackground(coverArtId: coverArtId,
                                initialImage: dedicatedArtwork?.image ?? playerCoverImage(for: coverArtId),
                                fallbackColor: backgroundColor, metrics: metrics,
                                lowerEdgeRGB: dedicatedArtwork == nil ? lowerEdge : nil,
                                showsArtwork: false, artworkHeightRatio: dedicatedArtwork?.heightRatio ?? 1,
                                artworkTopFill: artworkTopFill)
                                .transition(.opacity)
                        }
                    }
                    .animation(isWaitingForDedicatedArtwork ? nil
                               : (reduceMotion ? PortraitPlayerSurfaceMotion.reduced : PortraitPlayerSurfaceMotion.queue),
                               value: showsImmersivePlayer)
                    PortraitPlayerMovingCover(coverArtID: coverArtId, initialImage: playerCoverImage(for: coverArtId),
                        metrics: metrics, surface: surface, immersive: immersiveArtworkEnabled,
                        playing: state.playbackState.hasPlaybackIntent, reduceMotion: reduceMotion,
                        lowerEdgeRGB: dedicatedArtwork == nil ? lowerEdge : nil, dedicatedArtwork: dedicatedArtwork,
                        waitsForArtwork: isWaitingForDedicatedArtwork,
                        motion: playerMotion(immersive: immersiveArtworkEnabled),
                        motionAllowsNetwork: motionAllowsNetwork, showsEmptyArtwork: !hasPlaybackItem)
                }
            }
            .overlay {
                if surface == .player && !immersiveArtworkEnabled {
                    let frame = metrics.standardArtworkFrame
                    Color.clear
                        .frame(width: size.width, height: frame.height)
                        .contentShape(Rectangle())
                        .trackSkipSwipe(playerState: state)
                        .accessibilityHidden(true)
                        .position(x: frame.midX, y: frame.midY) // grid: ok match the existing swipe slot
                }
            }
            .offset(y: -top)
        }
        .overlay(alignment: .top) { dismissHandleBar.padding(.top, ImmersivePlayerMetrics.portraitHandleTopPadding) }
        .preferredColorScheme(.dark)
    }

    private func portraitPanels(_ state: PlayerState, hideChrome: Bool) -> some View {
        let showingQueue = isQueueVisible(state)
        let showsHeader = showingQueue || (showLyrics && lyricsViewModel != nil)
        let fade = reduceMotion ? PortraitPlayerSurfaceMotion.reduced : PortraitPlayerSurfaceMotion.header
        return VStack(alignment: .center, spacing: 0) {
            portraitPanelHeader(state)
                .animation(fade) { $0.opacity(showsHeader ? 1 : 0) }
                .allowsHitTesting(showsHeader)
                .accessibilityHidden(!showsHeader)

            ZStack {
                if let lyricsViewModel {
                    LyricsView(viewModel: lyricsViewModel, bottomChromeInset: hideChrome ? 0 : LumaSpacing.s,
                        extendsToBottomEdge: hideChrome, onInteraction: showLyricsChrome, onChromeScroll: setLyricsChrome,
                        consumesLineTapToRevealChrome: hideChrome, presentationIsVisible: showLyrics, portraitPlayerChrome: true)
                        .id(lyricsViewModel.songId)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .animation(reduceMotion ? PortraitPlayerSurfaceMotion.reduced : PortraitPlayerSurfaceMotion.lyrics) {
                            $0.opacity(showLyrics ? 1 : 0)
                                .blur(radius: showLyrics || reduceMotion ? 0 : PortraitPlayerSurfaceMotion.lyricsBlur)
                                .offset(y: showLyrics || reduceMotion ? 0 : PortraitPlayerSurfaceMotion.lyricsTravel) // grid: ok transient lyric motion
                        }
                        .overlay(alignment: .bottomLeading) {
                            if showLyrics, !hideChrome, shouldShowLyricsTranslate(lyricsViewModel) {
                                let diameter = ImmersivePlayerMetrics.lyricsTranslationDiameter
                                let tapSize = ImmersivePlayerMetrics.lyricsTranslationTapSize
                                LumaLyricsTranslateButton(lyricsViewModel: lyricsViewModel,
                                    contentColor: ImmersivePlayerInk.primary,
                                    buttonSize: tapSize, iconSize: 16, glassDiameter: diameter)
                                    .padding(.leading, LumaSpacing.xxxl - (tapSize - diameter) / 2)
                                    .padding(.bottom, LumaSpacing.s)
                            }
                        }
                        .allowsHitTesting(showLyrics)
                        .accessibilityHidden(!showLyrics)
                }
                ZStack {
                    if showingQueue {
                        VStack(spacing: 0) {
                            queuePills(state)
                                .padding(.horizontal, LumaSpacing.xxxl)
                                .padding(.top, 12)
                            InlineQueueList(playerState: state, contentColor: ImmersivePlayerInk.primary,
                                secondaryContentColor: playerControlPalette.artist, loadArtwork: showingQueue,
                                compactPhoneLayout: true)
                                .environment(\.playbackVisualsPresented, showingQueue)
                                .padding(.top, 3)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: LumaSpacing.s)))
                    }
                }
                .animation(reduceMotion ? PortraitPlayerSurfaceMotion.reduced : PortraitPlayerSurfaceMotion.queue,
                           value: showingQueue)
                .allowsHitTesting(showingQueue)
                .accessibilityHidden(!showingQueue)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .allowsHitTesting(surface != .player)
        .accessibilityHidden(surface == .player)
    }

    private func portraitPanelHeader(_ state: PlayerState) -> some View {
        HStack(spacing: LumaSpacing.m) {
            Button(action: closePlayerPanel) {
                Color.clear
                    .frame(width: ImmersivePlayerMetrics.panelHeaderSide, height: ImmersivePlayerMetrics.panelHeaderSide)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: ImmersivePlayerMetrics.panelHeaderSide, height: ImmersivePlayerMetrics.panelHeaderSide)
            .accessibilityLabel(Text("Now Playing"))
            TrackInfoSection(playerState: state, container: container,
                contentColor: ImmersivePlayerInk.primary, secondaryContentColor: playerControlPalette.artist,
                glassTint: vm.glassTint, layout: .lyricsHeader, showsTranslateBelowMenu: false,
                showsCoverThumbnail: false, showsFavoriteStar: true, lyricsViewModel: lyricsViewModel)
        }
        .padding(.leading, LumaSpacing.xxxl)
        .padding(.trailing, 26)
        .frame(height: ImmersivePlayerMetrics.panelHeaderSide)
    }

    /// One stable overlay for player, lyrics and queue. Surface content can grow
    /// or collapse without moving the output picker, selection circles or labels.
    func portraitFooter(_ state: PlayerState) -> some View {
        GeometryReader { geometry in
            let hideChrome = showLyrics && (lyricsViewModel?.prefersHiddenChrome == true)
            let sliderPalette = ImmersiveSliderPalette.make(background: vm.atmosphereBottom, tint: vm.atmosphereMid)
            PortraitPlayerFooterLayout(topInset: geometry.safeAreaInsets.top,
                                       bottomInset: geometry.safeAreaInsets.bottom) {
                BottomToolbar(
                    surface: $surface, isLiveStream: state.isLiveStream,
                    lyricsEnabled: lyricsViewModel?.isLyricsButtonEnabled ?? false,
                    lyricsViewModel: lyricsViewModel, translateEnabled: false,
                    contentColor: usesImmersivePortraitLayout ? ImmersivePlayerInk.primary : primaryInk,
                    secondaryContentColor: usesImmersivePortraitLayout ? ImmersivePlayerInk.controls : secondaryInk,
                    playerState: state, phonePortrait: true,
                    controlPalette: sliderPalette
                )
                .animation(reduceMotion ? nil : LumaAnimation.trackChange, value: sliderPalette)
                .modifier(lyricsChromeTransform(hideChrome))
            }
        }
    }

    /// Fixed-height spacer used between the stacked player sections.
    func flowGap(_ height: CGFloat) -> some View {
        Color.clear.frame(minHeight: height, maxHeight: height)
    }

    func flowingCover(
        _ state: PlayerState,
        coverArtId: String,
        isSource: Bool,
        isPlaying: Bool
    ) -> some View {
        GeometryReader { geo in
            let side = min(
                max(0, geo.size.width - playerCoverHPadding * 2),
                geo.size.height
            )
            let corner = max(12, side * 0.035)
            let restingScale: CGFloat = isSource
                ? (isPlaying ? 1.0 : Self.playerCoverPausedScale)
                : 1.0
            let artSide: CGFloat = isSource ? side : 64
            let artCorner: CGFloat = isSource ? corner : LumaCornerRadius.standard

            fullPlayerCover(id: coverArtId, size: 600, showsMotion: isSource)
                .frame(width: artSide, height: artSide)
                .clipShape(RoundedRectangle(cornerRadius: artCorner, style: .continuous))
                .shadow(color: .black.opacity(isSource ? 0.4 : 0), radius: isPlaying ? 28 : 18, y: isPlaying ? 14 : 10)
                .scaleEffect(restingScale)
                .animation(
                    reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84),
                    value: isPlaying
                )
                .matchedGeometryEffect(id: "queueCover", in: queueMorphSpace, isSource: isSource)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }
}
