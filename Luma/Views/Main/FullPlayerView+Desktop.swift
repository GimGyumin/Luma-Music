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
    func desktopSurfaceStack(
        _ state: PlayerState,
        coverArtId: String,
        isPlaying: Bool,
        showingQueue: Bool
    ) -> some View {
        VStack(spacing: 0) {
            dismissHandleBar.padding(.top, LumaSpacing.s)

            desktopPlayerSurface(
                state,
                coverArtId: coverArtId,
                isPlaying: isPlaying,
                showingQueue: showingQueue
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func desktopPlayerSurface(
        _ state: PlayerState,
        coverArtId: String,
        isPlaying: Bool,
        showingQueue: Bool
    ) -> some View {
        let sidePanelOpen = showLyrics || showingQueue
        let isPhoneLandscape = horizontalSizeClass == .compact && verticalSizeClass == .compact

        GeometryReader { surfaceGeometry in
            let availableWidth = surfaceGeometry.size.width
            let availableHeight = surfaceGeometry.size.height
            let isShortHeight = availableHeight < 760
            let iPad = usesIPadPlayerLayout
            let iPadLayout = IPadNowPlayingLayout(
                width: availableWidth, height: availableHeight
            )

            // Music.app keeps the sleeve large but leaves a stable column for the
            // title, scrubber, transport, volume and output controls beneath it.
            let coverTopInset = iPad ? iPadLayout.coverTopInset : isPhoneLandscape ? 8
                : (isShortHeight ? 24 : max(32, min(72, availableHeight * 0.06)))
            let artToInfoGap: CGFloat = iPad ? iPadLayout.artToInfoGap : isPhoneLandscape ? 8
                : (isShortHeight ? 14 : LumaSpacing.xxxxl - LumaSpacing.s)
            let titleToScrubberGap: CGFloat = iPad ? 18 : isPhoneLandscape ? 4
                : (isShortHeight ? 10 : LumaSpacing.xl)
            let scrubberToTransportGap: CGFloat = iPad ? 8 : isPhoneLandscape ? 4
                : (isShortHeight ? 10 : LumaSpacing.xxl)
            let transportToVolumeGap: CGFloat = iPad ? 20 : isPhoneLandscape ? 4
                : (isShortHeight ? 10 : LumaSpacing.xl)
            let columnGap: CGFloat = iPad ? iPadLayout.columnGap : isPhoneLandscape
                ? LumaSpacing.l
                : max(LumaSpacing.xxl, availableWidth * LumaWideLayout.playerColumnGapFraction)
            let horizontalPadding: CGFloat = iPad ? iPadLayout.horizontalPadding : isPhoneLandscape ? LumaSpacing.l : LumaSpacing.xxxl

            let belowCoverHeight = 46 + 36 + 72 + 36
                + artToInfoGap + titleToScrubberGap + scrubberToTransportGap + transportToVolumeGap
            let coverByWidth = availableWidth * (sidePanelOpen ? 0.42 : 0.46)
            let coverByHeight = availableHeight - coverTopInset - belowCoverHeight - 12
            let coverSize: CGFloat = iPad ? iPadLayout.coverSize : isPhoneLandscape
                ? LumaWideLayout.playerCoverCapCompactHeight
                : max(260, min(coverByWidth, coverByHeight, LumaWideLayout.playerCoverMax))
            let controlsWidth = iPad ? iPadLayout.controlsWidth : coverSize
            let leftColumnWidth = iPad ? controlsWidth : coverSize + 48

            let playerColumn = VStack(spacing: 0) {
                Color.clear
                    .frame(height: coverTopInset)

                fullPlayerCover(id: coverArtId, size: max(700, Int(coverSize * 2)), showsMotion: !sidePanelOpen)
                .aspectRatio(1, contentMode: .fit)
                .frame(width: coverSize, height: coverSize)
                .clipShape(RoundedRectangle(cornerRadius: iPad ? LumaCornerRadius.standard : LumaCornerRadius.large, style: .continuous))
                .shadow(color: .black.opacity(isPlaying ? 0.30 : 0.22),
                        radius: isPlaying ? 28 : 20, y: isPlaying ? 12 : 8)
                // Keep the artwork slot, lyrics and controls fixed while the cover shrinks.
                .scaleEffect(isPlaying ? 1 : (iPad ? Self.playerCoverPausedScale : 0.94))
                .animation(iPad && reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.72), value: isPlaying)
                .trackSkipSwipe(playerState: state)
                .onTapGesture {
                    if sidePanelOpen { closePlayerPanel() }
                    else { toggleArtworkPlayback(state) }
                }
                .accessibilityAddTraits([.isButton])
                .accessibilityLabel(sidePanelOpen ? Text("Now Playing") : Text("Album Artwork"))
                .accessibilityAction {
                    if sidePanelOpen { closePlayerPanel() }
                    else { toggleArtworkPlayback(state) }
                }

                Color.clear
                    .frame(height: artToInfoGap)

                VStack(spacing: 0) {
                    TrackInfoSection(
                        playerState: state,
                        container: container,
                        contentColor: primaryInk,
                        secondaryContentColor: iPad ? .white.opacity(0.76) : secondaryInk,
                        glassTint: vm.glassTint,
                        layout: iPad ? .iPadPlayer : .widePlayer,
                        showLyrics: false,
                        showsTranslateBelowMenu: false,
                        showsFavoriteStar: true,
                        lyricsViewModel: lyricsViewModel
                    )
                    .frame(width: controlsWidth)

                    if !state.isLiveStream {
                        let canSeek = state.isPlaybackAvailable && state.isSeekable
                        ScrubberView(
                            playerState: state,
                            playerService: playbackService,
                            contentColor: primaryInk,
                            secondaryContentColor: iPad ? .white.opacity(0.62) : secondaryInk,
                            widePlayer: true,
                            iPadPlayer: iPad,
                            seekEnabled: !iPad || canSeek,
                            sliderPalette: playerControlPalette
                        )
                        .frame(width: controlsWidth)
                        .padding(.top, titleToScrubberGap)
                        .disabled(!iPad && !canSeek)
                        .opacity(iPad || canSeek ? 1 : 0.4)
                    }

                    PlaybackControlsView(
                        playerState: state,
                        playerService: playbackService,
                        isPlaybackAvailable: state.isPlaybackAvailable,
                        contentColor: primaryInk,
                        secondaryContentColor: secondaryInk,
                        showsShuffleRepeat: !state.isLiveStream,
                        widePlayer: true,
                        iPadPlayer: iPad
                    )
                    .frame(width: controlsWidth)
                    .padding(.top, scrubberToTransportGap)

                    if atmosphereReady, typeSize < .accessibility1 {
                        VolumeSection(
                            contentColor: primaryInk,
                            secondaryContentColor: iPad ? .white.opacity(0.78) : secondaryInk,
                            sliderPalette: playerControlPalette
                        )
                        .frame(width: controlsWidth)
                        .padding(.top, transportToVolumeGap)
                    }
                }
            }
            .frame(width: leftColumnWidth)

            let foldColumns = sidePanelOpen
                ? expandedFoldColumns(in: surfaceGeometry, horizontalPadding: horizontalPadding,
                                      minimumColumnWidth: leftColumnWidth)
                : nil

            HStack(alignment: .top, spacing: foldColumns?.gap ?? columnGap) {
                if !sidePanelOpen { Spacer(minLength: 0) }

                Group {
                    if typeSize.isAccessibilitySize {
                        ScrollView { playerColumn }
                            .frame(width: leftColumnWidth)
                    } else {
                        playerColumn.frame(maxHeight: .infinity, alignment: .top)
                    }
                }
                // iPhone Duo: centre the column in the half before the fold.
                .frame(width: foldColumns?.leadingWidth)

                if showLyrics {
                    desktopLyricsPanel(state)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if showingQueue {
                    desktopQueuePanel(state)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.leading, iPad ? 16 : 0)
                        .padding(.trailing, iPad ? -max(0, horizontalPadding - 20) : 0)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
