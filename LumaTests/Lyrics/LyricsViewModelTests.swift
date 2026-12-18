// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import SwiftUI
import Foundation
import SwiftData
import SwiftSonic
import ImageIO
@testable import Luma

// MARK: - Mocks

@MainActor
final class MockPlayerService: PlayerServiceProtocol {
    let state = PlayerState()
    var seekCalledWith: TimeInterval?
    var seekDelay: Duration = .zero
    var seekCompletedWith: TimeInterval?
    var seekWasCancelled = false
    var playbackPosition: TimeInterval?
    /// Transport calls and queue starts, in order.
    var calls: [String] = []

    func currentPlaybackPosition() async -> TimeInterval? { playbackPosition }

    func play(tracks: [DisplayableSong], startIndex: Int) async throws {
        calls.append("play \(tracks.map(\.id).joined(separator: ",")) \(startIndex)")
    }
    func resume() async { calls.append("resume") }
    func pause() async { calls.append("pause") }
    func stop() async {}
    func skipToNext() async throws { calls.append("next") }
    func skipToPrevious() async throws { calls.append("previous") }
    /// Records the requested position, waits `seekDelay`, then records completion
    /// (and whether the waiting task was cancelled in the meantime).
    func seek(to target: TimeInterval) async {
        seekCalledWith = target
        try? await Task.sleep(for: seekDelay)
        seekWasCancelled = Task.isCancelled
        seekCompletedWith = target
    }
    func setRepeatMode(_ mode: RepeatMode) async { calls.append("repeat \(mode.rawValue)") }
    func toggleShuffle() async { calls.append("shuffle") }
    func appendToQueue(_ _: [DisplayableSong]) async {}
    func playNext(_ _: DisplayableSong) async {}
    func playNext(_ songs: [DisplayableSong]) async { calls.append("queue next \(songs.map(\.id).joined(separator: ","))") }
    func addToQueue(_ _: DisplayableSong) async {}
    func addToQueue(_ _: [DisplayableSong]) async {}
    func removeFromQueue(at _: Int) async {}
    func clearQueueHistory() async {}
    func clearUpNext() async {}
    func moveInQueue(fromIndex _: Int, toIndex _: Int) async {}
    func restoreSession() async { calls.append("restore") }
    func handleNetworkRestored() async {}
    var onPlayRadio: ((InternetRadioStation) -> Void)?
    func playRadio(_ station: InternetRadioStation) async throws {
        calls.append("radio \(station.id)")
        onPlayRadio?(station)
    }
    func playSmartShuffle() async throws {}
    func setAutoExtendEnabled(_ _: Bool) async {}
    func setVolume(_ _: Float) async {}
    func togglePlayPause() async {}
    func saveCurrentPosition() async {}
    func handleAppBecameActive() async {}
    func handleAppWillResignActive() async {}
    func handleAppDidEnterBackground() async {}
    func replayGainSettingsDidChange() async {}
    func crossfadeSettingsDidChange() async {}
    func gaplessSettingsDidChange() async {}
    nonisolated func stopAudioEngineSync() {}
}

// MARK: - Helpers

/// Builds a view model over an in-memory lyrics cache and a server mock that can never
/// connect. When `lyrics` is given it is cached for the song first, so `load()` is served
/// from the cache.
@MainActor
private func buildViewModel(
    songId trackID: String = "song-1",
    serverId accountID: UUID = UUID(),
    lyrics: LyricsList? = nil
) throws -> (model: LyricsViewModel, player: MockPlayerService) {
    let memoryOnly = ModelConfiguration(isStoredInMemoryOnly: true)
    let store = try ModelContainer(for: Schema([CachedLyrics.self]), configurations: memoryOnly)

    if let lyrics {
        let payload = try JSONEncoder().encode(lyrics)
        let writer = ModelContext(store)
        writer.insert(CachedLyrics(songId: trackID, serverId: accountID, jsonPayload: payload))
        try writer.save()
    }

    let player = MockPlayerService()
    let lyricsService = LyricsService(serverService: MockLyricsServerService(), modelContainer: store)
    let model = LyricsViewModel(
        songId: trackID,
        serverId: accountID,
        lyricsService: lyricsService,
        playerService: player,
        playerState: PlayerState()
    )
    return (model, player)
}

/// "Line 0", "Line 1" and "Line 2", synced to start at 0 s, 1 s and 2 s.
private func threeLineLyrics(offset: Int = 0) -> LyricsList {
    let timed = (0..<3).map { index in Line(value: "Line \(index)", start: index * 1000) }
    return LyricsList(structuredLyrics: [StructuredLyrics(lang: "en", synced: true, line: timed, offset: offset)])
}

/// Synced English next to unsynced French.
private func englishAndFrench() -> LyricsList {
    let english = StructuredLyrics(lang: "en", synced: true, line: [Line(value: "Hello", start: 0)])
    let french = StructuredLyrics(lang: "fr", synced: false, line: [Line(value: "Bonjour")])
    return LyricsList(structuredLyrics: [english, french])
}

/// Two English lines without any timestamps.
private func untimedLyrics() -> LyricsList {
    let rows = ["No timestamps here", "Still should not crash on load"].map { Line(value: $0) }
    return LyricsList(structuredLyrics: [StructuredLyrics(lang: "en", synced: false, line: rows)])
}

/// Feeds each playback time to `model` in order and checks the highlighted line after each one.
@MainActor
private func expectHighlights(
    _ model: LyricsViewModel,
    _ steps: [(elapsedMs: Int, line: Int?)],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    for step in steps {
        model.update(elapsedMs: step.elapsedMs)
        #expect(model.currentLineIndex == step.line, "after \(step.elapsedMs) ms", sourceLocation: sourceLocation)
    }
}

/// Loads `lyrics`, taps `lineIndex`, gives the seek task time to run, and reports the
/// position the player was asked to seek to.
@MainActor
private func seekTarget(afterTapping lineIndex: Int, in lyrics: LyricsList) async throws -> TimeInterval? {
    let (model, player) = try buildViewModel(lyrics: lyrics)
    await model.load()
    model.userTapped(lineIndex: lineIndex)
    try await Task.sleep(for: .milliseconds(50))
    return player.seekCalledWith
}

// MARK: - update(elapsedMs:)

@Suite("Lyrics tracking cache regressions")
@MainActor
struct LyricsTrackingCacheTests {
    @Test func distinctTimestampsAreRequired() {
        let untimedCases: [[Int?]] = [[], [nil, nil], [0], [0, 0, nil]]
        for starts in untimedCases {
            let lyrics = StructuredLyrics(lang: "en", synced: true,
                line: starts.map { Line(value: "Line", start: $0) })
            #expect(!LyricsViewModel.hasUsableTiming(lyrics))
        }
        let lyrics = StructuredLyrics(lang: "en", synced: false,
            line: [Line(value: "Untimed"), Line(value: "First", start: 0),
                   Line(value: "Duet", start: 0), Line(value: "Next", start: 1000)])
        #expect(LyricsViewModel.hasUsableTiming(lyrics))
    }

