// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import Translation
import SwiftSonic
import OSLog
import QuartzCore

extension LyricsView {
    @ViewBuilder
    var loadedContent: some View {
        let lines = viewModel.translatedLyrics
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: lineStackSpacing) {
                    Color.clear
                        .frame(width: 0, height: 0)
                        .frame(maxWidth: .infinity)
                    if viewModel.instrumentalGapAfterIndex == nil,
                       viewModel.hasInstrumentalGap {
                        LyricsInstrumentalGapLeaf(viewModel: viewModel, compactIntro: portraitPlayerChrome)
                            .id("instrumental-gap")
                            .padding(.horizontal, instrumentalGapInset)
                            .frame(maxWidth: .infinity, alignment: gapFrameAlignment)
                    }

                    ForEach(lines.indices, id: \.self) { index in
                        let line = lines[index]
                        if viewModel.shouldHideStandaloneBacking(at: index) {
                            EmptyView()
                        } else {
                            let rowAlign = rowAlignment(at: index)
                            // Measure the layout box outside the row's visual cascade.
                            ZStack(alignment: rowAlign.frame) {
                                LyricsPlaybackLineRow(
                                    viewModel: viewModel,
                                    index: index,
                                    line: line,
                                    showTranslation: settings.isTranslationEnabled && viewModel.isShowingTranslation,
                                    pronunciationText: viewModel.isShowingPronunciation ? line.pronunciationText : "",
                                    prefersPronunciationAsPrimary: largerLyricsText == "pronunciation",
                                    reduceMotion: reduceMotion,
                                    alignment: rowAlign.horizontal,
                                    textAlignment: rowAlign.text,
                                    primaryFontSize: primaryFontSize,
                                    stageEmphasis: wideStage,
                                    iPadStage: iPadStage,
                                    usesSpeakerLayout: viewModel.usesSpeakerLayout && !dynamicTypeSize.isAccessibilitySize,
                                    horizontalInset: phoneLandscape || iPadStage ? 0 : (dockedPanel ? 10 : (density == .compact ? 32 : 16)),
                                    revealsChromeOnTap: consumesLineTapToRevealChrome,
                                    onTap: {
                                        HapticFeedback.lyricTap.trigger()
                                        if consumesLineTapToRevealChrome {
                                            onInteraction?()
                                        } else {
                                            viewModel.userTapped(lineIndex: index)
                                        }
                                    }
                                )
                                .modifier(LyricLineCascadeModifier(motion: lineCascade, row: index,
                                    enabled: allowsLineCascade))
                            }
                            .onGeometryChange(for: LyricScrollMotion.Row.self) { geometry in
                                let frame = geometry.frame(in: .named(LyricScrollMotion.coordinateSpace))
                                return LyricScrollMotion.Row(top: frame.minY, height: frame.height.rounded(.up))
                            } action: { row in
                                scrollMotion.measure(row, at: index)
                                if rowHeights[index] != row.height { rowHeights[index] = row.height }
                            }
                            .onDisappear { scrollMotion.forget(index) }
                            .onScrollVisibilityChange(threshold: 0.01) { visible in
                                if visible { visibleReadingRows.insert(index) }
                                else { visibleReadingRows.remove(index) }
                                if presentationIsVisible != false, !viewModel.followsPlayback, viewModel.followState.isBrowsing,
                                   let first = visibleReadingRows.min() {
                                    viewModel.unsyncedScrollIndex = first
                                }
                            }
                        }

                        if viewModel.instrumentalGapAfterIndex == index,
                           viewModel.hasInstrumentalGap {
                            LyricsInstrumentalGapLeaf(viewModel: viewModel)
                                .id("instrumental-gap")
                                .padding(.horizontal, instrumentalGapInset)
                                .frame(maxWidth: .infinity, alignment: gapFrameAlignment)
                        }
                    }

                    if let songwriters = viewModel.songwritersText {
                        Text(songwriters)
                            .font(.system(size: max(14, primaryFontSize * 0.4), weight: .regular))
                            .foregroundColor(.white.opacity(0.35))
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 24)
                            .id("songwriters")
                    }

