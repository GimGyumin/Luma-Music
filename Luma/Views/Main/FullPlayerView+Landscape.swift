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
    @ViewBuilder
    func phoneLandscapeSurface(_ state: PlayerState, coverArtId: String, showingQueue: Bool,
                                       backgroundColor: Color) -> some View {
        if usesPhoneLandscape, landscapeImmersiveArtwork != nil {
            GeometryReader { geometry in
                landscapePlayerColumns(state, coverArtId: coverArtId, showingQueue: showingQueue,
                                       backgroundColor: backgroundColor,
                                       immersiveInsets: surface == .player ? geometry.safeAreaInsets : nil)
            }
        } else {
            landscapePlayerColumns(state, coverArtId: coverArtId, showingQueue: showingQueue,
                                   backgroundColor: backgroundColor)
        }
    }

    private func landscapePlayerColumns(_ state: PlayerState, coverArtId: String, showingQueue: Bool,
                                        backgroundColor: Color, immersiveInsets: EdgeInsets? = nil) -> some View {
        let hideChrome = showLyrics && lyricsViewModel?.prefersHiddenChrome == true
        let isPlaying = state.playbackState.hasPlaybackIntent
        let backdrop = surface == .player ? landscapeImmersiveArtwork : nil
        let refined = immersiveInsets != nil && backdrop != nil
        let brightArtwork = refined && brightDedicatedArtworkBackground != nil
        let ink = LandscapePlayerInk(hasBackdrop: backdrop != nil, refined: refined,
            highContrast: colorSchemeContrast == .increased, brightArtwork: brightArtwork, background: backgroundColor,
            defaultPrimary: primaryInk, defaultSecondary: secondaryInk)
        let sliderPalette = ImmersiveSliderPalette.make(background: backgroundColor, tint: vm.atmosphereMid, usesDarkInk: ink.usesDarkInk)
        return PhoneLandscapePlayerColumns(immersiveImage: backdrop?.image, fallbackColor: backgroundColor,
                                           refinesImmersiveArtwork: refined, prefersDarkImmersiveInk: ink.usesDarkInk,
                                           immersiveSafeAreaInsets: immersiveInsets) {
            Group {
                if let backdrop {
                    LandscapePlayerImmersiveArtwork(image: backdrop.image,
                        motion: playerMotion(immersive: backdrop.resource.kind.isAlbumTall),
                        allowNetwork: motionAllowsNetwork, fitsArtwork: refined, softensBrightEdges: brightArtwork)
                        .scaleEffect(usesIPadPlayerLayout && !isPlaying ? Self.playerCoverPausedScale : 1)
                        .animation(usesIPadPlayerLayout && !reduceMotion ? LumaAnimation.interactive : nil,
                                   value: isPlaying)
                } else {
                    fullPlayerCover(id: coverArtId, size: ArtworkTier.hero.decodePixels, tier: .hero, showsMotion: surface == .player)
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.large, style: .continuous))
                        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
                        .modifier(PlayerArtworkPlaybackModifier(isPlaying: isPlaying, reduceMotion: reduceMotion))
                }
            }
                .trackSkipSwipe(playerState: state)
                .onTapGesture {
                    if surface == .player { toggleArtworkPlayback(state) }
                    else { closePlayerPanel() }
                }
                .accessibilityAddTraits([.isButton])
                .accessibilityAction {
                    if surface == .player { toggleArtworkPlayback(state) }
                    else { closePlayerPanel() }
                }
        } controls: { metrics in
            VStack(spacing: refined ? 12 : 8) {
                TrackInfoSection(
                    playerState: state, container: container,
                    contentColor: .white, secondaryContentColor: ink.artist,
                    glassTint: vm.glassTint, layout: .phoneLandscape, showLyrics: showLyrics,
                    showsTranslateBelowMenu: false, showsFavoriteStar: true,
                    refinedLandscape: refined,
                    refinedLandscapeTitleOffset: typeSize.isAccessibilitySize ? 0 : metrics.immersiveTitleOffset,
                    lyricsViewModel: lyricsViewModel
                )
                .padding(.trailing, refined ? -metrics.immersiveHeaderTrailingOutset : 0)
                .fixedSize(horizontal: false, vertical: true)
                if showLyrics {
                    desktopLyricsPanel(state, showsTranslateControl: false)
                } else if showingQueue {
                    queuePills(state)
                    InlineQueueList(playerState: state, contentColor: primaryInk,
                                    secondaryContentColor: secondaryInk, loadArtwork: true)
                        .environment(\.colorScheme, queueColorScheme)
                        .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: refined ? 7 : 4) {
                            if !state.isLiveStream {
                                ScrubberView(playerState: state, playerService: playbackService,
                                         contentColor: ink.primary, secondaryContentColor: ink.timing,
                                             phoneLandscape: true, refinedLandscape: refined, iPadPlayer: usesIPadPlayerLayout,
                                             sliderPalette: sliderPalette)
                                    .disabled(!state.isPlaybackAvailable || !state.isSeekable)
                                    .padding(.top, refined ? metrics.immersiveScrubberTopInset : 0)
                            }
                            GeometryReader { controls in
                                PlaybackControlsView(playerState: state, playerService: playbackService,
                                                     isPlaybackAvailable: state.isPlaybackAvailable,
                                                     contentColor: ink.primary, secondaryContentColor: ink.secondary,
                                                     compactLayout: true, spreadsTransport: true, refinedLandscape: refined)
                                    .padding(.horizontal, min(36, max(0, (controls.size.width - 176) / 2)))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .frame(height: 64)
                            .padding(.top, refined ? metrics.immersiveTransportTopAdjustment : 0)
                            VolumeSection(contentColor: ink.primary, secondaryContentColor: ink.secondary, refinedLandscape: refined,
                                          sliderTrackHeight: refined ? metrics.immersiveVolumeTrackHeight : nil,
                                          sliderPalette: sliderPalette)
                                .padding(.top, refined ? metrics.immersiveVolumeTopAdjustment : 0)
                        }
                        .frame(maxWidth: refined ? .infinity : nil)
                    }
                    .scrollIndicators(.hidden)
                    .frame(maxHeight: .infinity)
                }
            }
            .padding(.bottom, showLyrics ? 0 : (refined ? 67 : 104))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                BottomToolbar(surface: $surface, isLiveStream: state.isLiveStream,
                              lyricsEnabled: lyricsViewModel?.isLyricsButtonEnabled ?? false,
                              lyricsViewModel: lyricsViewModel,
                              contentColor: ink.primary, secondaryContentColor: ink.secondary,
                              playerState: state, showsRouteName: true, phoneLandscape: true, refinedLandscape: refined,
                              controlPalette: sliderPalette)
                    .overlay(alignment: .trailing) {
                        if showLyrics, let lyricsVM = lyricsViewModel, shouldShowLyricsTranslate(lyricsVM) {
                            LumaLyricsTranslateButton(lyricsViewModel: lyricsVM, contentColor: primaryInk,
                                buttonSize: ImmersivePlayerMetrics.dismissTapHeight)
                                .padding(.trailing, 16 + (ImmersivePlayerMetrics.footerHeight - ImmersivePlayerMetrics.dismissTapHeight) / 2)
                                .offset(y: -(ImmersivePlayerMetrics.footerHeight + ImmersivePlayerMetrics.landscapeTranslationGap))
                        }
                    }
                    .padding(.horizontal, refined ? -metrics.immersiveFooterHorizontalOutset : 0)
                    .padding(.bottom, refined ? 17 : 55)
                    .modifier(lyricsChromeTransform(hideChrome))
            }
        }
        .overlay(alignment: .top) {
            if refined {
                PlayerDismissHandle(contentColor: ink.primary, action: closePlayer)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .top)
                    .contentShape(Rectangle())
                    .padding(.top, 12)
            } else {
                dismissHandleBar.padding(.top, 27)
            }
        }
        .ignoresSafeArea()
        .lumaHiddenStatusBar()
    }
}