    @Test func replacingDocumentInvalidatesTrackingCache() throws {
        let (vm, _) = try buildViewModel()
        #expect(!vm.followsPlayback)
        vm.state = .loaded(threeLineLyrics().structuredLyrics[0])
        #expect(vm.followsPlayback)
        vm.state = .loaded(untimedLyrics().structuredLyrics[0])
        #expect(!vm.followsPlayback)
        vm.state = .loaded(threeLineLyrics().structuredLyrics[0])
        #expect(vm.followsPlayback)
        vm.state = .loading
        #expect(!vm.followsPlayback)
        vm.state = .empty
        #expect(!vm.followsPlayback)
    }
}

@Suite("Apple translation session lifecycle")
@MainActor
struct LyricsAppleTranslationSessionTests {
    @Test func englishLyricsWithNonverbalLinesAreRecognizedBeforeOfferingStoredTranslations() async throws {
        let lyrics = StructuredLyrics(lang: "en", synced: true, line: [
            Line(value: "We are walking down the road together", start: 0), Line(value: "♪", start: 3000)
        ])
        let (vm, _) = try buildViewModel(lyrics: LyricsList(structuredLyrics: [lyrics]))
        await vm.load()
        #expect(vm.hasEnglishOnlyLyrics)
        #expect(!LyricsLanguage.shouldTranslateRow("♪", targetCode: "en"))
        if AppLanguage.current == .english || LyricsTranslationSettings.shared.targetLanguage == "en" {
            vm.selectedServerTranslationLang = "ko"
            #expect(!vm.needsTranslation)
        }
    }

    @Test func changedTranslationSettingsDiscardOldClientResult() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        let original = try #require(vm.displayRows.first)
        vm.replaceTranslatedLyrics([
            TranslatedLyric(time: 0, originalText: original.text, translatedText: "이전 프롬프트 번역", isBlank: false, translationSource: .appleAPI)
        ], reveal: true)
        // Simulate a view model retained while the Settings screen changed its prompt.
        vm.translationSettingsIdentity = ["previous configuration"]
        let request = vm.appleTranslationRequestID
        await vm.refreshTranslationSettingsIfNeeded()
        #expect(vm.appleTranslationRequestID > request)
        #expect(!vm.translatedLyrics.contains { $0.translatedText == "이전 프롬프트 번역" })
        #expect(!vm.areTranslationsVisible)
        #expect(vm.translationSettingsIdentity == LyricsTranslationSettings.shared.translationIdentity)
    }

    @Test func ignoresOldAndInactiveSessions() throws {
        let (vm, _) = try buildViewModel()
        vm.appleTranslationRequestID = 2
        vm.isTranslating = true
        #expect(!vm.beginAppleTranslationSession(requestID: 1))
        #expect(vm.isTranslating)
        #expect(vm.beginAppleTranslationSession(requestID: 2))
        vm.isTranslating = false
        #expect(!vm.beginAppleTranslationSession(requestID: 2))
    }

    @Test func reportsTranslationFailureWithoutDiscardingLyrics() async throws {
        let (vm, _) = try buildViewModel(serverId: UUID(), lyrics: threeLineLyrics())
        await vm.load()
        await vm.failAppleTranslation(message: "Language download unavailable")
        #expect(vm.translationErrorMessage == "Language download unavailable")
        #expect(!vm.isTranslating)
        #expect(!vm.translatedLyrics.isEmpty)
    }
}

@Suite("LyricsViewModel — update(elapsedMs:)")
@MainActor
struct LyricsViewModelUpdateTests {
    @Test func overlappingTTMLWordClockOutlivesItsRowEmphasis() async throws {
        let structured = StructuredLyrics(lang: "ko", synced: true,
            line: [Line(value: "아름", start: 0), Line(value: "다음", start: 1500)])
        let (vm, _) = try buildViewModel(lyrics: LyricsList(structuredLyrics: [structured]))
        await vm.load()
        vm.rawTTMLData = Data("""
        <tt xmlns="http://www.w3.org/ns/ttml" xml:lang="ko"><body><div>
        <p begin="0" end="3"><span begin="0" end="1">아</span><span begin="1" end="3">름</span></p>
        <p begin="1.5" end="4"><span begin="1.5" end="4">다음</span></p>
        </div></body></tt>
        """.utf8)
        await vm.seedOriginalLyrics(from: structured, hideTranslations: false)
        vm.update(elapsedMs: 2_500)
        #expect(vm.currentLineIndex == 1)
        #expect(vm.emphasizedLineIndices == [1])
        #expect(vm.soundingWordRows == [0, 1])
        vm.update(elapsedMs: 3_100)
        #expect(vm.soundingWordRows == [1])
        vm.synchronizeSeekClock(to: 2.0)
        #expect(vm.soundingWordRows == [0, 1])
        vm.clearLineHighlight()
        #expect(vm.soundingWordRows.isEmpty)
    }

