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
    @MainActor
    func tearDownAppleTranslationSession() {
        translationEpoch += 1
        guard translationConfiguration != nil else { return }
        translationConfiguration = nil
    }

    @MainActor
    func triggerAppleTranslation(requestID: Int) async {
        guard requestID == viewModel.appleTranslationRequestID,
              viewModel.isTranslating, !Task.isCancelled,
              AppleIntelligenceLyricsTranslator.normalizedPrompt(viewModel.effectiveAppleIntelligencePrompt).isEmpty else { return }
        let target = targetLanguageCode
        guard case .loaded(let structured) = viewModel.state else {
            viewModel.abandonAppleTranslation()
            return
        }
        let displayedLines = viewModel.displayRows.map(\.text)
        guard LyricsLanguage.needsTranslation(lines: displayedLines, targetCode: target) else {
            await viewModel.failAppleTranslation(message: String(localized: "No lyrics need translation.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            return
        }

        let source = LyricsLanguage.resolvedSourceLanguage(from: structured.lang)
        let sourceLanguageCode = LyricsTranslationService.shared.detectedSourceLanguage(
            lines: displayedLines,
            metadataLanguageCode: source,
            targetLanguageCode: target
        )
        let sampleText = displayedLines.first {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? ""
        let strategy: LyricsTranslationStrategy
        switch settings.strategyPreference {
        case .automatic:
            strategy = await LyricsTranslationService.shared.preferredStrategy(
                sourceLanguageCode: sourceLanguageCode,
                targetLanguageCode: target,
                sampleText: sampleText
            )
        case .highFidelity:
            strategy = .highFidelity
        case .lowLatency:
            strategy = .lowLatency
        case .standard:
            strategy = .standard
        }

        guard requestID == viewModel.appleTranslationRequestID,
              viewModel.isTranslating, !Task.isCancelled else { return }
        translationSourceLanguageCode = sourceLanguageCode
        translationStrategy = strategy
        installAppleTranslationConfiguration(target: target, strategy: strategy)
        LyricsTranslationService.shared.debugStart(
            trackID: viewModel.songId,
            sourceLanguage: source,
            targetLanguage: target,
            strategy: strategy,
            lineCount: viewModel.displayRows.count,
            cacheHit: false
        )
    }

    @MainActor
    func retryAppleTranslation(after failedStrategy: LyricsTranslationStrategy) {
        guard case .loaded = viewModel.state else { return }
        let fallback: LyricsTranslationStrategy = failedStrategy == .highFidelity
            ? .lowLatency
            : .standard
        translationStrategy = fallback
        installAppleTranslationConfiguration(
            target: targetLanguageCode,
            strategy: fallback
        )
    }

    @MainActor
    func installAppleTranslationConfiguration(
        target: String,
        strategy: LyricsTranslationStrategy
    ) {
        translationEpoch += 1
        var configuration = LyricsTranslationService.shared.configuration(
            sourceLanguageCode: translationSourceLanguageCode,
            targetLanguageCode: target,
            strategy: strategy
        )
        if translationConfiguration == configuration {
            configuration.invalidate()
        }
        translationConfiguration = configuration
    }
}
