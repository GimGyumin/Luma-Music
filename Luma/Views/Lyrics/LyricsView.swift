// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

import Translation
import SwiftSonic
import OSLog
import QuartzCore

typealias LumaTranslationConfiguration = TranslationSession.Configuration

/// How densely lyric lines pack in the viewport.
enum LyricsViewportDensity: Equatable {
    /// Phone full-player lyrics — tighter stack.
    case compact
    /// Wide / iPad lyrics panel — denser stack, more lines on screen.
    case spacious
}

struct LyricsView: View {
    @Bindable var viewModel: LyricsViewModel

    var lineAlignment: HorizontalAlignment = .leading

    var density: LyricsViewportDensity = .compact

    var wideStage = false

    var iPadStage = false

    var usesMeasuredScrollAnchor = false

    var phoneLandscape = false

    var bottomChromeInset: CGFloat = 0

    var extendsToBottomEdge = false

    var onInteraction: (() -> Void)? = nil

    var onChromeScroll: ((LyricsChromeScrollAction) -> Void)? = nil

    var consumesLineTapToRevealChrome = false

    var presentationIsVisible: Bool? = nil

    var dockedPanel = false

    var portraitPlayerChrome = false

    @State var visibilityOwner = UUID()

    @ObservedObject var settings = LyricsTranslationSettings.shared

    @AppStorage("luma.lyrics.largerText") var largerLyricsText = "lyrics"

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    @Environment(\.dynamicTypeSize) var dynamicTypeSize

    @Environment(\.scenePhase) var scenePhase

    @ScaledMetric(relativeTo: .largeTitle) var scaledPrimarySize: CGFloat = 36

    @ScaledMetric(relativeTo: .body) var scaledDockedSize: CGFloat = 17

    @State var governor = PerformanceGovernor.shared

    @State var translationConfiguration: LumaTranslationConfiguration?

    @State var translationStrategy: LyricsTranslationStrategy = .standard

    @State var translationSourceLanguageCode: String?

    @State var translationEpoch: Int = 0

    @State var lastScrollLayout: LyricLayoutConfiguration?

    @State var lastAutoScrolledIndex: Int?

    @State var viewportHeight: CGFloat = 0

    @State var rowHeights: [Int: CGFloat] = [:]

    @State var visibleReadingRows: Set<Int> = []

    @State var lastFollowRequest: LyricFollowRequest?

    @State var scrollMotion = LyricScrollMotion()

    @State var lineCascade = LyricLineCascade()

    @State var lyricsEnterTrace: PerformanceTrace?

    @State var lyricsFirstRenderTrace: PerformanceTrace?

    @State var chromeScrollTracker = LyricsChromeScrollTracker()

    static let pausedLyricsOpacity = 0.6