    @Test func lrcScrollStartsBeforeTheNextLineWithoutMovingItsHighlight() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics(offset: -125))
        await vm.load()
        vm.playerState.playbackState = .playing
        vm.synchronizeSeekClock(to: 0.825)
        vm.update(elapsedMs: 884)
        #expect(vm.scrollLineIndex == 0)
        vm.update(elapsedMs: 885)
        #expect(vm.scrollLineIndex == 1)
        #expect(vm.currentLineIndex == 0)
        #expect(vm.emphasizedLineIndices == [0])
        vm.update(elapsedMs: 985)
        vm.update(elapsedMs: 1_085)
        vm.update(elapsedMs: 1_124)
        #expect(vm.currentLineIndex == 0 && vm.scrollLineIndex == 1)
        vm.update(elapsedMs: 1_125)
        #expect(vm.currentLineIndex == 1 && vm.scrollLineIndex == 1)
        #expect(vm.emphasizedLineIndices == [1])

        vm.synchronizeSeekClock(to: 1.100)
        #expect(vm.currentLineIndex == 0 && vm.scrollLineIndex == 0)
        vm.playerState.playbackState = .paused
        vm.update(elapsedMs: 1_105)
        #expect(vm.currentLineIndex == 0 && vm.scrollLineIndex == 0)
    }

    @Test func restoredTranslationPreferenceRequiresActualTranslatedRows() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        vm.areTranslationsVisible = true
        #expect(!vm.isShowingTranslation)
        #expect(!vm.showsAutomaticallyGeneratedTranslationAttribution)

        // A new track only inherits the user's show/hide preference, not a claim
        // that this track already has visible translated text.
        let presentation = LyricsPresentationState()
        presentation.capture(from: vm)
        let (next, _) = try buildViewModel(songId: "song-2", lyrics: threeLineLyrics())
        await next.load()
        presentation.prepare(next)
        next.areTranslationsVisible = true
        #expect(!next.isShowingTranslation)
        #expect(!next.showsAutomaticallyGeneratedTranslationAttribution)

        next.translatedLyrics = next.translatedLyrics.map {
            TranslatedLyric(id: $0.id, time: $0.time, originalText: $0.originalText,
                translatedText: "번역", isBlank: $0.isBlank, translationSource: .appleAPI)
        }
        #expect(next.isShowingTranslation)
        #expect(next.showsAutomaticallyGeneratedTranslationAttribution)
        vm.setVisible(false)
        next.setVisible(false)
    }

    @Test func lateClockSampleCannotToggleTheHighlightedLineBackward() async throws {
        let (vm, _) = try buildViewModel(serverId: UUID(), lyrics: threeLineLyrics())
        await vm.load()
        vm.update(elapsedMs: 1_100)
        #expect(vm.currentLineIndex == 1)
        vm.update(elapsedMs: 990)
        #expect(vm.currentLineIndex == 1)
        #expect(vm.karaokePlaybackMs == 1_100)
        vm.update(elapsedMs: 1_200)
        #expect(vm.currentLineIndex == 1)
        // An explicit seek resets the common clock before evaluating its target.
        vm.karaokePlaybackMs = 900
        vm.update(elapsedMs: 900)
        #expect(vm.currentLineIndex == 0)
    }

    @Test func authoritativeClockCorrectionResynchronizesLyrics() async throws {
        let (vm, _) = try buildViewModel(serverId: UUID(), lyrics: threeLineLyrics())
        await vm.load()

        vm.update(elapsedMs: 1_100)
        #expect(vm.currentLineIndex == 1)

        // A correction larger than timestamp quantization is an actual player resync,
        // such as the engine clock settling after buffering.
        vm.update(elapsedMs: 700)
        #expect(vm.currentLineIndex == 0)
        #expect(vm.karaokePlaybackMs == 700)
    }

    @Test func nothingIsHighlightedBeforeLoading() throws {
        let (model, _) = try buildViewModel()
        expectHighlights(model, [(500, nil)])
    }

    @Test func highlightFollowsLineStarts() async throws {
        let (model, _) = try buildViewModel(lyrics: threeLineLyrics())
        await model.load()
        // Lines start at 0, 1000 and 2000 ms; the boundary belongs to the later line.
        expectHighlights(model, [(0, 0), (999, 0), (1000, 1), (2500, 2)])
    }

    @Test func negativeOffsetDelaysEveryLine() async throws {
        // OpenSubsonic: negative means later.
        let (model, _) = try buildViewModel(lyrics: threeLineLyrics(offset: -500))
        await model.load()
        // 1200 ms reads as 700 ms (still line 0); 1600 ms reads as 1100 ms.
        expectHighlights(model, [(1200, 0), (1600, 1)])
    }

    @Test func positiveOffsetAdvancesEveryLine() async throws {
        // OpenSubsonic: positive means sooner.
        let (model, _) = try buildViewModel(lyrics: threeLineLyrics(offset: 500))
        await model.load()
        // 400 ms reads as 900 ms (line 1 is not due until 1000); 600 ms reads as 1100 ms.
        expectHighlights(model, [(400, 0), (600, 1)])
    }

    @Test func highlightsSimultaneousTimestampLines() async throws {
        let sharedStart = [
            Line(value: "I'm starting with the man", start: 1000),
            Line(value: "(man in the mirror)", start: 1000),
            Line(value: "Next verse", start: 5000),
        ]
        let duet = LyricsList(structuredLyrics: [StructuredLyrics(lang: "en", synced: true, line: sharedStart, offset: 0)])
        let (model, _) = try buildViewModel(lyrics: duet)
        await model.load()

        // Both lines that start together stay lit until the next verse begins.
        let checkpoints: [(elapsedMs: Int, current: Int, active: Set<Int>)] = [
            (1000, 0, [0, 1]),
            (3000, 0, [0, 1]),
            (5000, 2, [2]),
        ]
        for point in checkpoints {
            model.update(elapsedMs: point.elapsedMs)
            #expect(model.currentLineIndex == point.current)
            #expect(model.activeLineIndices == point.active)
        }
    }

    @Test func untimedLyricsLoadWithoutTrappingOnGapCache() async throws {
        // Regression: empty timed-lead starts used to build `1..<0` and trap with
        // "Range requires lowerBound <= upperBound" during seedOriginalLyrics.
        let (model, _) = try buildViewModel(lyrics: untimedLyrics())
        await model.load()
        guard case .loaded = model.state else {
            Issue.record("Expected loaded unsynced lyrics")
            return
        }
        expectHighlights(model, [(1_000, nil)])
        #expect(!model.followsPlayback)
    }

    @Test func lrcLongPhraseIsNotReplacedByDotsTooEarly() async throws {
        let phrases: [(text: String, startMs: Int)] = [
            ("First line", 0),
            ("Second line", 3_000),
            ("This phrase is still being sung", 6_000),
            ("After the musical break", 20_000),
        ]
        let timed = phrases.map { Line(value: $0.text, start: $0.startMs) }
        let (model, _) = try buildViewModel(lyrics: LyricsList(structuredLyrics: [
            StructuredLyrics(lang: "en", synced: true, line: timed)
        ]))
        await model.load()

        // The former fixed hold switched to dots at about 8.3 s, even though the
        // LRC line can still be sung. Keep the phrase visible at that point.
        expectHighlights(model, [(8_500, 2)])
        #expect(model.instrumentalGapProgress == nil)

        // Once the conservative phrase window has elapsed, the genuinely long
        // remaining interval may use the instrumental indicator.
        expectHighlights(model, [(16_000, nil)])
        #expect(model.instrumentalGapProgress != nil)
    }
}

// MARK: - userTapped(lineIndex:)

@Suite("LyricsViewModel — userTapped(lineIndex:)")
@MainActor
struct LyricsViewModelSeekTests {

