// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import Combine
import OSLog
import QuartzCore
import NaturalLanguage

extension LyricsViewModel {
    /// Seeds the lyric list used by the UI. Never leave `translatedLyrics` empty while loaded.
    /// Preserves existing translations when source lines still match.
    func seedOriginalLyrics(
        from structured: StructuredLyrics,
        hideTranslations: Bool,
        preserveClientTranslation: Bool = true
    ) async {
        let chosenReading = selectedPronunciationLang
        let readingLanguages = [LyricsTranslationSettings.normalizedLanguageCode(LyricsTranslationSettings.shared.targetLanguage)]
            + Locale.preferredLanguages
        let pronunciationTrack = lyricsList.flatMap {
            LyricsLayerAligner.pronunciation(for: structured, in: $0, selected: chosenReading, preferred: readingLanguages)
        }
        let serverTranslationTrack = selectedServerTranslationLang.flatMap { lang in
            lyricsList.flatMap { list in
                LyricsLayerAligner.translationTracks(in: list).first { LyricsLayerAligner.normalize($0.lang) == lang }
            }
        }

        // Phase D: TTML parsing + display-row adaptation run OFF the MainActor —
        // synchronous SAX + row building is CPU-bound and blocks SwiftUI ticks.
        let ttmlData = rawTTMLData
        documentBuildGeneration &+= 1
        let generation = documentBuildGeneration
        let parseTrace = DiagnosticsCenter.shared.begin(.lyricsParse)
        var parseResult = DiagnosticsResult.failure
        defer { parseTrace.finish(Task.isCancelled ? .cancelled : parseResult) }
        let target = LyricsTranslationSettings.normalizedLanguageCode(LyricsTranslationSettings.shared.targetLanguage)
        let preferredLanguages = [target] + Locale.preferredLanguages
        let wantsKoreanPronunciation = AppLanguage.current == .korean
            || LyricsTranslationSettings.normalizedLanguageCode(
                LyricsTranslationSettings.shared.targetLanguage
            ) == "ko"
        let buildTask = Task.detached(priority: .userInitiated) { () -> (
            document: LyricDocument?, rows: [LyricDisplayRow], readings: [[LyricDisplayWord]],
            pairs: [[LyricPronunciationPair]], fallback: [String?], englishOnly: Bool,
            canGenerateTranslation: Bool, pronunciations: [String], serverTranslations: [String]
        ) in
            let originals = LyricsLayerAligner.textLines(for: structured)
            let pronunciations = LyricsLayerAligner.align(primary: originals, secondary: LyricsLayerAligner.textLines(for: pronunciationTrack))
            let serverTranslations = LyricsLayerAligner.align(primary: originals, secondary: LyricsLayerAligner.textLines(for: serverTranslationTrack))
            var document = LyricDocumentBuilder.build(preferringTTML: ttmlData, structured: structured)
            document?.selectTranslation(preferredLanguages: preferredLanguages)
            document?.preferredPronunciationLanguages = preferredLanguages
            document?.selectedPronunciationLanguage = chosenReading
            if let chosenReading, LyricsLayerAligner.normalize(pronunciationTrack?.lang) == chosenReading,
               document?.transliterationsByLanguage.keys.contains(where: {
                   LyricsLayerAligner.normalize($0) == chosenReading
               }) == false {
                document?.ignoresEmbeddedPronunciation = true
            }
            let rows = document.map { LyricDisplayBuilder.rows(from: $0) } ?? []
            let documentLines = document?.allLines ?? []
            let serverReadingRows = pronunciationTrack.flatMap { track in
                track.cueLine.isEmpty ? nil : LyricDisplayBuilder.rows(from: track)
            } ?? []
            let readings = rows.enumerated().map { index, row -> [LyricDisplayWord] in
                guard !Task.isCancelled else { return [] }
                if documentLines.indices.contains(index),
                   let pronunciation = document?.pronunciation(for: documentLines[index]),
                   !pronunciation.words.isEmpty {
                    return pronunciation.words.map {
                        LyricDisplayWord(text: $0.text, startMs: LyricTime.milliseconds(fromSeconds: $0.begin),
                            endMs: LyricTime.milliseconds(fromSeconds: $0.end), role: $0.role, preservesSourceSpacing: true)
                    }
                }
                return Self.serverReadingWords(for: row, in: serverReadingRows)
            }
            let pairs = rows.enumerated().map { index, row in
                guard document?.timing == .word, !Task.isCancelled else { return [LyricPronunciationPair]() }
                return LyricPronunciationPair.matching(original: row.words, reading: readings[index])
            }
            let texts = rows.map(\.text)
            let sample = texts.lazy.filter { !$0.isEmpty }.prefix(12).joined(separator: "\n")
            let rawLanguage = (document?.language ?? structured.lang ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let unknownLanguage = ["", "und", "xxx", "unknown", "auto", "null"].contains(rawLanguage)
            let englishTag = rawLanguage == "en" || rawLanguage == "eng" || rawLanguage.hasPrefix("en-")
            let detectedLanguage = sample.isEmpty ? nil : NLLanguageRecognizer.dominantLanguage(for: sample)
            let isEnglishLyrics = englishTag || (unknownLanguage && detectedLanguage == .english)
            let metadata = LyricsLanguage.normalizedLanguageCode(document?.language ?? structured.lang)
            let englishOnly = !sample.isEmpty && !LyricsLanguage.needsTranslation(lines: texts, targetCode: "en")
                && (metadata == "en" || detectedLanguage == .english)

            var cached: [String: String] = [:]
            let fallback = rows.enumerated().map { index, row -> String? in
                guard !Task.isCancelled, !row.isSecondaryAgent else { return nil }
                if pronunciations.indices.contains(row.sourceLineIndex),
                   !pronunciations[row.sourceLineIndex].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
                if readings[index].contains(where: { !$0.isBackground && !$0.text.allSatisfy(\.isWhitespace) }) { return nil }
                if let value = cached[row.text] { return value.isEmpty ? nil : value }
                let value = LyricPronunciationFallback.text(
                    row.text,
                    language: document?.language ?? structured.lang,
                    allowEnglish: isEnglishLyrics && wantsKoreanPronunciation
                )
                cached[row.text] = value ?? ""
                return value
            }
            let canGenerate = LyricsLanguage.needsTranslation(lines: texts, targetCode: target)
            return (document, rows, readings, pairs, fallback, englishOnly, canGenerate, pronunciations, serverTranslations)
        }
        let parsed = await withTaskCancellationHandler {
            await buildTask.value
        } onCancel: {
            buildTask.cancel()
        }

        guard generation == documentBuildGeneration, !Task.isCancelled else { return }
        parseResult = .success
        lyricDocument = parsed.document
        hasEnglishOnlyLyrics = parsed.englishOnly
        canGenerateTranslation = parsed.canGenerateTranslation
        if displayRows != parsed.rows {
            displayRows = parsed.rows
            rebuildInstrumentalGapCache()
        }
        let documentLines = parsed.document?.allLines ?? []
        pronunciationRows = parsed.readings
        updateAvailablePronunciations(document: parsed.document)
        pronunciationPairs = parsed.pairs
        if hideTranslations { areTranslationsVisible = false }

        var generated: Set<Int> = []
        let results = displayRows.enumerated().map { displayIndex, row -> TranslatedLyric in
            let sourceIndex = row.sourceLineIndex
            let existing = displayIndex < translatedLyrics.count ? translatedLyrics[displayIndex] : nil
            let serverText = parsed.serverTranslations.indices.contains(sourceIndex) ? parsed.serverTranslations[sourceIndex] : ""
            // Require: `<text for="L15">` maps ONLY to `<p itunes:key="L15">`.
            // Display rows track the same document order as `lyricDocument.allLines`,
            // so the key lookup at displayIndex is the line's own key — never a neighbor's.
            let lineKey = displayIndex < documentLines.count
                ? documentLines[displayIndex].key
                : nil
            let ttmlTranslation = lineKey.flatMap { lyricDocument?.translations[$0] }
            // The parser separates x-bg structurally — main and background are never merged.
            let ttmlText = ttmlTranslation?.main ?? ""
            let rawTtmlBg = ttmlTranslation?.background ?? ""
            let ttmlBg = Self.normalizedChorusTranslation(rawTtmlBg)
            let ttmlBgBegin: TimeInterval? = ttmlTranslation?.backgroundBegin
            let ttmlBgEnd: TimeInterval? = ttmlTranslation?.backgroundEnd
            // Secondary agents (chorus) keep their own text — don't paste lead translations.
            let client = preserveClientTranslation && !row.isSecondaryAgent && existing?.originalText == row.text
                && (existing?.translationSource == .appleAPI || existing?.translationSource == .openAI) ? existing : nil
            // Server translation may have chorus text in parentheses.
            // Split it out so the chorus translation renders BELOW the main
            // translation (like TTML x-bg) instead of being merged into one string.
            let serverSplit = Self.extractParenthesizedChorus(from: serverText)
            let source: TranslationSource = if row.isSecondaryAgent { .none }
                else if !serverSplit.main.isEmpty || !serverSplit.chorus.isEmpty { .server }
                else if serverTranslationTrack != nil { .none } // Don't mix languages in a sparse selected track.
                else if !ttmlText.isEmpty || !ttmlBg.isEmpty { .ttml }
                else { client?.translationSource ?? .none }
            let (translated, bg): (String, String) = switch source {
            case .server: (serverSplit.main, serverSplit.chorus)
            case .ttml: (ttmlText, ttmlBg)
            case .appleAPI, .openAI: (client?.translatedText ?? "", client?.backgroundTranslation ?? "")
            case .none: ("", "")
            }
            let embeddedPronunciation = documentLines.indices.contains(displayIndex)
                ? lyricDocument?.pronunciation(for: documentLines[displayIndex]) : nil
            let providedText = embeddedPronunciation.map { row.isSecondaryAgent ? $0.background : $0.main }
            let serverWords = parsed.readings[displayIndex].filter { $0.isBackground == row.isSecondaryAgent }
            let timedText = LyricKaraokeSpacing.sourceTexts(serverWords, secondary: row.isSecondaryAgent)
                .joined().trimmingCharacters(in: .whitespacesAndNewlines)
            let plainText = !row.isSecondaryAgent && parsed.pronunciations.indices.contains(sourceIndex)
                ? parsed.pronunciations[sourceIndex] : ""
            let suppliedPronunciation = providedText.flatMap { $0.isEmpty ? nil : $0 } ?? (timedText.isEmpty ? plainText : timedText)
            let fallback = parsed.fallback.indices.contains(displayIndex) ? parsed.fallback[displayIndex] : nil
            let usesFallback = suppliedPronunciation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && fallback != nil
            let pronunciation = usesFallback ? fallback! : suppliedPronunciation
            if usesFallback || embeddedPronunciation?.automaticallyCreated == true { generated.insert(displayIndex) }
            // Secondary background-only rows have empty `row.text` (mainWords == "").
            // Use background words as the display text so the chorus shows.
            let text = row.isSecondaryAgent && row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !row.backgroundWords.isEmpty
                ? LyricKaraokeText.chorusText(from: row.backgroundWords)
                : row.text

            return makeTranslatedLyric(
                at: displayIndex,
                text: text,
                startMs: row.startMs,
                translatedText: translated,
                backgroundTranslation: bg,
                backgroundBegin: source == .ttml ? ttmlBgBegin : client?.backgroundBegin,
                backgroundEnd: source == .ttml ? ttmlBgEnd : client?.backgroundEnd,
                pronunciationText: pronunciation,
                preserveExistingPronunciation: false,
                translationSource: source
            )
        }
        generatedPronunciationIndices = generated
        // IDs are preserved by makeTranslatedLyric. Compare the entire payload: a
        // server-language switch can change only translatedText or translation timing.
        replaceTranslatedLyrics(results)

        // The generated Korean reading of English lyrics starts hidden. It is shown
        // only after the user turns pronunciation on; that choice is written back
        // by setPronunciationVisible(_:) so it carries over to later English songs.
        let autoShowEnglish = (UserDefaults.standard.object(
            forKey: Self.englishPronunciationPreferenceKey
        ) as? Bool) ?? false
        let defaultReading = autoShowEnglish && parsed.englishOnly && !generated.isEmpty
        arePronunciationsVisible = hasPronunciation && (pronunciationVisibilityPreference ?? defaultReading)
    }

    private func updateAvailablePronunciations(document: LyricDocument?) {
        let tags = (lyricsList.map { LyricsLayerAligner.pronunciationTracks(in: $0).map(\.lang) } ?? [])
            + Array(document?.transliterationsByLanguage.keys.sorted() ?? [])
        var seen = Set<String>()
        availablePronunciations = tags.compactMap { tag in
            guard let lang = LyricsLayerAligner.normalize(tag), seen.insert(lang).inserted else { return nil }
            let title = lang == "und"
                ? String(localized: "Unknown Language", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                : AppUILanguage.locale.localizedString(forIdentifier: lang) ?? lang
            return (lang: lang, title: title)
        }
    }

    func updateAutomaticServerTranslationSelection() {
        if hasExplicitServerTranslationSelection,
           selectedServerTranslationLang == nil || availableServerTranslations.contains(where: { $0.lang == selectedServerTranslationLang }) {
            return
        }
        hasExplicitServerTranslationSelection = false
        let target = LyricsTranslationSettings.normalizedLanguageCode(LyricsTranslationSettings.shared.targetLanguage)
        let targetTag = LyricsLayerAligner.normalize(target)
        let base = targetTag?.split(separator: "-").first.map(String.init)
        selectedServerTranslationLang = availableServerTranslations.first { $0.lang == targetTag }?.lang
            ?? availableServerTranslations.first {
                guard $0.lang != "und", let prefix = $0.lang.split(separator: "-").first else { return false }
                return LyricsTranslationSettings.normalizedLanguageCode(String(prefix)) == base
            }?.lang
    }

    // MARK: Helpers

    /// OpenSubsonic can return a TTML reading as a separate pronunciation track.
    /// Use its line clock to find the corresponding row before comparing the spans.
    nonisolated private static func serverReadingWords(for row: LyricDisplayRow, in readings: [LyricDisplayRow]) -> [LyricDisplayWord] {
        guard let start = row.startMs else { return [] }
        var best: LyricDisplayRow?
        var bestDistance = 251
        for candidate in readings where candidate.isSecondaryAgent == row.isSecondaryAgent {
            guard let candidateStart = candidate.startMs,
                  candidate.words.contains(where: { $0.endMs > $0.startMs }) else { continue }
            let distance = abs(start - candidateStart)
            if distance < bestDistance {
                best = candidate
                bestDistance = distance
            } else if distance == bestDistance {
                best = nil
            }
        }
        return best?.words ?? []
    }

    func applyCurrentLanguage() async {
        let syncTrace = DiagnosticsCenter.shared.begin(.lyricsSyncReady)
        var syncReady = false
        defer { syncTrace.finish(syncReady ? .success : .cancelled) }

        guard let list = lyricsList
        else {
            return
        }

        invalidateTranslationWork()
        let generation = languageGeneration

        // Discard the previous document's layers before loading the new language.
        state = .loading
        translatedLyrics = []
        pronunciationRows = []
        availablePronunciations = []
        generatedPronunciationIndices = []
        areTranslationsVisible = false
        arePronunciationsVisible = false

        var seen = Set<String>()


        availableLanguages =
        list.structuredLyrics
            .filter(\.isPrimaryLayer)
            .compactMap {
                $0.lang
            }
            .filter {
                seen.insert($0).inserted
            }

        availableServerTranslations = LyricsLayerAligner.translationTracks(in: list).compactMap { track in
            guard let lang = LyricsLayerAligner.normalize(track.lang) else { return nil }
            let title = Locale.current.localizedString(forLanguageCode: lang) ?? lang.uppercased()
            return (lang: lang, title: title)
        }
        // Dedupe by lang
        var seenTranslation = Set<String>()
        availableServerTranslations = availableServerTranslations.filter { seenTranslation.insert($0.lang).inserted }



        let best =
        lyricsService.selectBestLanguage(
            from: list,
            preferred: selectedLanguage
        )


        clearLineHighlight()


        if let structured = best {
            translationSettingsIdentity = LyricsTranslationSettings.shared.translationIdentity
            updateAutomaticServerTranslationSelection()
            await seedOriginalLyrics(from: structured, hideTranslations: false)
            guard generation == languageGeneration, !Task.isCancelled else { return }
            state = .loaded(structured)
            if hasTimedPlayback {
                if isShown { synchronizeSeekClock(to: playerState.pendingSeekPosition ?? playerState.position) }
                syncReady = true
                syncTrace.finish(.success)
            }
            let settings = LyricsTranslationSettings.shared
            guard settings.isTranslationEnabled else {
                reconcileTracking()
                return
            }

            let reveal = translationVisibilityPreference ?? settings.isAutoTranslateEnabled
            if hasStoredTranslation {
                areTranslationsVisible = reveal
                reconcileTracking()
                return
            }

            let resolvedSource = LyricsLanguage.resolvedSourceLanguage(from: structured.lang)
            let preferredTarget = LyricsTranslationSettings.normalizedLanguageCode(settings.targetLanguage)
            let finalTarget = preferredTarget == resolvedSource && canGenerateTranslation
                ? preferredTarget
                : LyricsTranslationSettings.resolvedTargetLanguage(preferred: preferredTarget, source: resolvedSource)
            let originalLines = translationSourceLines

            let cached: [TranslatedLyric]? = if settings.provider == .apple {
                LyricsTranslationService.shared.cachedTranslation(
                    songID: songId,
                    sourceLanguage: resolvedSource,
                    targetLanguage: finalTarget,
                    originalLines: originalLines,
                    strategyPreference: settings.strategyPreference,
                    customPrompt: settings.appleIntelligencePrompt
                )
            } else {
                TranslationCache.shared.get(
                    songID: songId,
                    sourceLang: resolvedSource,
                    targetLang: finalTarget,
                    provider: settings.provider,
                    originalLines: originalLines
                )
            }
            if let cached {
                applyClientTranslation(cached, reveal: reveal)
                reconcileTracking()
                return
            }

            if structured.synced, settings.isAutoTranslateEnabled, translationVisibilityPreference != false, needsTranslation,
               LumaPerformance.budget.allowsAutomaticTranslation {
                Task { [weak self] in
                    guard let self, self.languageGeneration == generation, !Task.isCancelled else { return }
                    await self.translateCurrentLyrics(rememberVisibility: false)
                }
            }
        } else { state = .empty }


        reconcileTracking()
    }



    func networkErrorMessage(
        from error: LyricsError
    ) -> String {


        if case .networkError(let msg) = error {

            return msg
        }


        return error.localizedDescription
    }
}