                    if settings.isTranslationEnabled, viewModel.showsAutomaticallyGeneratedTranslationAttribution {
                        Label {
                            Text("Automatically generated translation")
                        } icon: {
                            Image(systemName: "sparkles")
                        }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.34))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .transition(.opacity)
                        .id("translation-attribution")
                    }
                }
                // A vertical ScrollView proposes the viewport width, but a stack that
                // only wraps its rows would collapse to the longest lyric and make a
                // trailing-aligned wide player look left-heavy. Fill the viewport so
                // right-aligned lyrics end at the lyric column's margin.
                .frame(maxWidth: .infinity)
                .padding(.top, density == .spacious ? 8 : 40)
                .padding(.bottom, scrollBottomPadding)
                .background(alignment: .topLeading) {
                    LyricScrollProbe(motion: scrollMotion)
                        .frame(width: 0, height: 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .coordinateSpace(name: LyricScrollMotion.coordinateSpace)
            }
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height.rounded(.up)
            } action: { height in
                viewportHeight = height
            }
            .lumaHideScrollEdgeEffects()
            .contentMargins(.bottom, bottomChromeInset, for: .scrollContent)
            .contentMargins(.bottom, bottomChromeInset, for: .scrollIndicators)
            .lumaContentEdgeFade(top: 52, bottom: extendsToBottomEdge ? 24 : (phoneLandscape ? 120 : 88))
            .onScrollPhaseChange { _, phase in
                scrollMotion.updateReaderPhase(phase)
                if phase == .interacting {
                    scrollMotion.stop()
                    lineCascade = LyricLineCascade()
                    chromeScrollTracker.beginDrag()
                    viewModel.userStartedScrolling()
                } else {
                    chromeScrollTracker.endDrag()
                    if phase == .idle { viewModel.userStoppedScrolling() }
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let maximum = max(0, geometry.contentSize.height + geometry.contentInsets.top
                    + geometry.contentInsets.bottom - geometry.containerSize.height)
                return min(max(0, geometry.contentOffset.y + geometry.contentInsets.top), maximum)
            } action: { previous, offset in
                scrollMotion.observeReaderOffset(offset)
                guard let onChromeScroll,
                      let action = chromeScrollTracker.observe(
                        delta: offset - previous, now: CACurrentMediaTime(), isHidden: consumesLineTapToRevealChrome
                      ) else { return }
                onChromeScroll(action)
            }
            .simultaneousGesture(
                TapGesture().onEnded { onInteraction?() }
            )
            .onChange(of: scrollRequest, initial: true) { _, request in
                guard let request else {
                    scrollMotion.stop()
                    if presentationIsVisible == false { lastFollowRequest = nil }
                    return
                }
                follow(request, proxy: proxy)
            }
            .onChange(of: allowsAdaptiveScroll) { _, enabled in
                if enabled, let request = scrollRequest, request == lastFollowRequest,
                   case .line(.some) = request.target {
                    follow(request, proxy: proxy, correctingLayout: true)
                } else if !enabled {
                    scrollMotion.stop()
                }
            }
            .onChange(of: governor.budget.isLowPowerMode) { _, lowPower in
                scrollMotion.updateFrameRate(lowPower: lowPower)
            }
            .onChange(of: reduceMotion) { _, reduced in
                guard reduced, let request = scrollRequest else { return }
                follow(request, proxy: proxy, correctingLayout: true)
            }
            .onDisappear { scrollMotion.stop() }
            .task(id: presentationIsVisible) {
                guard presentationIsVisible != false else { return }
                // The retained ScrollView can discard its offset while hidden. Restore
                // after the presentation layout has materialized even if the line is unchanged.
                await Task.yield()
                guard !Task.isCancelled else { return }
                let openingRequest = scrollRequest
                let openingUnsyncedIndex = viewModel.unsyncedScrollIndex
                restorePresentation(proxy: proxy)
                guard presentationIsVisible == true else { return }
                // Revisit only the original opening target if the retained layout settled late.
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard !Task.isCancelled, scrollRequest == openingRequest,
                      viewModel.unsyncedScrollIndex == openingUnsyncedIndex else { return }
                if let openingRequest, lastScrollLayout != scrollLayout {
                    follow(openingRequest, proxy: proxy, correctingLayout: true)
                } else if openingRequest == nil {
                    restorePresentation(proxy: proxy)
                }
            }
            .task(id: scrollLayout) {
                // Chrome animates the viewport through intermediate heights. Correct
                // the anchor once layout settles, unless a newer scroll already used it.
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard let request = scrollRequest, lastScrollLayout != scrollLayout else { return }
                follow(request, proxy: proxy, correctingLayout: true)
            }
            .onChange(of: viewModel.playerState.pendingSeekPosition) { _, target in
                if let target {
                    viewModel.synchronizeSeekClock(to: target)
                } else {
                    viewModel.synchronizeSeekClock(to: viewModel.playerState.position)
                }
            }
            .task(id: viewModel.followState) {
                guard viewModel.followState == .reacquiringFollow else { return }
                // If already at the target, ScrollView emits no animated/idle
                // phase pair. Still finish the ownership transition deterministically.
                do { try await Task.sleep(for: .milliseconds(550)) }
                catch { return }
                if viewModel.followState == .reacquiringFollow { viewModel.followState = .followingPlayback }
            }
        }
    }

    var lyricsAreLoaded: Bool {
        if case .loaded = viewModel.state { return true }
        return false
    }

    var stateContent: some View {
        Group {
            switch viewModel.state {
            case .loading:
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .empty:
                ContentUnavailableView(
                    "No Lyrics",
                    systemImage: "music.note.list",
                    description: Text("No lyrics are available for this song.")
                )
            case .unsupported:
                LoadFailureView(
                    title: String(localized: "Unsupported Server", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    message: String(localized: "This server doesn’t support lyrics.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            case .error(let message):
                LoadFailureView(
                    title: String(localized: "Unable to Load Lyrics", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    message: message)
            case .loaded:
                loadedContent
                    .transition(.opacity)
            }
        }
        .lumaContentReveal(isReady: lyricsAreLoaded)
    }
}