    @Test func lyricTapScrollsImmediatelyAndIgnoresOldCompletion() async throws {
        let (model, player) = try buildViewModel(lyrics: threeLineLyrics())
        await model.load()

        // A slow first seek: the tapped line is shown at once, before the player answers.
        player.seekDelay = .milliseconds(180)
        model.userTapped(lineIndex: 2)
        #expect(model.currentLineIndex == 2)
        #expect(model.pendingSeekScrollIndex == 2)
        #expect(model.interpolatedElapsedMs() == 2_000)
        try await Task.sleep(for: .milliseconds(20))

        // A quicker second tap overtakes it; the first seek finishing late must not win.
        player.seekDelay = .milliseconds(10)
        model.userTapped(lineIndex: 1)
        #expect(model.currentLineIndex == 1)
        try await Task.sleep(for: .milliseconds(220))
        #expect(model.currentLineIndex == 1)
        #expect(model.lastDisplayedPositionMs == 1_000)
        #expect(player.seekCalledWith == 1)
    }

    @Test func pendingFileSeekPinsLyricsDespiteStaleClockAndAllowsTinyBackwardsSeeks() async throws {
        let (model, _) = try buildViewModel(lyrics: threeLineLyrics())
        await model.load()
        let transport = model.playerState
        transport.position = 0
        transport.pendingSeekPosition = 2
        model.synchronizeSeekClock(to: 2)
        #expect(model.currentLineIndex == 2)
        for _ in 0..<5 { #expect(model.interpolatedElapsedMs() == 2_000) }

        transport.pendingSeekPosition = nil
        model.synchronizeSeekClock(to: 1.01)
        #expect(model.currentLineIndex == 1)
        model.synchronizeSeekClock(to: 0.99)
        #expect(model.currentLineIndex == 0)
        #expect(model.karaokePlaybackMs == 990)
    }

    @Test func tapSeeksToTheLineStart() async throws {
        // Line 1 starts at 1000 ms with no offset, so the player seeks to 1.0 s.
        let requested = try await seekTarget(afterTapping: 1, in: threeLineLyrics())
        #expect(requested == 1.0)
    }

    @Test func tapSeekAddsTheLyricOffset() async throws {
        // Line 0 starts at 0 ms; a -200 ms offset (later) makes it (0 + 200) / 1000 = 0.2 s.
        let requested = try await seekTarget(afterTapping: 0, in: threeLineLyrics(offset: -200))
        #expect(requested == 0.2)
    }

    @Test func tapOnUntimedLyricsDoesNotSeek() async throws {
        let plain = StructuredLyrics(lang: "en", synced: false, line: [Line(value: "Hello")])
        let requested = try await seekTarget(afterTapping: 0, in: LyricsList(structuredLyrics: [plain]))
        #expect(requested == nil)
    }

    @Test func tapPastTheLastLineDoesNotSeek() async throws {
        let requested = try await seekTarget(afterTapping: 99, in: threeLineLyrics())
        #expect(requested == nil)
    }
}

// MARK: - Auto-scroll

@Suite("LyricsViewModel — auto-scroll")
@MainActor
struct LyricsViewModelScrollTests {

    @Test func enhancedServerPronunciationKeepsSeparateCueTimes() async throws {
        let primary = StructuredLyrics(lang: "en", synced: true,
            line: [Line(value: "We sing", start: 1000)], kind: .main,
            cueLine: [CueLine(index: 0, start: 1000, end: 3000, value: "We sing", cue: [
                LyricCue(start: 1000, end: 2000, value: "We", byteStart: 0, byteEnd: 2),
                LyricCue(start: 2000, end: 3000, value: "sing", byteStart: 3, byteEnd: 7)
            ])])
        let reading = StructuredLyrics(lang: "en", synced: true,
            line: [Line(value: "위 싱", start: 1030)], kind: .pronunciation,
            cueLine: [CueLine(index: 0, start: 1030, end: 3000, value: "위 싱", cue: [
                LyricCue(start: 1030, end: 1970, value: "위", byteStart: 0, byteEnd: 3),
                LyricCue(start: 2040, end: 3000, value: "싱", byteStart: 4, byteEnd: 7)
            ])])
        let (vm, _) = try buildViewModel(lyrics: LyricsList(structuredLyrics: [primary, reading]))
        await vm.load()
        let pairs = try #require(vm.pronunciationPairs.first)
        #expect(pairs.map(\.original.text) == ["We", "sing"])
        #expect(pairs.flatMap(\.readings).map(\.startMs) == [1030, 2040])
        #expect(vm.translatedLyrics.first?.pronunciationText == "위 싱")
    }

    @Test func providedReadingColumnsPreserveWordTimingAndRenderAllLayers() async throws {
        let structured = StructuredLyrics(lang: "en", synced: true,
            line: [Line(value: "We carry this melody", start: 0), Line(value: "Home again", start: 5000)])
        let (vm, _) = try buildViewModel(lyrics: LyricsList(structuredLyrics: [structured]))
        await vm.load()
        vm.rawTTMLData = Data("""
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:a="http://itunes.apple.com/lyric-ttml-extensions" xml:lang="en">
        <head><metadata><iTunesMetadata>
        <translations><translation xml:lang="ko"><text for="L1">우리는 이 노래를 간직해</text></translation></translations>
        <transliterations><transliteration xml:lang="en-Hang"><text for="L1"><span begin="0" end="1">위 </span><span begin="1" end="2">캐리 </span><span begin="2" end="3">디스 </span><span begin="3" end="4">멜로디</span></text></transliteration></transliterations>
        </iTunesMetadata></metadata></head>
        <body><div><p a:key="L1" begin="0" end="4"><span begin="0" end="1">We </span><span begin="1" end="2">carry </span><span begin="2" end="3">this </span><span begin="3" end="4">melody</span></p><p a:key="L2" begin="5" end="7">Home again</p></div></body></tt>
        """.utf8)
        await vm.seedOriginalLyrics(from: structured, hideTranslations: false)
        vm.update(elapsedMs: 1500)
        #expect(vm.pronunciationPairs[0].count == 4)
        #expect(!vm.generatedPronunciationIndices.contains(0))
        #expect(vm.pronunciationPairs[0][1].readings.first?.startMs == 1000)
        let line = try #require(vm.translatedLyrics.first)
        #expect(line.translatedText == "우리는 이 노래를 간직해")
        for browsing in [false, true] {
            vm.isUserScrolling = browsing
            let fixture = VStack(alignment: .leading, spacing: 32) {
                ForEach(Array(vm.translatedLyrics.enumerated()), id: \.offset) { index, line in
                    LyricsPlaybackLineRow(viewModel: vm, index: index, line: line, showTranslation: true,
                        pronunciationText: line.pronunciationText, reduceMotion: true, onTap: {})
                }
            }.padding(.vertical, 24).frame(width: 402).background(Color(red: 0.25, green: 0.10, blue: 0.09))
            let renderer = ImageRenderer(content: fixture)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            #expect(image.width == 804 && image.height > 200 && image.height < 1200)
            let name = browsing ? "luma-reading-columns-browsing.png" : "luma-reading-columns.png"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
        }
    }

