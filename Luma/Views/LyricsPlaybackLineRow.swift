// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic

@MainActor
struct LyricsInstrumentalGapLeaf: View {
    @Bindable var viewModel: LyricsViewModel
    var compactIntro = false
    var body: some View {
        if viewModel.hasInstrumentalGap {
            TimelineView(.animation(minimumInterval: PerformanceGovernor.shared.budget.lyricsRenderInterval,
                paused: !viewModel.isPlaying || !viewModel.isShown || !viewModel.isActive)) { _ in
                let elapsed = viewModel.presentationTimeMs() - viewModel.instrumentalGapStartMs
                let duration = max(1, viewModel.instrumentalGapEndMs - viewModel.instrumentalGapStartMs)
                LyricInstrumentalDotsView(progress: Double(elapsed) / Double(duration),
                    elapsedMs: Double(elapsed), durationMs: Double(duration),
                    isIntro: viewModel.instrumentalGapAfterIndex == nil,
                    allowsMotion: PerformanceGovernor.shared.budget.allowsLyricScrollMotion,
                    compactIntro: compactIntro)
            }
        }
    }
}

@MainActor
struct LyricsPlaybackLineRow: View {
    @Bindable var viewModel: LyricsViewModel
    let index: Int
    let line: TranslatedLyric
    let showTranslation: Bool
    var pronunciationText: String = ""
    var prefersPronunciationAsPrimary: Bool = false
    let reduceMotion: Bool
    var alignment: HorizontalAlignment = .leading
    var textAlignment: TextAlignment = .leading
    var primaryFontSize: CGFloat = 36
    var stageEmphasis: Bool = false
    var iPadStage: Bool = false
    var usesSpeakerLayout: Bool = false
    var horizontalInset: CGFloat = 32
    var revealsChromeOnTap = false
    let onTap: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var followsPlayback: Bool { viewModel.followsPlayback }
    private var canSeek: Bool {
        followsPlayback && viewModel.displayRows.indices.contains(index)
            && viewModel.displayRows[index].startMs != nil
    }
    private var needsReadingContrast: Bool {
        dynamicTypeSize.isAccessibilitySize || colorSchemeContrast == .increased
    }
    private var isSecondary: Bool { viewModel.isSecondaryAgent(at: index) }
    private var isCurrent: Bool { followsPlayback && viewModel.emphasizedLineIndices.contains(index) }
    private var followsWordClock: Bool { isCurrent || viewModel.soundingWordRows.contains(index) }
    /// Only the current line and lines already passed show unsung words dimmed.
    private var dimsUnsungWords: Bool { isCurrent || viewModel.currentLineIndex.map { index < $0 } == true }
    /// Rows whose words fill from the playback clock (TTML or server karaoke cues).
    private var hasWordFill: Bool {
        followsPlayback && (viewModel.lyricDocument?.timing == .word
            || viewModel.hasKaraokePlayback && viewModel.cueLine(at: index)?.cue.isEmpty == false)
    }
    private var currentLineIndex: Int? { viewModel.currentLineIndex }
    private var isWaitingForIntro: Bool {
        viewModel.hasInstrumentalGap && viewModel.instrumentalGapAfterIndex == nil
    }
    private var cueLine: CueLine? { viewModel.cueLine(at: index) }
    private var nextLyricStartMs: Int? { viewModel.nextLyricStartMs(after: index) }
    private var isTTMLWordTiming: Bool { viewModel.lyricDocument?.timing == .word }