    var body: some View {
        ZStack {
            stateContent
                .ignoresSafeArea(.container, edges: extendsToBottomEdge ? .bottom : [])
                .opacity(dimsForPause ? Self.pausedLyricsOpacity : 1)
                .animation(reduceMotion ? nil : LumaAnimation.lyricPlaybackDim, value: dimsForPause)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let message = viewModel.translationErrorMessage {
                HStack(spacing: 12) {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if viewModel.translationErrorOffersStandard {
                        Button(String(localized: "Use Standard Translation", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                            Task { await viewModel.useStandardTranslation() }
                        }
                        .font(.caption)
                        .disabled(viewModel.isTranslating)
                    } else if viewModel.translationErrorCanRetry {
                        Button {
                            Task { await viewModel.translateCurrentLyrics() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isTranslating)
                        .accessibilityLabel(String(localized: "Retry", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    }
                    Button { viewModel.translationErrorMessage = nil } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Dismiss", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                }
                .padding(.horizontal, 16)
                .background(.regularMaterial)
            }
        }
        .onAppear {
            if presentationIsVisible != false { HapticFeedback.prepareLyricTap() }
            viewModel.setScenePhase(scenePhase)
            viewModel.setVisible(presentationIsVisible ?? true, owner: visibilityOwner)
            if lyricsEnterTrace == nil {
                let enter = DiagnosticsCenter.shared.begin(.lyricsScreenEnter)
                let firstRender = DiagnosticsCenter.shared.begin(.lyricsFirstRender)
                lyricsEnterTrace = enter
                lyricsFirstRenderTrace = firstRender
                if viewModel.displayRows.isEmpty {
                    Task { @MainActor in
                        await Task.yield()
                        guard !viewModel.displayRows.isEmpty else { return }
                        firstRender.finish(.success)
                        enter.finish(.success)
                    }
                } else {
                    firstRender.finish(.success)
                    enter.finish(.success)
                }
            }
            if settings.provider == .apple,
               AppleIntelligenceLyricsTranslator.normalizedPrompt(viewModel.effectiveAppleIntelligencePrompt).isEmpty,
               viewModel.isTranslating,
               translationConfiguration == nil {
                let requestID = viewModel.appleTranslationRequestID
                Task { await triggerAppleTranslation(requestID: requestID) }
            }
        }
        .onChange(of: viewModel.displayRows.count) { _, count in
            guard count > 0 else { return }
            lyricsFirstRenderTrace?.finish(.success)
            lyricsEnterTrace?.finish(.success)
            lyricsFirstRenderTrace = nil
            lyricsEnterTrace = nil
        }
        .onChange(of: viewModel.state) { _, state in
            switch state {
            case .empty, .unsupported, .error:
                lyricsFirstRenderTrace?.finish(.failure)
                lyricsEnterTrace?.finish(.failure)
                lyricsFirstRenderTrace = nil
                lyricsEnterTrace = nil
            default:
                break
            }
        }
        .onDisappear {
            lyricsFirstRenderTrace?.finish(.cancelled)
            lyricsEnterTrace?.finish(.cancelled)
            lyricsFirstRenderTrace = nil
            lyricsEnterTrace = nil
            tearDownAppleTranslationSession()
            viewModel.setVisible(false, owner: visibilityOwner)
        }
        .task(id: settings.translationIdentity) {
            await viewModel.refreshTranslationSettingsIfNeeded()
        }
        .onChange(of: settings.translationIdentity) { _, _ in
            tearDownAppleTranslationSession()
        }
        .onChange(of: presentationIsVisible) { _, visible in
            if visible == true { HapticFeedback.prepareLyricTap() }
            if visible == false {
                tearDownAppleTranslationSession()
            }
            viewModel.setVisible(visible ?? true, owner: visibilityOwner)
        }
        .onChange(of: viewModel.isPlaying) { _, _ in
            viewModel.reconcileTracking()
        }
        .onChange(of: viewModel.followsPlayback) { _, _ in
            viewModel.reconcileTracking()
        }
        .onChange(of: scenePhase) { _, phase in
            viewModel.setScenePhase(phase)
        }
        .onChange(of: viewModel.appleTranslationRequestID) { _, requestID in
            guard settings.provider == .apple, viewModel.isTranslating,
                  AppleIntelligenceLyricsTranslator.normalizedPrompt(viewModel.effectiveAppleIntelligencePrompt).isEmpty else { return }
            Task { await triggerAppleTranslation(requestID: requestID) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumaRoutePickerWillPresent)) { _ in
            tearDownAppleTranslationSession()
            viewModel.suspendTranslationForRoutePicker()
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumaRoutePickerDidDismiss)) { _ in
            viewModel.resumeTranslationAfterRoutePickerIfNeeded()
        }
        .translationTask(translationConfiguration) { session in
            let epoch = await MainActor.run { translationEpoch }
            let requestID = await MainActor.run { viewModel.appleTranslationRequestID }
            let requestedStrategy = await MainActor.run { translationStrategy }
            guard viewModel.beginAppleTranslationSession(requestID: requestID) else { return }

            guard settings.provider == .apple,
                  AppleIntelligenceLyricsTranslator.normalizedPrompt(viewModel.effectiveAppleIntelligencePrompt).isEmpty,
                  case .loaded = viewModel.state else {
                viewModel.abandonAppleTranslation()
                return
            }

            let target = targetLanguageCode
            let originalTexts = viewModel.displayRows.map { row -> String in
                guard !row.isSecondaryAgent else { return "" }
                return LyricsLanguage.shouldTranslateRow(row.text, targetCode: target) ? row.text : ""
            }
            let chorusTexts = viewModel.displayRows.map { row -> String in
                guard !row.isSecondaryAgent, !row.backgroundWords.isEmpty else { return "" }
                let chorus = LyricKaraokeText.chorusText(from: row.backgroundWords)
                return LyricsLanguage.shouldTranslateRow(chorus, targetCode: target) ? chorus : ""
            }
            let batchTexts = originalTexts + chorusTexts

            let nonEmptyCount = batchTexts.reduce(0) {
                $0 + ($1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1)
            }
            guard nonEmptyCount > 0 else {
                await viewModel.failAppleTranslation(
                    message: String(localized: "No lyrics need translation.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), requestID: requestID
                )
                return
            }

            let translationService = LyricsTranslationService.shared

            do {
                let translatedTexts = try await translationService.translate(
                    lines: batchTexts,
                    using: session
                )

                try Task.checkCancellation()
                let stillCurrent = await MainActor.run {
                    translationEpoch == epoch && viewModel.appleTranslationRequestID == requestID
                }
                guard stillCurrent else {
                    return
                }

                var finalTranslatedTexts: [String] = []
                for idx in viewModel.displayRows.indices {
                    if idx < translatedTexts.count {
                        let translated = translatedTexts[idx]
                        if translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            finalTranslatedTexts.append("")
                        } else {
                            finalTranslatedTexts.append(translated)
                        }
                    } else {
                        finalTranslatedTexts.append("")
                    }
                }

                let chorusOffset = viewModel.displayRows.count
                let finalChorusTexts = viewModel.displayRows.indices.map { index in
                    let translatedIndex = chorusOffset + index
                    guard translatedTexts.indices.contains(translatedIndex) else { return "" }
                    return translatedTexts[translatedIndex]
                }

                await viewModel.applyAppleTranslation(
                    finalTranslatedTexts,
                    chorusTexts: finalChorusTexts,
                    requestID: requestID,
                    trackID: viewModel.songId
                )
            } catch is CancellationError {
                translationService.debugCancellation(trackID: viewModel.songId)
                await MainActor.run {
                    if translationEpoch == epoch && viewModel.appleTranslationRequestID == requestID {
                        viewModel.abandonAppleTranslation()
                    }
                }
            } catch {
                let stillCurrent = await MainActor.run {
                    translationEpoch == epoch && viewModel.appleTranslationRequestID == requestID
                }
                guard stillCurrent else { return }

                if requestedStrategy != .standard {
                    translationService.debugFallback(trackID: viewModel.songId)
                    await MainActor.run {
                        retryAppleTranslation(after: requestedStrategy)
                    }
                    return
                }

                Logger.lyrics.error("Apple Translation failed: \(error.logSummary, privacy: .public)")
                await viewModel.failAppleTranslation(error: error, requestID: requestID)
            }
        }
    }
}