    @Test func renderPlaybackAndBrowsingFixtures() async throws {
        let text = ["A little light across the sky", "We carry every moment home",
                    "우리 함께 걷는 이 길 위에", "And let the morning find us here"]
        let lyrics = LyricsList(structuredLyrics: [StructuredLyrics(lang: "en", synced: true,
            line: text.enumerated().map { Line(value: $0.element, start: $0.offset * 4000) })])
        let (vm, _) = try buildViewModel(lyrics: lyrics)
        await vm.load()
        vm.update(elapsedMs: 4500)
        #expect(vm.currentLineIndex == 1)
        for browsing in [false, true] {
            vm.isUserScrolling = browsing
            let fixture = VStack(alignment: .leading, spacing: 32) {
                ForEach(Array(vm.translatedLyrics.enumerated()), id: \.offset) { index, line in
                    LyricsPlaybackLineRow(viewModel: vm, index: index, line: line,
                        showTranslation: false, reduceMotion: true, onTap: {})
                }
            }
            .padding(.vertical, 48).frame(width: 402)
            .background(LinearGradient(colors: [Color(red: 0.20, green: 0.12, blue: 0.25),
                Color(red: 0.32, green: 0.19, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
            let renderer = ImageRenderer(content: fixture)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            #expect(image.width == 804 && image.height > 700)
            let name = browsing ? "luma-lyrics-browsing.png" : "luma-lyrics-following.png"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
        }
    }

    /// Slightly longer than the idle window after which reading hands back to playback.
    private var pastIdleWindow: Duration { .seconds(LyricsViewModel.scrollIdleSeconds + 0.2) }

    @Test func dragStartMarksTheUserAsScrolling() throws {
        let (model, _) = try buildViewModel()
        #expect(!model.isUserScrolling)
        model.userStartedScrolling()
        #expect(model.isUserScrolling)
        #expect(model.followState == .userDragging)
    }

    @Test func holdingLyricsDoesNotResumeUntilScrollEnds() async throws {
        let (model, _) = try buildViewModel()
        let startToken = model.scrollRestoreToken

        // A finger that stays down keeps the user in control past the idle window.
        model.userStartedScrolling()
        #expect(model.isUserScrolling)
        try await Task.sleep(for: pastIdleWindow)
        #expect(model.isUserScrolling)
        #expect(model.scrollRestoreToken == startToken)

        // Lifting it starts the reading countdown, which then hands back to playback.
        model.userStoppedScrolling()
        #expect(model.followState == .userReading)
        try await Task.sleep(for: pastIdleWindow)
        #expect(!model.isUserScrolling)
        #expect(model.followState == .reacquiringFollow)
        #expect(model.scrollRestoreToken == startToken + 1)

        // A further scroll end then completes the hand-back.
        model.userStoppedScrolling()
        #expect(model.followState == .followingPlayback)
    }

    @Test func renewedDragCancelsPendingResume() async throws {
        let (model, _) = try buildViewModel()
        model.userStartedScrolling()
        model.userStoppedScrolling()
        model.userStartedScrolling()
        try await Task.sleep(for: pastIdleWindow)
        #expect(model.isUserScrolling)
        #expect(model.scrollRestoreToken == 0)
        #expect(model.resumeTask == nil)
    }

    @Test func idleWithoutADragSchedulesNoRestore() throws {
        let (model, _) = try buildViewModel()
        model.userStoppedScrolling()
        #expect(model.resumeTask == nil)
    }

    @Test func lockScreenReturnRebasesToTheEnginePositionBeforeTracking() async throws {
        let (vm, player) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        vm.playerState.playbackState = .playing
        vm.setVisible(true)
        vm.playerState.position = 0.2
        vm.update(elapsedMs: 200)
        vm.setScenePhase(.background)
        player.playbackPosition = 2.4
        let token = vm.scrollRestoreToken
        vm.setScenePhase(.active)
        #expect(vm.trackingTask == nil)
        try await Task.sleep(for: .milliseconds(60))
        #expect(vm.currentLineIndex == 2)
        #expect(vm.scrollLineIndex == 2)
        #expect(vm.scrollRestoreToken == token + 1)
        #expect(vm.trackingTask != nil)
        vm.setVisible(false)
    }

    @Test func backgroundCancelsReadingAndResynchronizesOnReturn() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        vm.setVisible(true)
        vm.userStartedScrolling()
        vm.userStoppedScrolling()
        vm.setScenePhase(.background)
        let token = vm.scrollRestoreToken
        #expect(vm.followState == .suspended)
        #expect(vm.resumeTask == nil)
        try await Task.sleep(for: .seconds(LyricsViewModel.scrollIdleSeconds + 0.1))
        #expect(vm.scrollRestoreToken == token)
        vm.setScenePhase(.active)
        #expect(vm.followState == .followingPlayback)
        #expect(vm.scrollRestoreToken == token + 1)
        vm.setVisible(false)
        #expect(vm.followState == .suspended)
    }

    @Test func generatedPronunciationIsSeparateFromOriginalAndHasNoInventedTiming() async throws {
        let primary = StructuredLyrics(lang: "ko", synced: true,
            line: [Line(value: "우리의 노래", start: 0), Line(value: "함께 가자", start: 1000)])
        let (vm, _) = try buildViewModel(lyrics: LyricsList(structuredLyrics: [primary]))
        await vm.load()
        #expect(vm.hasPronunciation)
        #expect(vm.generatedPronunciationIndices == [0, 1])
        #expect(vm.displayRows[0].text == "우리의 노래")
        #expect(vm.pronunciationRows[0].isEmpty) // no manufactured syllable timestamps
        #expect(!vm.arePronunciationsVisible)
        vm.togglePronunciationVisibility()
        #expect(vm.arePronunciationsVisible)
    }
}

// MARK: - Language selection

@Suite("LyricsViewModel — selectLanguage")
@MainActor
struct LyricsViewModelLanguageTests {

    @Test func switchingLanguageSwapsTheSetAndClearsTheHighlight() async throws {
        let (model, _) = try buildViewModel(lyrics: englishAndFrench())
        await model.load()
        // load() picks a language by itself; remember which.
        let autoPicked = model.selectedLanguage
        // Give the highlight a value so that clearing it is observable.
        model.update(elapsedMs: 0)

        await model.selectLanguage("fr")
        #expect(model.selectedLanguage == "fr")
        #expect(model.currentLineIndex == nil)

        // Only when the language really changed must the French set be on screen.
        guard autoPicked != "fr" else { return }
        guard case .loaded(let shown) = model.state else {
            Issue.record("Expected .loaded state after language switch")
            return
        }
        #expect(shown.lang == "fr")
    }

    @Test func reselectingTheCurrentLanguageLeavesStateAlone() async throws {
        let (model, _) = try buildViewModel(lyrics: englishAndFrench())
        await model.load()
        guard let current = model.selectedLanguage else { return }
        let before = model.state
        await model.selectLanguage(current)
        #expect(model.state == before)
    }
}

// MARK: - activeChorusBlock (x-bg timing)

/// Two lead lines, the first one carrying a background "(Change)" that starts 250 ms
/// earlier and ends at 120.8 s.
private func backingVocalLyrics() -> LyricsList {
    let lead = LyricsAgent(id: "lead", role: "main")
    let choir = LyricsAgent(id: "choir", role: "bg")
    let rows = [
        Line(value: "Just lift yourself (Change)", start: 120_400),
        Line(value: "You know", start: 122_100),
    ]
    return LyricsList(structuredLyrics: [
        StructuredLyrics(
            lang: "en",
            synced: true,
            line: rows,
            agents: [lead, choir],
            cueLine: [
                CueLine(index: 0, start: 120_400, value: "Just lift yourself", agentId: "lead", cue: [
                    LyricCue(start: 120_400, end: 121_000, value: "Just", byteStart: 0, byteEnd: 3),
                ]),
                CueLine(index: 0, start: 120_150, value: "(Change)", agentId: "choir", cue: [
                    LyricCue(start: 120_150, end: 120_800, value: "(Change)", byteStart: 0, byteEnd: 7),
                ]),
                CueLine(index: 1, start: 122_100, value: "You know", agentId: "lead", cue: [
                    LyricCue(start: 122_100, end: 123_000, value: "You know", byteStart: 0, byteEnd: 7),
                ]),
            ]
        )
    ])
}

@Suite("LyricsViewModel — activeChorusBlock")
@MainActor
struct LyricsViewModelChorusTests {

    @Test func chorusEndIsExclusive() async throws {
        let (model, _) = try buildViewModel(lyrics: backingVocalLyrics())
        await model.load()

        // The background span runs 120_150 ..< 120_800: inside it, and one ms before
        // its end, the block shows; at the end itself and after, it is hidden.
        let checkpoints: [(elapsedMs: Int, visible: Bool)] = [
            (120_400, true),
            (120_799, true),
            (120_800, false),
            (120_801, false),
        ]
        for point in checkpoints {
            model.update(elapsedMs: point.elapsedMs)
            #expect(model.activeChorusBlock(at: 0)?.isVisible == point.visible, "at \(point.elapsedMs) ms")
        }
    }
}

// MARK: - load() — availableLanguages and auto-pick

@Suite("LyricsViewModel — load()")
@MainActor
struct LyricsViewModelLoadTests {

    @Test func loadListsEveryCachedLanguage() async throws {
        let (model, _) = try buildViewModel(lyrics: englishAndFrench())
        await model.load()
        let languages = model.availableLanguages
        #expect(languages.contains("en"))
        #expect(languages.contains("fr"))
        #expect(languages.count == 2)
    }

    @Test func loadSettlesOnSomeLanguageFromTheCache() async throws {
        // Which language wins for a given locale is LyricsService's job and is tested
        // there; here it is enough that a cached multi-language payload ends up loaded.
        let (model, _) = try buildViewModel(lyrics: englishAndFrench())
        await model.load()
        if case .loaded = model.state { return }
        Issue.record("Expected .loaded after successful load, got \(model.state)")
    }

    @Test func loadWithoutCacheOrServerEndsInError() async throws {
        // The mock cannot build a client and nothing is cached, so the fetch fails with a
        // generic error (LumaError.notImplemented), not LyricsError.notSupportedByServer:
        // the view model must land in .error rather than .unsupported.
        let (model, _) = try buildViewModel(lyrics: nil)
        await model.load()
        if case .error = model.state { return }
        Issue.record("Expected .error when network unavailable and cache empty, got \(model.state)")
    }

    @Test func loadOfAnEmptyCachedPayloadIsEmpty() async throws {
        // A cached LyricsList with no sets at all leaves nothing to show.
        let (model, _) = try buildViewModel(lyrics: LyricsList(structuredLyrics: []))
        await model.load()
        #expect(model.state == .empty)
    }
}

@Suite("Release candidate lyrics language lifecycle")
@MainActor
struct LyricsLanguageLifecycleTests {
    @Test func obsoleteFailuresDoNotPersistAcrossLanguageChanges() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        vm.appleTranslationRequestID = 20
        await vm.failAppleTranslation(message: "Old failure", requestID: 20)
        #expect(vm.translationErrorMessage == "Old failure")
        vm.invalidateTranslationWork()
        #expect(vm.translationErrorMessage == nil)
        await vm.failAppleTranslation(message: "Late failure", requestID: 20)
        #expect(vm.translationErrorMessage == nil)
        vm.translationErrorMessage = "Previous provider"
        vm.clearTranslation()
        #expect(vm.translationErrorMessage == nil)
    }

    @Test func serverSelectionRejectsThePreviousClientTranslation() async throws {
        let (vm, _) = try buildViewModel()
        let original = StructuredLyrics(lang: "en", synced: true, line: [Line(value: "Hello", start: 0)])
        let french = StructuredLyrics(lang: "fr", synced: true,
            line: [Line(value: "Bonjour", start: 0)], kind: .translation)
        vm.lyricsList = LyricsList(structuredLyrics: [original, french])
        vm.state = .loaded(original)
        vm.appleTranslationRequestID = 10
        vm.isTranslating = true
        let oldWork = Task<Void, Error> { try await Task.sleep(for: .seconds(20)) }
        defer { oldWork.cancel() }
        vm.translationTask = oldWork
        await vm.selectServerTranslation(lang: "fr")
        await vm.applyAppleTranslation(["Obsolete"], chorusTexts: [], requestID: 10, trackID: vm.songId)
        #expect(oldWork.isCancelled)
        #expect(!vm.isTranslating)
        #expect(vm.areTranslationsVisible)
        #expect(vm.translatedLyrics.map(\.translatedText) == ["Bonjour"])
    }

    @Test func serverLanguageSwitchReplacesOnlyTranslationAndKeepsRowIdentity() async throws {
        let (vm, _) = try buildViewModel()
        let original = StructuredLyrics(lang: "en", synced: true,
            line: [Line(value: "Hello", start: 0), Line(value: "Goodbye", start: 1000)])
        let french = StructuredLyrics(lang: "fr", synced: true,
            line: [Line(value: "Bonjour", start: 0), Line(value: "Au revoir", start: 1000)], kind: .translation)
        let korean = StructuredLyrics(lang: "ko", synced: true,
            line: [Line(value: "안녕", start: 0), Line(value: "잘 가", start: 1000)], kind: .translation)
        vm.lyricsList = LyricsList(structuredLyrics: [original, french, korean])
        vm.state = .loaded(original)
        await vm.selectServerTranslation(lang: "fr")
        #expect(vm.translatedLyrics.map(\.translatedText) == ["Bonjour", "Au revoir"])
        let ids = vm.translatedLyrics.map(\.id)
        await vm.selectServerTranslation(lang: "ko")
        #expect(vm.translatedLyrics.map(\.translatedText) == ["안녕", "잘 가"])
        #expect(vm.translatedLyrics.map(\.id) == ids)
        #expect(vm.translatedLyrics.map(\.originalText) == ["Hello", "Goodbye"])
    }

    @Test func staleAppleResultCannotCancelTheCurrentWatchdog() async throws {
        let (vm, _) = try buildViewModel()
        vm.appleTranslationRequestID = 2
        vm.isTranslating = true
        let watchdog = Task<Void, Never> { try? await Task.sleep(for: .seconds(20)) }
        defer { watchdog.cancel() }
        vm.appleTranslationTimeoutTask = watchdog
        await vm.applyAppleTranslation([], chorusTexts: [], requestID: 1, trackID: vm.songId)
        #expect(!watchdog.isCancelled)
        #expect(vm.appleTranslationTimeoutTask != nil)
        #expect(vm.isTranslating)
    }

    @Test func cancelledLoadDoesNotChangeTheExistingPresentation() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        vm.state = .empty
        let task = Task { await vm.load() }
        task.cancel()
        await task.value
        #expect(vm.state == .empty)
    }
}

@Suite("Lyrics presentation lifetime")
@MainActor
struct LyricsPresentationLifetimeTests {
    @Test func changingPlayerSurfacesRetainsUserBrowsing() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        vm.setVisible(true)
        vm.userStartedScrolling()
        vm.userStoppedScrolling()
        #expect(vm.followState == .userReading)
        vm.setVisible(false)
        #expect(vm.followState == .suspended)
        vm.setVisible(true)
        #expect(vm.followState == .userReading)
        #expect(vm.resumeTask != nil)
        vm.setVisible(false)
    }