    private var frameAlignment: Alignment {
        switch alignment { case .center: return .center; case .trailing: return .trailing; default: return .leading }
    }
    private var scaleAnchor: UnitPoint {
        switch alignment { case .center: return .center; case .trailing: return .trailing; default: return .leading }
    }
    private var resolvedFontSize: CGFloat { isSecondary ? primaryFontSize * 0.82 : primaryFontSize }
    private var secondaryLyricOpacity: Double { isCurrent || needsReadingContrast ? 1 : 0.45 }
    private var speakerSideInset: CGFloat { usesSpeakerLayout ? 64 : 0 }
    private var translationFontSize: CGFloat {
        // Docked lyrics use a 17 pt primary line, so keep its translation legible
        // without making it larger than the line it belongs to.
        max(primaryFontSize < 24 ? 12 : 18, resolvedFontSize * 0.52)
    }
    private var pronunciationIsPrimary: Bool {
        prefersPronunciationAsPrimary
            && !pronunciationText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && pronunciationText != line.originalText
            && !isSecondary
    }
    private var alignedPronunciation: [LyricPronunciationPair] {
        guard !pronunciationText.isEmpty, !pronunciationIsPrimary, !isSecondary,
              viewModel.pronunciationPairs.indices.contains(index) else { return [] }
        return viewModel.pronunciationPairs[index]
    }
    private var emphasisOpacity: Double {
        if needsReadingContrast { return 1 }
        guard followsPlayback else { return 1 }
        if viewModel.isUserScrolling { return isCurrent ? 1 : (isSecondary ? 0.50 : 0.64) }
        if isSecondary { return isCurrent ? 0.84 : 0.44 }
        if isCurrent { return 1 }
        guard let currentLineIndex else { return isWaitingForIntro ? 0.24 : 0.34 }
        switch abs(index - currentLineIndex) {
        case 1: return index > currentLineIndex ? 0.46 : 0.40
        case 2: return 0.32
        default: return 0.24
        }
    }
    private var emphasisScale: CGFloat {
        guard followsPlayback, !viewModel.isUserScrolling, !reduceMotion else { return 1 }
        if stageEmphasis { return isCurrent ? 1.06 : 0.965 }
        return isCurrent ? 1 : 0.985
    }
    /// Active glyphs stay sharp. Browsing restores legibility until follow mode resumes.
    private var emphasisBlur: CGFloat {
        guard !needsReadingContrast, followsPlayback, !viewModel.isUserScrolling, !isCurrent else { return 0 }
        // Every visible non-current row is a separate Gaussian pass on each line
        // change. In Low Power Mode, under heat or during library preparation the
        // depth effect gives way; dimming alone keeps the current line distinct.
        guard LumaPerformance.budget.allowsDecorativeMotion else { return 0 }
        guard let currentLineIndex else { return isWaitingForIntro ? 3 : 0 }
        if iPadStage, !viewModel.isPlaying, index == currentLineIndex - 1 { return 0 }
        if isSecondary { return 1.5 }
        switch abs(index - currentLineIndex) {
        case 1: return index < currentLineIndex ? 2.4 : 2.0
        case 2: return 2.9
        default: return 3.5
        }
    }
    private var lineMotionDuration: TimeInterval? {
        LyricLineMotionPolicy.duration(
            lineStartMs: Int(line.time * 1000),
            nextStartMs: nextLyricStartMs,
            isCurrent: isCurrent,
            reduceMotion: reduceMotion
        )
    }
    private var backingOverlayTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: -4)).combined(with: .scale(scale: 0.985, anchor: .topLeading)),
            removal: .opacity
        )
    }
    private func settledTime(_ words: [LyricDisplayWord]) -> Int {
        let start = words.map(\.startMs).min() ?? 0
        let end = words.map { max($0.endMs, $0.startMs + 280) }.max() ?? cueLine?.end ?? start
        return Int(LyricGlyphMotion.restTime(start: Double(start), end: Double(end)))
    }

    private var lineAnimation: Animation? {
        guard let lineMotionDuration else { return nil }
        // Text timing remains immediate; only the row's emphasis eases into place.
        return .smooth(duration: lineMotionDuration)
    }

    // MARK: - Body

    var body: some View {
        if line.isBlank {
            Spacer().frame(height: max(28, primaryFontSize * 0.85)).id(index)
                .accessibilityHidden(true)
        } else {
            Group {
                if canSeek || revealsChromeOnTap {
                    Button(action: onTap) { rowContent }
                        .buttonStyle(.plain)
                        .accessibilityHint(revealsChromeOnTap ? Text("Show controls") : Text("Seek to this line"))
                } else {
                    rowContent
                        .accessibilityElement(children: .combine)
                }
            }
            .accessibilityValue(isCurrent ? Text("Now Playing") : Text(""))
            .id(index)
        }
    }

    private var rowContent: some View {
        VStack(alignment: alignment, spacing: isSecondary ? 6 : 8) {
            // 1. Lead lyric
            leadLyric

            // 2. Pronunciation
            pronunciationLine

            // 3. Backing overlay
            backingOverlay

            // 4. Main translation
            mainTranslation

            // Reserve backing layout without showing future chorus text. Its clock
            // follows x-bg timestamps, including overlap beyond the lead's end.
            backgroundLine
        }
        .blur(radius: emphasisBlur)
        .animation(reduceMotion || isCurrent ? nil : .easeOut(duration: 0.22), value: emphasisBlur)
        .opacity(emphasisOpacity)
        // A word-filled line switches to current in one step: its unsung words
        // drop to 40 % at once, so a row still fading up would dip below both
        // states and read as the line turning off and on again.
        .animation(isCurrent && hasWordFill ? nil : lineAnimation, value: emphasisOpacity)
        .scaleEffect(emphasisScale, anchor: scaleAnchor)
        .offset(y: isCurrent && !reduceMotion && !viewModel.isUserScrolling ? -2 : 0)
        .animation(lineAnimation, value: currentLineIndex)
        .animation(lineAnimation, value: isCurrent)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: viewModel.isUserScrolling)
        .padding(.horizontal, usesSpeakerLayout ? 18 : horizontalInset)
        .padding(.leading, { if alignment == .trailing { return speakerSideInset }; if isSecondary { return usesSpeakerLayout ? 12 : 20 }; return 0 }())
        .padding(.trailing, alignment == .leading && usesSpeakerLayout && !isSecondary ? speakerSideInset : 0)
        .padding(.top, isSecondary ? 2 : 0)
        .frame(maxWidth: .infinity, alignment: frameAlignment).contentShape(Rectangle())
    }

    // MARK: - Row sections

    @ViewBuilder
    private var leadLyric: some View {
        Group {
            if !alignedPronunciation.isEmpty {
                LyricsPairedPronunciationLine(pairs: alignedPronunciation, viewModel: viewModel,
                    active: followsWordClock, idleMs: settledTime(viewModel.displayWords(at: index)),
                    fontSize: resolvedFontSize, reduceMotion: reduceMotion, dimsUnsung: dimsUnsungWords)
            } else if pronunciationIsPrimary {
                let pronunciationWords = viewModel.pronunciationWords(at: index)
                if followsPlayback, !pronunciationWords.isEmpty {
                    LyricsWordClockLine(words: pronunciationWords,
                        viewModel: viewModel, followsClock: followsWordClock, idleMs: settledTime(pronunciationWords),
                        fontSize: resolvedFontSize, textAlignment: textAlignment, reduceMotion: reduceMotion,
                        dimsUnsung: dimsUnsungWords)
                } else {
                    Text(pronunciationText)
                        .font(.system(size: resolvedFontSize, weight: .bold))
                        .foregroundColor(.white)
                }
            } else if followsPlayback, isTTMLWordTiming {
                LyricsWordClockLine(words: viewModel.displayWords(at: index), cueLine: cueLine,
                    viewModel: viewModel, followsClock: followsWordClock,
                    idleMs: settledTime(viewModel.displayWords(at: index)),
                    nextLineStartMs: nextLyricStartMs, fontSize: resolvedFontSize,
                    isSecondary: isSecondary, textAlignment: textAlignment, reduceMotion: reduceMotion,
                    dimsUnsung: dimsUnsungWords)
            } else {
                LyricsSimpleFillLine(viewModel: viewModel, index: index, text: line.originalText,
                    isCurrent: isCurrent, followsPlayback: followsPlayback, fontSize: resolvedFontSize)
            }
        }
        .lineSpacing(2)
        .multilineTextAlignment(textAlignment)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var pronunciationLine: some View {
        if pronunciationIsPrimary {
            Text(line.originalText)
                .font(.system(size: max(16, primaryFontSize * 0.46), weight: .semibold))
                .foregroundColor(secondaryPronunciationColor)
                .opacity(secondaryLyricOpacity)
                .multilineTextAlignment(textAlignment)
                .fixedSize(horizontal: false, vertical: true)
        } else if alignedPronunciation.isEmpty, !pronunciationText.isEmpty,
                  pronunciationText != line.originalText, !isSecondary {
            let pronunciationWords = viewModel.pronunciationWords(at: index)
            if followsPlayback, !pronunciationWords.isEmpty {
                LyricsWordClockLine(words: pronunciationWords,
                    viewModel: viewModel, followsClock: followsWordClock, idleMs: settledTime(pronunciationWords),
                    fontSize: max(16, primaryFontSize * 0.46), textAlignment: textAlignment,
                    reduceMotion: reduceMotion, dimsUnsung: dimsUnsungWords)
            } else {
                Text(pronunciationText)
                    .font(.system(size: max(16, primaryFontSize * 0.46), weight: .semibold))
                    .foregroundColor(secondaryPronunciationColor)
                    .opacity(secondaryLyricOpacity)
                    .multilineTextAlignment(textAlignment)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var backingOverlay: some View {
        if !isSecondary, currentLineIndex == index {
            ForEach(viewModel.activeBackingOverlayIndices(underLead: index), id: \.self) { bi in
                let text = viewModel.translatedLyrics.indices.contains(bi) ? viewModel.translatedLyrics[bi].originalText : ""
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if let cue = viewModel.cueLine(at: bi), !cue.cue.isEmpty {
                        LyricsWordClockLine(words: viewModel.displayWords(at: bi), cueLine: cue,
                            viewModel: viewModel, followsClock: true, idleMs: 0,
                            fontSize: primaryFontSize * 0.62, isSecondary: true,
                            textAlignment: textAlignment, reduceMotion: reduceMotion)
                        .opacity(0.72).padding(.top, 2).transition(backingOverlayTransition)
                    } else {
                        Text(text).font(.system(size: primaryFontSize * 0.62, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .multilineTextAlignment(textAlignment)
                            .fixedSize(horizontal: false, vertical: true)
                            .opacity(0.9).padding(.top, 2).transition(backingOverlayTransition)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var mainTranslation: some View {
        if showTranslation, line.hasMainTranslation, !isSecondary {
            Text(line.translatedText)
                .font(.system(size: translationFontSize, weight: .semibold))
                .foregroundColor(.white.opacity(0.78))
                .opacity(isCurrent || needsReadingContrast ? 1 : 0.48)
                .lineSpacing(2)
                .multilineTextAlignment(textAlignment)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var backgroundLine: some View {
        if !isSecondary, !viewModel.displayBackgroundWords(at: index).isEmpty {
            LyricsBackgroundClockBlock(viewModel: viewModel, index: index,
                translation: showTranslation ? line.backgroundTranslation : "",
                alignment: alignment, textAlignment: textAlignment,
                fontSize: translationFontSize * 0.92, reduceMotion: reduceMotion)
        }
    }

    private var secondaryPronunciationColor: Color {
        if needsReadingContrast { return .white.opacity(0.9) }
        return followsPlayback
            ? (isCurrent ? .white.opacity(0.72) : .white.opacity(0.28))
            : .white.opacity(0.55)
    }

}

/// Legacy cue fills must not invalidate the enclosing row's layout and layers.
private struct LyricsSimpleFillLine: View {
    let viewModel: LyricsViewModel
    let index: Int
    let text: String
    let isCurrent: Bool
    let followsPlayback: Bool
    let fontSize: CGFloat

    var body: some View {
        let byteEnd = isCurrent ? viewModel.karaokeByteEnds[index] : nil
        // Before the first cue there is no byte end yet; the line must not flash
        // fully lit and then dim when that cue arrives.
        let awaitsFirstCue = isCurrent && byteEnd == nil && viewModel.hasKaraokePlayback
            && viewModel.cueLine(at: index)?.cue.isEmpty == false
        Text(LyricKaraokeText.attributed(text,
            activeThroughByteEnd: byteEnd,
            isCurrent: isCurrent, followsPlayback: followsPlayback, fontSize: fontSize, dimsInactive: false,
            awaitsFirstCue: awaitsFirstCue))
    }
}

private struct LyricsPairedPronunciationLine: View {
    let pairs: [LyricPronunciationPair]
    let viewModel: LyricsViewModel
    let active: Bool
    let idleMs: Int
    let fontSize: CGFloat
    let reduceMotion: Bool
    let dimsUnsung: Bool
    @State private var governor = PerformanceGovernor.shared

    var body: some View {
        let running = active && viewModel.isPlaying && viewModel.isShown && viewModel.isActive
        TimelineView(.animation(minimumInterval: governor.budget.lyricsRenderInterval, paused: !running)) { _ in
            let time = active ? viewModel.presentationTimeMs() : idleMs
            LyricPronunciationLayout(spacing: fontSize * 0.25, lineSpacing: fontSize * 0.30) {
                ForEach(pairs.indices, id: \.self) { index in
                    let pair = pairs[index]
                    VStack(alignment: .leading, spacing: fontSize * 0.08) {
                        LyricWordKaraokeLine(words: [pair.original], adjustedMs: time, fontSize: fontSize,
                            reduceMotion: reduceMotion || !governor.budget.allowsLyricScrollMotion, fillsWidth: false,
                            dimsUnsung: dimsUnsung)
                        if !pair.readings.isEmpty {
                            LyricWordKaraokeLine(words: pair.readings, adjustedMs: time, fontSize: max(18, fontSize * 0.56),
                                reduceMotion: true, fillsWidth: false, dimsUnsung: dimsUnsung)
                        }
                    }
                    .layoutValue(key: LyricPronunciationSeparatorKey.self, value: pair.separator)
                }
            }
            .transaction { $0.animation = nil }
        }
    }
}

/// Only timed glyphs observe the high-frequency clock. The lyric row's translations,
/// accessibility, layout and emphasis do not need rebuilding for every word-fill sample.
private struct LyricsWordClockLine: View {
    var words: [LyricDisplayWord] = []
    var cueLine: CueLine? = nil
    let viewModel: LyricsViewModel
    let followsClock: Bool
    let idleMs: Int
    var nextLineStartMs: Int? = nil
    let fontSize: CGFloat
    var isSecondary = false
    var textAlignment: TextAlignment = .leading
    var reduceMotion = false
    var dimsUnsung = true
    @State private var governor = PerformanceGovernor.shared
    @State private var releasing = false
    var body: some View {
        let prepared = LyricWordKaraokeLine.prepareWords(words, cueLine: cueLine, secondary: isSecondary)
        let tracksClock = followsClock || releasing
        let running = tracksClock && viewModel.isShown && viewModel.isActive && viewModel.isPlaying
        TimelineView(.animation(minimumInterval: governor.budget.lyricsRenderInterval, paused: !running)) { _ in
            LyricWordKaraokeLine(words: prepared,
                adjustedMs: tracksClock ? viewModel.presentationTimeMs() : idleMs,
                nextLineStartMs: nextLineStartMs, fontSize: fontSize,
                isSecondary: isSecondary, textAlignment: textAlignment,
                reduceMotion: reduceMotion || !governor.budget.allowsLyricScrollMotion, usesPreparedWords: true,
                dimsUnsung: dimsUnsung)
                .transaction { $0.animation = nil }
        }
        .onChange(of: followsClock) { old, new in
            releasing = old && !new && !viewModel.timelineTransitionIsJump && viewModel.isPlaying
        }
        .task(id: releasing) {
            guard releasing else { return }
            do { try await Task.sleep(for: .milliseconds(Int(LyricVocalEnvelope.releaseMilliseconds))) }
            catch { return }
            releasing = false
        }
    }
}

/// A backing vocal can keep singing after the lead. Only this leaf reads its clock,
/// so the measured row and translation layout stay unchanged between frame samples.
struct LyricsBackgroundClockBlock: View {
    let viewModel: LyricsViewModel
    let index: Int
    let translation: String
    let alignment: HorizontalAlignment
    let textAlignment: TextAlignment
    let fontSize: CGFloat
    let reduceMotion: Bool

    var body: some View {
        let visible = viewModel.isEmbeddedChorusVisible(at: index)
        let words = viewModel.displayBackgroundWords(at: index)
        let start = words.map(\.startMs).min() ?? 0
        let end = words.map(\.endMs).max() ?? start
        let settled = Int(LyricGlyphMotion.restTime(start: Double(start), end: Double(end)))
        VStack(alignment: alignment, spacing: 3) {
            LyricsWordClockLine(words: words, viewModel: viewModel,
                followsClock: visible && viewModel.followsPlayback, idleMs: settled, fontSize: fontSize,
                isSecondary: true, textAlignment: textAlignment, reduceMotion: reduceMotion)
            let pronunciation = viewModel.isShowingPronunciation
                ? viewModel.pronunciationWords(at: index, background: true) : []
            if !pronunciation.isEmpty {
                LyricsWordClockLine(words: pronunciation, viewModel: viewModel,
                    followsClock: visible && viewModel.followsPlayback, idleMs: settled, fontSize: fontSize * 0.87,
                    isSecondary: true, textAlignment: textAlignment, reduceMotion: reduceMotion)
            }
            if !translation.isEmpty {
                Text(translation).font(.system(size: fontSize * 0.87))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineSpacing(2)
                .multilineTextAlignment(textAlignment).fixedSize(horizontal: false, vertical: true)
            }
        }
        .opacity(visible ? 1 : 0)
        .accessibilityHidden(!visible)
        .allowsHitTesting(visible)
        .animation(nil, value: visible)
    }
}
