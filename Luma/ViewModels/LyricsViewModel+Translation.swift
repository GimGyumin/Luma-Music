// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import Combine
import OSLog
import QuartzCore

extension LyricsViewModel {
    // MARK: Translation Core

    /// Canonical per-row source text shared by translation requests, stored rows and
    /// cache keys. Must stay identical to the text the seed pass writes.
    var translationSourceLines: [String] { LyricTranslationRowMap.sourceLines(for: displayRows) }

    var hidesEnglishTranslation: Bool {
        hasEnglishOnlyLyrics && (AppLanguage.current == .english || LyricsTranslationSettings.shared.targetLanguage == "en")
    }

    /// True when at least one lyric line still needs translation into the user’s target language.
    var needsTranslation: Bool {
        guard case .loaded = state else { return false }
        return hasStoredTranslation || (!hidesEnglishTranslation && canGenerateTranslation)
    }

    func canShowLyricLayers(translationEnabled: Bool) -> Bool {
        guard case .loaded = state else { return false }
        return hasPronunciation || (translationEnabled && (needsTranslation || !availableServerTranslations.isEmpty || isTranslating))
    }

    func translateCurrentLyrics(rememberVisibility: Bool = true) async {
        await refreshTranslationSettingsIfNeeded()
        guard case .loaded(let structured) = state else { return }
        if hasStoredTranslation {
            if areTranslationsVisible {
                clearTranslation()
            } else {
                revealTranslation()
            }
            return
        }
        guard needsTranslation else {
            return
        }
        if rememberVisibility { translationVisibilityPreference = true }

        let language = languageGeneration
        guard language == languageGeneration, !Task.isCancelled else { return }

        translationTask?.cancel()

        let settings = LyricsTranslationSettings.shared
        let provider = settings.provider
        let resolvedSource = LyricsLanguage.resolvedSourceLanguage(from: structured.lang)
        let preferredTarget = LyricsTranslationSettings.normalizedLanguageCode(settings.targetLanguage)
        // Prefer the user’s target; only rewrite when Apple would hang on identical codes.
        let finalTarget: String = {
            if preferredTarget == resolvedSource,
               canGenerateTranslation {
                // Mixed-script lyrics with a matching metadata lang — keep user target.
                return preferredTarget
            }
            return LyricsTranslationSettings.resolvedTargetLanguage(
                preferred: preferredTarget,
                source: resolvedSource
            )
        }()

        let originalLines = translationSourceLines

        // 1. Device cache — never re-call the provider when we already have a match.
        let cachedTranslation: [TranslatedLyric]? = if provider == .apple {
            LyricsTranslationService.shared.cachedTranslation(
                songID: songId,
                sourceLanguage: resolvedSource,
                targetLanguage: finalTarget,
                originalLines: originalLines,
                strategyPreference: settings.strategyPreference,
                customPrompt: effectiveAppleIntelligencePrompt
            )
        } else {
            TranslationCache.shared.get(
                songID: songId,
                sourceLang: resolvedSource,
                targetLang: finalTarget,
                provider: provider,
                originalLines: originalLines
            )
        }
        if let cached = cachedTranslation {
            if provider == .apple {
                LyricsTranslationService.shared.debugStart(
                    trackID: songId,
                    sourceLanguage: resolvedSource,
                    targetLanguage: finalTarget,
                    strategy: .standard,
                    lineCount: originalLines.count,
                    cacheHit: true
                )
            }
            applyClientTranslation(cached, reveal: true)
            translationErrorMessage = nil
            isTranslating = false
            return
        }

        translationTask = Task { @MainActor in
            self.isTranslating = true
            self.translationErrorMessage = nil

            if provider == .openAI {
                let translator = OpenAITranslator()
                // One request entry per display row. Indexing by `sourceLineIndex`
                // mapped TTML/duet rows onto unrelated source lines.
                let rows = self.displayRows
                let sourceLines = LyricTranslationRowMap.sourceLines(for: rows)
                let linesToTranslate = LyricTranslationRowMap.requestLines(for: rows, targetCode: finalTarget)

                do {
                    let translatedTexts = try await translator.translate(
                        lyrics: linesToTranslate,
                        sourceLanguage: resolvedSource,
                        targetLanguage: finalTarget
                    )

                    guard language == self.languageGeneration, !Task.isCancelled else { return }

                    let sourceTranslations = LyricTranslationRowMap.translations(
                        from: translatedTexts, for: rows
                    )

                    let results = rows.enumerated().map { displayIndex, row in
                        // Store the canonical row text: the cache fingerprint computed
                        // here must match the one used for lookup.
                        let text = displayIndex < sourceLines.count ? sourceLines[displayIndex] : row.text
                        return self.makeTranslatedLyric(
                            at: displayIndex,
                            text: text,
                            startMs: row.startMs,
                            translatedText: sourceTranslations[displayIndex],
                            translationSource: .openAI
                        )
                    }

                    TranslationCache.shared.set(
                        results,
                        songID: self.songId,
                        sourceLang: resolvedSource,
                        targetLang: finalTarget,
                        provider: provider
                    )

                    self.applyClientTranslation(results, reveal: true)
                    self.isTranslating = false
                } catch {
                    guard language == self.languageGeneration, !Task.isCancelled else { return }
                    self.presentTranslationFailure(error)
                    self.isTranslating = false
                }
            } else if !AppleIntelligenceLyricsTranslator.normalizedPrompt(effectiveAppleIntelligencePrompt).isEmpty {
                self.appleTranslationRequestID &+= 1
                let requestID = self.appleTranslationRequestID
                let identity = settings.translationIdentity
                let originals = self.displayRows.map { row in
                    !row.isSecondaryAgent && LyricsLanguage.shouldTranslateRow(row.text, targetCode: finalTarget)
                        ? row.text : ""
                }
                let chorus = self.displayRows.map { row in
                    let text = LyricKaraokeText.chorusText(from: row.backgroundWords)
                    return !row.isSecondaryAgent && LyricsLanguage.shouldTranslateRow(text, targetCode: finalTarget)
                        ? text : ""
                }
                do {
                    let result = try await AppleIntelligenceLyricsTranslator.shared.translate(
                        lines: originals + chorus, targetLanguage: finalTarget,
                        prompt: effectiveAppleIntelligencePrompt
                    )
                    guard language == self.languageGeneration, identity == settings.translationIdentity,
                          requestID == self.appleTranslationRequestID, !Task.isCancelled else { return }
                    await self.applyAppleTranslation(
                        Array(result.prefix(originals.count)), chorusTexts: Array(result.dropFirst(originals.count)),
                        requestID: requestID, trackID: self.songId
                    )
                } catch {
                    guard language == self.languageGeneration, identity == settings.translationIdentity,
                          requestID == self.appleTranslationRequestID, !Task.isCancelled else { return }
                    await self.failAppleTranslation(error: error, requestID: requestID)
                }
            } else {
                // Apple Translation is completed by LyricsView.translationTask → apply/fail.
                guard language == self.languageGeneration, !Task.isCancelled else { return }
                self.appleTranslationRequestID += 1

                // Safety: if the view never completes the session, clear the spinner.
                let requestID = self.appleTranslationRequestID
                self.appleTranslationTimeoutTask?.cancel()
                self.appleTranslationTimeoutTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    guard !Task.isCancelled else { return }
                    if self.isTranslating, self.appleTranslationRequestID == requestID {
                        await self.failAppleTranslation(message: String(localized: "Translation timed out and was cancelled.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    }
                }
            }
        }

        do {
            _ = try await translationTask?.value
        } catch {
            isTranslating = false
        }
    }

    func refreshTranslationSettingsIfNeeded() async {
        let identity = LyricsTranslationSettings.shared.translationIdentity
        guard identity != translationSettingsIdentity, case .loaded(let structured) = state else { return }
        usesStandardTranslationForCurrentTrack = false
        translationSettingsIdentity = identity
        invalidateTranslationWork()
        let hadAuthoredTranslation = translatedLyrics.contains {
            ($0.translationSource == .server || $0.translationSource == .ttml) && $0.hasTranslation
        }
        updateAutomaticServerTranslationSelection()
        await seedOriginalLyrics(from: structured, hideTranslations: !hadAuthoredTranslation, preserveClientTranslation: false)
    }



    /// The startup watchdog must not time out Apple's model-download/consent UI.
    func beginAppleTranslationSession(requestID: Int) -> Bool {
        guard requestID == appleTranslationRequestID, isTranslating else { return false }
        appleTranslationTimeoutTask?.cancel()
        appleTranslationTimeoutTask = nil
        return true
    }

    func applyAppleTranslation(
        _ translatedTexts: [String],
        chorusTexts: [String],
        requestID: Int,
        trackID: String
    ) async {
        guard requestID == appleTranslationRequestID,
              trackID == songId,
              !Task.isCancelled else { return }
        appleTranslationTimeoutTask?.cancel()
        appleTranslationTimeoutTask = nil
        guard case .loaded(let structured) = state else {
            isTranslating = false
            return
        }

        let settings = LyricsTranslationSettings.shared
        let sourceLang = LyricsLanguage.resolvedSourceLanguage(from: structured.lang)
        let preferredTarget = LyricsTranslationSettings.normalizedLanguageCode(settings.targetLanguage)
        let finalTarget = preferredTarget == sourceLang && LyricsLanguage.needsTranslation(lines: structured.line.map(\.value), targetCode: preferredTarget)
            ? preferredTarget
            : LyricsTranslationSettings.resolvedTargetLanguage(preferred: preferredTarget, source: sourceLang)

        let results = displayRows.enumerated().map { displayIndex, row in
            let translated = row.isSecondaryAgent
                ? ""
                : (displayIndex < translatedTexts.count
                    ? translatedTexts[displayIndex]
                    : "")
            let chorusTranslation = row.isSecondaryAgent
                ? ""
                : (displayIndex < chorusTexts.count
                    ? Self.normalizedChorusTranslation(chorusTexts[displayIndex])
                    : "")
            return makeTranslatedLyric(
                at: displayIndex,
                text: row.text,
                startMs: row.startMs,
                translatedText: translated,
                backgroundTranslation: chorusTranslation,
                translationSource: .appleAPI
            )
        }

        if results.contains(where: \.hasTranslation) {
            LyricsTranslationService.shared.storeTranslation(
                results,
                songID: songId,
                sourceLanguage: sourceLang,
                targetLanguage: finalTarget,
                strategyPreference: settings.strategyPreference,
                customPrompt: effectiveAppleIntelligencePrompt
            )
            applyClientTranslation(results, reveal: true)
            translationErrorMessage = nil
        } else {
            translationErrorMessage = String(localized: "Translation result was empty. Check the translation language in Settings.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }

        isTranslating = false
    }

    func failAppleTranslation(message: String? = nil, requestID: Int? = nil) async {
        if let requestID, requestID != appleTranslationRequestID { return }
        guard !Task.isCancelled else { return }
        appleTranslationTimeoutTask?.cancel()
        appleTranslationTimeoutTask = nil
        isTranslating = false
        // Losing the view/document is cancellation, not a provider failure. Keep the
        // existing original rows; rebuilding them here can race a language selection.
        guard case .loaded = state else { return }
        translationErrorMessage = message ?? String(localized: "Couldn't load translation.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        translationErrorCanRetry = true
        translationErrorOffersStandard = false
    }

    func failAppleTranslation(error: Error, requestID: Int) async {
        guard requestID == appleTranslationRequestID, !Task.isCancelled else { return }
        await failAppleTranslation(requestID: requestID)
        presentTranslationFailure(error)
    }

    func presentTranslationFailure(_ error: Error) {
        let failure = LyricTranslationFailure.from(error, customPrompt: !effectiveAppleIntelligencePrompt.isEmpty)
        translationErrorMessage = failure.message
        translationErrorCanRetry = failure.canRetry
        translationErrorOffersStandard = failure.offersStandardTranslation
        Logger.lyrics.error("Translation failed: \(error, privacy: .private)")
    }

    func useStandardTranslation() async {
        await refreshTranslationSettingsIfNeeded()
        usesStandardTranslationForCurrentTrack = true
        translationErrorMessage = nil
        await translateCurrentLyrics()
    }

    /// Clears the translating spinner without showing an error (view dismissed / task cancelled).
    func abandonAppleTranslation() {
        // Route-picker suspend sets this — keep the spinner until we resume after dismiss.
        if resumeTranslationAfterRoutePicker { return }
        appleTranslationTimeoutTask?.cancel()
        appleTranslationTimeoutTask = nil
        isTranslating = false
    }

    /// Pause in-flight translation while the system route picker is on screen.
    /// Apple Translation + AVRoutePickerView presentation starves the audio thread (underruns).
    func suspendTranslationForRoutePicker() {
        let wasBusy = isTranslating || translationTask != nil
        if wasBusy {
            resumeTranslationAfterRoutePicker = true
        }
        translationTask?.cancel()
        translationTask = nil
        appleTranslationTimeoutTask?.cancel()
        appleTranslationTimeoutTask = nil
        // Keep isTranslating true when we'll resume, so the button still shows progress.
        if !resumeTranslationAfterRoutePicker {
            isTranslating = false
        }
    }

    func resumeTranslationAfterRoutePickerIfNeeded() {
        guard resumeTranslationAfterRoutePicker else { return }
        resumeTranslationAfterRoutePicker = false
        resumeTranslationTask?.cancel()
        resumeTranslationTask = Task { await translateCurrentLyrics() }
    }

    /// A language/visibility change supersedes both client providers and their watchdog.
    func invalidateTranslationWork() {
        languageGeneration &+= 1
        translationErrorMessage = nil
        translationTask?.cancel()
        translationTask = nil
        appleTranslationTimeoutTask?.cancel()
        appleTranslationTimeoutTask = nil
        isTranslating = false
        appleTranslationRequestID &+= 1
    }

    /// Shows the reading in another language the server supplied. The choice
    /// applies to later songs that have the same language.
    func selectPronunciation(lang: String) async {
        guard case .loaded(let structured) = state, availablePronunciations.contains(where: { $0.lang == lang }) else { return }
        selectedPronunciationLang = lang
        UserDefaults.standard.set(lang, forKey: Self.pronunciationLanguageKey)
        pronunciationVisibilityPreference = true
        await seedOriginalLyrics(from: structured, hideTranslations: !areTranslationsVisible)
        setPronunciationVisible(true)
    }

    func selectServerTranslation(lang: String?) async {
        let lang = lang.flatMap(LyricsLayerAligner.normalize)
        guard case .loaded(let structured) = state,
              lang == nil || lyricsList.map({ LyricsLayerAligner.translationTracks(in: $0).contains {
                  LyricsLayerAligner.normalize($0.lang) == lang
              } }) == true else { return }
        invalidateTranslationWork()
        let generation = languageGeneration
        hasExplicitServerTranslationSelection = true
        selectedServerTranslationLang = lang
        translationVisibilityPreference = lang != nil
        await seedOriginalLyrics(from: structured, hideTranslations: lang == nil, preserveClientTranslation: false)
        guard generation == languageGeneration, !Task.isCancelled else { return }
        if lang != nil { revealTranslation() }
    }

    /// Client results own only translation text. Never replace readings or IDs
    /// from the freshly loaded document with another session's row metadata.
    func applyClientTranslation(_ results: [TranslatedLyric], reveal: Bool) {
        guard results.count == translatedLyrics.count else { return }
        let rows = zip(translatedLyrics, results).map { current, translation in
            TranslatedLyric(id: current.id, time: current.time, originalText: current.originalText,
                translatedText: translation.translatedText, backgroundTranslation: translation.backgroundTranslation,
                backgroundBegin: translation.backgroundBegin, backgroundEnd: translation.backgroundEnd,
                pronunciationText: current.pronunciationText, isBlank: current.isBlank,
                translationSource: translation.translationSource)
        }
        replaceTranslatedLyrics(rows, reveal: reveal)
    }

    /// Keeps stable row identity across translation rebuilds so ScrollView doesn't jump to top.
    func makeTranslatedLyric(
        at index: Int,
        text: String,
        startMs: Int?,
        translatedText: String,
        backgroundTranslation: String = "",
        backgroundBegin: Double? = nil,
        backgroundEnd: Double? = nil,
        pronunciationText: String = "",
        preserveExistingPronunciation: Bool = true,
        translationSource: TranslationSource = .none
    ) -> TranslatedLyric {
        let preservedID = index < translatedLyrics.count ? translatedLyrics[index].id : UUID()
        let existingPronunciation = index < translatedLyrics.count
            ? translatedLyrics[index].pronunciationText
            : ""
        return TranslatedLyric(
            id: preservedID,
            time: TimeInterval(startMs ?? 0) / 1000,
            originalText: text,
            translatedText: translatedText,
            backgroundTranslation: backgroundTranslation,
            backgroundBegin: backgroundBegin,
            backgroundEnd: backgroundEnd,
            pronunciationText: pronunciationText.isEmpty && preserveExistingPronunciation ? existingPronunciation : pronunciationText,
            isBlank: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            translationSource: translationSource
        )
    }

    func replaceTranslatedLyrics(_ results: [TranslatedLyric], reveal: Bool = false) {
        if translatedLyrics != results { translatedLyrics = results }
        if hasStoredTranslation {
            translationErrorMessage = nil
            if reveal { areTranslationsVisible = true }
        } else {
            areTranslationsVisible = false
        }
    }

    func togglePronunciationVisibility() {
        guard hasPronunciation else { return }
        setPronunciationVisible(!arePronunciationsVisible)
    }

    func setPronunciationVisible(_ visible: Bool) {
        pronunciationVisibilityPreference = visible
        arePronunciationsVisible = visible && hasPronunciation
        if !generatedPronunciationIndices.isEmpty {
            UserDefaults.standard.set(
                arePronunciationsVisible,
                forKey: Self.englishPronunciationPreferenceKey
            )
        }
    }

    /// Hides translated lines without discarding them.
    func clearTranslation() {
        translationErrorMessage = nil
        translationVisibilityPreference = false
        areTranslationsVisible = false
    }

    /// Shows already-fetched translations again.
    func revealTranslation() {
        guard hasStoredTranslation else { return }
        translationErrorMessage = nil
        translationVisibilityPreference = true
        areTranslationsVisible = true
    }
}
