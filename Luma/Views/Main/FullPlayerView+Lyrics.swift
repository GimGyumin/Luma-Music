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
    var lyricsViewModel: LyricsViewModel? {
        guard let model = loadedLyricsViewModel, let key = lyricsTrackKey,
              model.songId == key.songID, model.serverId == key.serverID else { return nil }
        return model
    }

    /// Builds and loads the lyrics model for the current song, replacing the previous one.
    func prepareLyricsModel(for state: PlayerState) async {
        guard !Task.isCancelled else { return }
        captureLyricsPresentation()
        loadedLyricsViewModel?.setVisible(false, owner: lyricsVisibilityOwner)
        guard let song = state.currentTrack,
              let activeServerID = container?.serverState.activeServer?.id,
              let lyricsProvider = container?.lyricsService,
              let player = playbackService else {
            loadedLyricsViewModel = nil
            if showLyrics { selectSurface(.player) }
            return
        }
        let model = LyricsViewModel(
            songId: song.id,
            serverId: activeServerID,
            lyricsService: lyricsProvider,
            playerService: player,
            playerState: state,
            match: LyricsMatchInfo(song: song)
        )
        container?.lyricsPresentationState.prepare(model)
        loadedLyricsViewModel = model
        model.setScenePhase(appPhase)
        let lyricsOnScreen = showLyrics
        model.setVisible(lyricsOnScreen, owner: lyricsVisibilityOwner)
        if lyricsOnScreen {
            showLyricsChrome()
        } else {
            // Lyrics are optional for the first frame and used to compete with the
            // decoder and network on a cold restore, so first audio goes first unless
            // the listener opened lyrics themselves.
            await PlaybackStartupGate.waitForFirstAudio(state)
        }
        guard !Task.isCancelled else { return }
        await model.load()
        guard !Task.isCancelled, lyricsViewModel === model else { return }
        if let queuedMode = pendingLyricsMode {
            pendingLyricsMode = nil
            await applyLyricsMode(queuedMode, to: model)
        } else if openWithLyrics, !appliedLyricsMode {
            appliedLyricsMode = true
            await applyLyricsMode(openWithLyricsMode, to: model)
        }
        // A slow request may land after the listener moved to the queue; only the
        // lyrics surface falls back automatically.
        guard showLyrics else { return }
        if model.shouldAutoDismissLyrics {
            selectSurface(.player)
        } else {
            model.reconcileTracking()
        }
    }

    @ViewBuilder
    func desktopLyricsPanel(_ state: PlayerState, showsTranslateControl: Bool = true) -> some View {
        Group {
            if let lyricsViewModel {
                LyricsView(viewModel: lyricsViewModel, lineAlignment: usesIPadPlayerLayout ? .leading : .trailing, density: .spacious,
                    wideStage: true,
                    iPadStage: usesIPadPlayerLayout,
                    usesMeasuredScrollAnchor: usesPhoneLandscape,
                    phoneLandscape: usesPhoneLandscape,
                    // iPad/Mac keep the lower chrome fixed while the reader scrolls.
                    // Hiding it changes the safe-area inset, which also changes the
                    // wide player's height-derived artwork size (a zoom on scroll).
                    bottomChromeInset: 0,
                    extendsToBottomEdge: false,
                    onInteraction: nil, onChromeScroll: nil,
                    consumesLineTapToRevealChrome: false,
                    presentationIsVisible: showLyrics)
                    .id(lyricsViewModel.songId)
            } else {
                ContentUnavailableView(
                    "No Lyrics",
                    systemImage: "text.quote",
                    description: Text("Play a song to see lyrics here.")
                )
                .foregroundStyle(secondaryInk)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.trailing, usesPhoneLandscape || usesIPadPlayerLayout ? 0 : LumaSpacing.xxxxl + LumaSpacing.l)
        .overlay(alignment: .topTrailing) {
            if showsTranslateControl,
               let lyricsVM = lyricsViewModel,
               shouldShowLyricsTranslate(lyricsVM) {
                LumaLyricsTranslateButton(
                    lyricsViewModel: lyricsVM,
                    contentColor: primaryInk,
                    buttonSize: usesIPadPlayerLayout ? 40 : 44,
                    iconSize: 17
                )
                .padding(.top, usesIPadPlayerLayout ? 6 : 56)
                .padding(.trailing, usesIPadPlayerLayout ? 0 : 24)
            }
        }
    }

    /// The full player (and its LyricsViewModel) is recreated on every
    /// presentation. Preserve the user's layer choices in the container-owned
    /// session state before the old view model is released.
    func captureLyricsPresentation() {
        guard let loadedLyricsViewModel else { return }
        container?.lyricsPresentationState.capture(from: loadedLyricsViewModel)
    }

    /// Applies a Siri-requested lyric layer after the existing lyrics pipeline
    /// has loaded. Translation generation stays inside LyricsViewModel.
    func applyLyricsMode(_ layer: LumaLyricsViewMode, to model: LyricsViewModel) async {
        switch layer {
        case .translation:
            LyricsTranslationSettings.shared.isTranslationEnabled = true
            guard model.hasStoredTranslation else {
                await model.translateCurrentLyrics()
                return
            }
            model.revealTranslation()
        case .pronunciation:
            model.setPronunciationVisible(true)
        case .lyrics:
            // Plain lyrics (from the mini player, Siri or elsewhere) keep the layer
            // choices restored from the last session; the lyrics menu can still hide them.
            break
        }
    }

    func shouldShowLyricsTranslate(_ lyricsVM: LyricsViewModel) -> Bool {
        lyricsVM.canShowLyricLayers(translationEnabled: LyricsTranslationSettings.shared.isTranslationEnabled)
    }

    func showLyricsChrome() {
        setLyricsChrome(.reveal)
    }

    func setLyricsChrome(_ action: LyricsChromeScrollAction) {
        // Wide iPad/Mac player: the lyric column scrolls inside a fixed
        // safe-area inset. Collapsing the footer here would also re-measure
        // the artwork column and looked like an unwanted zoom.
        guard !usesDesktopDetail else { return }
        let hidden = action == .hide
        guard surface == .lyrics, let lyricsViewModel,
              lyricsViewModel.prefersHiddenChrome != hidden else { return }
        withAnimation(reduceMotion ? nil : LumaAnimation.chrome) {
            lyricsViewModel.prefersHiddenChrome = hidden
        }
    }

    func lyricsChromeTransform(_ hidden: Bool) -> some ViewModifier {
        PlayerLyricsChromeVisibility(hidden: hidden, reduceMotion: reduceMotion)
    }

    @ViewBuilder
    func flowingLyricsContent(
        _ state: PlayerState,
        activeLyrics: LyricsViewModel,
        hideChrome: Bool
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: LumaSpacing.m) {
                Button(action: closePlayerPanel) {
                    Color.clear.frame(width: 64, height: 64).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Now Playing"))
                .matchedGeometryEffect(id: "queueCover", in: queueMorphSpace, isSource: surface == .lyrics)

                TrackInfoSection(
                    playerState: state,
                    container: container,
                    contentColor: primaryInk,
                    secondaryContentColor: secondaryInk,
                    glassTint: vm.glassTint,
                    layout: .lyricsHeader,
                    showLyrics: true,
                    showsTranslateBelowMenu: false,
                    showsCoverThumbnail: false,
                    showsFavoriteStar: true,
                    lyricsViewModel: activeLyrics
                )
                .transition(.identity)
            }
            .padding(.horizontal, LumaSpacing.l)
            .padding(.top, LumaSpacing.xs)
            .padding(.bottom, LumaSpacing.s)

            LyricsView(
                viewModel: activeLyrics,
                bottomChromeInset: hideChrome ? 0 : 8,
                extendsToBottomEdge: hideChrome,
                onInteraction: showLyricsChrome, onChromeScroll: setLyricsChrome,
                consumesLineTapToRevealChrome: hideChrome,
                presentationIsVisible: showLyrics
            )
            // Layout/matched artwork animate at the surface level; rebuilding every word's
            // masks and measurements inside that transaction makes the transition hitch.
            .animation(nil, value: surface)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 8)
            .overlay(alignment: .bottomTrailing) {
                if !hideChrome, shouldShowLyricsTranslate(activeLyrics) {
                    LumaLyricsTranslateButton(
                        lyricsViewModel: activeLyrics,
                        contentColor: primaryInk,
                        buttonSize: 46,
                        iconSize: 16
                    )
                    .padding(.trailing, 28)
                    .padding(.bottom, LumaSpacing.s)
                    .transition(AnyTransition.scale.combined(with: AnyTransition.opacity))
                }
            }
            .animation(reduceMotion ? nil : LumaAnimation.chrome, value: hideChrome)
        }
    }
}