    @Test func reopeningRestoresExplicitServerLanguageAndBothLayers() async throws {
        let lyrics = LyricsList(structuredLyrics: [
            StructuredLyrics(lang: "en", synced: true, line: [
                Line(value: "We sing together", start: 1000), Line(value: "We walk together", start: 3000)
            ]),
            StructuredLyrics(lang: "fr_CA", synced: true, line: [
                Line(value: "Nous chantons ensemble", start: 1000), Line(value: "Nous marchons ensemble", start: 3000)
            ], kind: .translation),
            StructuredLyrics(lang: "en", synced: true, line: [
                Line(value: "위 싱 투게더", start: 1000), Line(value: "위 워크 투게더", start: 3000)
            ], kind: .pronunciation)
        ])
        let (first, _) = try buildViewModel(lyrics: lyrics)
        let session = LyricsPresentationState()
        await first.load()
        #expect(first.canShowLyricLayers(translationEnabled: true))
        #expect(first.canShowLyricLayers(translationEnabled: false))
        await first.selectServerTranslation(lang: "fr_CA")
        first.setPronunciationVisible(true)
        session.capture(from: first)

        let (second, _) = try buildViewModel(serverId: first.serverId, lyrics: lyrics)
        session.prepare(second)
        await second.load()
        #expect(second.selectedServerTranslationLang == "fr-ca")
        #expect(second.areTranslationsVisible)
        #expect(second.arePronunciationsVisible)
        #expect(second.translatedLyrics.first?.translatedText == "Nous chantons ensemble")
        #expect(second.translatedLyrics.first?.pronunciationText == "위 싱 투게더")

        second.clearTranslation()
        second.togglePronunciationVisibility()
        session.capture(from: second)
        let (third, _) = try buildViewModel(serverId: first.serverId, lyrics: lyrics)
        session.prepare(third)
        await third.load()
        #expect(!third.areTranslationsVisible && third.hasStoredTranslation)
        #expect(!third.arePronunciationsVisible && third.hasPronunciation)
        #expect(third.selectedServerTranslationLang == "fr-ca")
    }

