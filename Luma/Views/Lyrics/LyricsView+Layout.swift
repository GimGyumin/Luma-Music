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
    var lineFrameAlignment: Alignment {
        lineAlignment == .center ? .center : .leading
    }

    var lineTextAlignment: TextAlignment {
        lineAlignment == .center ? .center : .leading
    }

    var gapFrameAlignment: Alignment {
        viewModel.usesSpeakerLayout ? .center : lineFrameAlignment
    }

    var instrumentalGapInset: CGFloat {
        iPadStage ? 0 : (density == .compact && !phoneLandscape ? 32 : 16)
    }

    func rowAlignment(at index: Int) -> (
        horizontal: HorizontalAlignment,
        text: TextAlignment,
        frame: Alignment
    ) {
        if viewModel.usesSpeakerLayout, !dynamicTypeSize.isAccessibilitySize {
            let side = viewModel.speakerSide(at: index)
            return (side.horizontalAlignment, side.textAlignment, side.frameAlignment)
        }
        return (lineAlignment, lineTextAlignment, lineFrameAlignment)
    }

    var translationsLikelyVisible: Bool {
        (settings.isTranslationEnabled && viewModel.isShowingTranslation) || viewModel.isShowingPronunciation
    }

    var primaryFontSize: CGFloat {
        if dockedPanel { return scaledDockedSize }
        let scale = scaledPrimarySize / 36
        if phoneLandscape { return 34 * scale }
        if iPadStage { return 44 * scale }
        switch density {
        case .compact: return scaledPrimarySize
        case .spacious:
            let base: CGFloat = viewModel.usesSpeakerLayout ? 40 : 38
            return (wideStage ? base + 2 : base) * scale
        }
    }

    var dimsForPause: Bool {
        viewModel.isPaused && !viewModel.displayRows.isEmpty
    }

    var allowsLineCascade: Bool {
        !reduceMotion && !viewModel.isUserScrolling && viewModel.isPlaying
            && viewModel.isShown && scenePhase == .active
            && governor.budget.allowsLyricScrollMotion
    }

    var allowsAdaptiveScroll: Bool {
        presentationIsVisible != false && viewModel.isShown && viewModel.isPlaying
            && scenePhase == .active && !reduceMotion && governor.budget.allowsLyricScrollMotion
    }

    var lineStackSpacing: CGFloat {
        if dockedPanel { return 20 }
        if viewModel.usesSpeakerLayout {
            return density == .compact ? 44 : 40
        }
        switch density {
        case .compact: return 32
        case .spacious:
            if wideStage { return translationsLikelyVisible ? 30 : 36 }
            return translationsLikelyVisible ? 28 : 32
        }
    }

    var scrollBottomPadding: CGFloat {
        let last = viewModel.translatedLyrics.indices.last { !viewModel.shouldHideStandaloneBacking(at: $0) }
        let height = last.flatMap { rowHeights[$0] } ?? primaryFontSize * 2.4
        return max(dockedPanel ? 90 : (density == .spacious ? 160 : 120),
            LyricScrollGeometry.trailingSpace(viewportHeight: viewportHeight, bottomInset: bottomChromeInset,
                rowHeight: height, anchor: scrollAnchor(for: last).y))
    }

    var currentLineScrollAnchor: UnitPoint {
        scrollAnchor(for: scrollFocusIndex)
    }

    var scrollFocusIndex: Int? {
        if reduceMotion || viewModel.followState != .followingPlayback {
            return viewModel.currentLineIndex
        }
        return viewModel.scrollLineIndex
    }

    func scrollAnchor(for index: Int?) -> UnitPoint {
        if dockedPanel {
            return UnitPoint(x: 0.5, y: 0.18)
        }
        if iPadStage {
            return UnitPoint(x: 0.5, y: 0.32)
        }
        guard viewportHeight > 0, density == .compact || usesMeasuredScrollAnchor else {
            return UnitPoint(x: 0.5, y: density == .compact ? 0.22 : 0.28)
        }
        let rowHeight = index.flatMap { rowHeights[$0] } ?? primaryFontSize * 2.4
        return UnitPoint(x: 0.5, y: LyricScrollGeometry.anchor(
            viewportHeight: viewportHeight, bottomInset: bottomChromeInset, rowHeight: rowHeight, preferredTop: phoneLandscape ? 40 : 64))
    }

    var scrollLayout: LyricLayoutConfiguration {
        LyricLayoutConfiguration(viewportHeight: viewportHeight, bottomInset: bottomChromeInset,
            rowHeight: scrollFocusIndex.flatMap { rowHeights[$0] },
            translations: viewModel.isShowingTranslation && settings.isTranslationEnabled,
            pronunciations: viewModel.isShowingPronunciation,
            primary: largerLyricsText)
    }

    var targetLanguageCode: String {
        LyricsTranslationSettings.normalizedLanguageCode(settings.targetLanguage)
    }
}