    @Test func restoredLayerPreferencesOnlyShowDataFromTheNewSong() async throws {
        let original = StructuredLyrics(lang: "ko", synced: false, line: [Line(value: "다음 곡")])
        let libraryLyrics = LyricsList(structuredLyrics: [original])
        let (first, _) = try buildViewModel(songId: "first", lyrics: libraryLyrics)
        await first.load()
        first.translatedLyrics = [TranslatedLyric(time: 0, originalText: "Hello",
            translatedText: "안녕", pronunciationText: "헬로", isBlank: false)]
        first.revealTranslation()
        first.setPronunciationVisible(true)
        #expect(first.isShowingTranslation && first.isShowingPronunciation)

        let session = LyricsPresentationState()
        session.capture(from: first)
        let (next, _) = try buildViewModel(songId: "next", serverId: first.serverId, lyrics: libraryLyrics)
        session.prepare(next)
        #expect(next.translationVisibilityPreference == true)
        #expect(next.pronunciationVisibilityPreference == true)
        #expect(!next.isShowingTranslation && !next.isShowingPronunciation)
        await next.load()
        #expect(!next.isShowingTranslation)
        #expect(next.translatedLyrics.allSatisfy { $0.originalText != "Hello" && $0.pronunciationText != "헬로" })

        next.translatedLyrics = [TranslatedLyric(time: 0, originalText: "다음 곡",
            translatedText: "다음 곡", pronunciationText: " 다음 곡 ", isBlank: false)]
        next.areTranslationsVisible = true
        next.arePronunciationsVisible = true
        #expect(!next.isShowingTranslation && !next.isShowingPronunciation)
        #expect(!next.hasStoredTranslation && !next.hasPronunciation)

        first.state = .loading
        #expect(!first.isShowingTranslation && !first.isShowingPronunciation)
    }

    @Test func automaticallyShownPronunciationIsNotCarriedToTheNextLyricsScreen() async throws {
        let primary = StructuredLyrics(lang: "ko", synced: true,
            line: [Line(value: "우리의 노래", start: 0), Line(value: "함께 가자", start: 1000)])
        let lyrics = LyricsList(structuredLyrics: [primary])
        let (first, _) = try buildViewModel(songId: "first", lyrics: lyrics)
        await first.load()
        #expect(first.hasPronunciation)
        #expect(first.pronunciationVisibilityPreference == nil)
        // Shown without the user asking for it.
        first.arePronunciationsVisible = true
        #expect(first.isShowingPronunciation)

        let session = LyricsPresentationState()
        session.capture(from: first)
        let (next, _) = try buildViewModel(songId: "next", serverId: first.serverId, lyrics: lyrics)
        session.prepare(next)
        #expect(next.pronunciationVisibilityPreference == nil)
        await next.load()
        #expect(next.hasPronunciation)
        #expect(!next.arePronunciationsVisible)
    }

    @Test func cachedChorusTranslationPreservesFreshPronunciationAndRowID() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        vm.translatedLyrics = [TranslatedLyric(time: 0, originalText: "We sing", translatedText: "",
            pronunciationText: "위 싱", isBlank: false)]
        let originalID = vm.translatedLyrics.first?.id
        vm.applyClientTranslation([TranslatedLyric(time: 0, originalText: "We sing", translatedText: "",
            backgroundTranslation: "코러스", isBlank: false, translationSource: .appleAPI)], reveal: true)
        #expect(vm.needsTranslation && vm.hasStoredTranslation && vm.areTranslationsVisible)
        #expect(vm.hasPronunciation)
        #expect(vm.translatedLyrics.first?.pronunciationText == "위 싱")
        #expect(vm.translatedLyrics.first?.id == originalID)
    }

    @Test func unmatchedServerLayerIsAvailableWithoutClientTranslation() async throws {
        let primary = StructuredLyrics(lang: "en", synced: false, line: [Line(value: "♪")])
        let supplied = StructuredLyrics(lang: nil, synced: false, line: [Line(value: "Instrumental")], kind: .translation)
        let (vm, _) = try buildViewModel(lyrics: LyricsList(structuredLyrics: [primary, supplied]))
        await vm.load()
        #expect(vm.availableServerTranslations.map(\.lang) == ["und"])
        #expect(vm.canShowLyricLayers(translationEnabled: true))
        await vm.selectServerTranslation(lang: "und")
        #expect(vm.hasStoredTranslation && vm.areTranslationsVisible)
        #expect(vm.translatedLyrics.first?.translatedText == "Instrumental")
        await vm.selectServerTranslation(lang: nil)
        #expect(!vm.hasStoredTranslation && !vm.areTranslationsVisible)
    }

    @Test func cueOnlyServerTranslationIsRecognized() async throws {
        let primary = StructuredLyrics(lang: "en", synced: true, line: [Line(value: "We sing", start: 1000)])
        let supplied = StructuredLyrics(lang: "fr", synced: true, kind: .translation, cueLine: [
            CueLine(index: 0, start: 1000, value: "Nous chantons", cue: [])
        ])
        let (vm, _) = try buildViewModel(lyrics: LyricsList(structuredLyrics: [primary, supplied]))
        await vm.load()
        await vm.selectServerTranslation(lang: "fr")
        #expect(vm.hasStoredTranslation)
        #expect(vm.translatedLyrics.first?.translatedText == "Nous chantons")
    }

    @Test func clockRebasesAfterFailedSeekAndEngineRewind() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        vm.playerState.position = 0.2
        vm.playerState.pendingSeekPosition = 40
        #expect(vm.interpolatedElapsedMs() == 40_000)
        vm.playerState.pendingSeekPosition = nil
        let restored = vm.interpolatedElapsedMs()
        #expect(restored == 200)
        vm.update(elapsedMs: restored)
        #expect(vm.currentLineIndex == 0)
        vm.synchronizeSeekClock(to: 2.2)
        vm.playerState.position = 1.2
        let rewound = vm.interpolatedElapsedMs()
        #expect(rewound == 1200)
        vm.update(elapsedMs: rewound)
        #expect(vm.currentLineIndex == 1)
    }

    @Test func pausedLyricsRebaseToTransportInsteadOfPredictedWordFill() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        vm.playerState.position = 0.95
        vm.playerState.playbackState = .playing
        vm.setVisible(true)
        vm.update(elapsedMs: 1100)
        #expect(vm.currentLineIndex == 1)
        vm.playerState.playbackState = .paused
        vm.reconcileTracking()
        #expect(vm.currentLineIndex == 0)
        #expect(vm.presentationTimeMs() == 950)
        vm.setVisible(false)
    }

    @Test func outgoingViewCannotStopIncomingLyricsOrClearChrome() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        vm.playerState.playbackState = .playing
        let outgoing = UUID(), incoming = UUID()
        vm.setVisible(true, owner: outgoing)
        vm.setVisible(true, owner: incoming)
        vm.prefersHiddenChrome = true
        vm.setVisible(false, owner: outgoing)
        vm.setVisible(false, owner: outgoing) // Late/duplicate disappearance.
        vm.setVisible(false) // A legacy caller cannot release the incoming owner.
        #expect(vm.isShown)
        #expect(vm.prefersHiddenChrome)
        #expect(vm.trackingTask != nil)
        vm.playerState.position = 1.2
        try await Task.sleep(for: .milliseconds(180))
        #expect(vm.currentLineIndex == 1)
        vm.setVisible(false, owner: incoming)
        #expect(!vm.isShown && vm.trackingTask == nil)
        #expect(!vm.prefersHiddenChrome)
    }

    @Test func reopeningWhilePausedImmediatelyRestoresTheCurrentLyric() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        await vm.load()
        vm.playerState.playbackState = .paused
        vm.setVisible(true)
        vm.setVisible(false)
        vm.playerState.position = 2.2
        let restore = vm.scrollRestoreToken
        vm.setVisible(true)
        #expect(vm.scrollLineIndex == 2)
        #expect(vm.scrollRestoreToken > restore)
        #expect(vm.trackingTask == nil)
        vm.setVisible(false)
    }

    @Test func sameSongResumesAfterBackgroundPauseAndPanelChanges() async throws {
        let (vm, _) = try buildViewModel(lyrics: threeLineLyrics())
        let host = UUID(), portrait = UUID(), landscape = UUID()
        vm.playerState.playbackState = .playing
        vm.setVisible(true, owner: host)
        await vm.load()
        vm.reconcileTracking()
        vm.setVisible(true, owner: portrait)
        vm.setScenePhase(.background)
        #expect(vm.trackingTask == nil && vm.isShown)
        vm.setVisible(true, owner: landscape)
        vm.setVisible(false, owner: portrait)
        vm.setScenePhase(.active)
        vm.playerState.position = 2.2
        try await Task.sleep(for: .milliseconds(180))
        #expect(vm.currentLineIndex == 2)
        vm.playerState.playbackState = .paused
        vm.reconcileTracking()
        #expect(vm.trackingTask == nil)
        vm.playerState.playbackState = .playing
        vm.reconcileTracking()
        #expect(vm.trackingTask != nil)
        vm.setVisible(false, owner: landscape)
        vm.setVisible(false, owner: host)
        #expect(vm.trackingTask == nil && !vm.isShown)
        vm.setVisible(true, owner: host)
        #expect(vm.isShown && vm.trackingTask != nil)
        vm.setVisible(false, owner: host)
    }
}

