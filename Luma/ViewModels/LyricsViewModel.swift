// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import Combine
import OSLog
import QuartzCore

@Observable
@MainActor
final class LyricsViewModel {

    var pronunciationRows: [[LyricDisplayWord]] = [] {
        didSet { updatePronunciationAvailability() }
    }
    @ObservationIgnored var documentBuildGeneration = 0
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored var languageGeneration = 0
    @ObservationIgnored var translationSettingsIdentity = LyricsTranslationSettings.shared.translationIdentity

    let lyricsService: LyricsService
    let playerService: any PlayerServiceProtocol
    let playerState: PlayerState
    let songId: String
    let serverId: UUID
    let match: LyricsMatchInfo?

    var state: State = .loading {
        didSet {
            // Document properties do not change with playback time. Never rescan
            // every timestamp from the 30/60 Hz tracking loop.
            if case .loaded(let structured) = state {
                hasTimedPlayback = Self.hasUsableTiming(structured)
                hasKaraokePlayback = structured.hasKaraokeCues
            } else {
                hasTimedPlayback = false
                hasKaraokePlayback = false
            }
        }
    }
    var hasTimedPlayback = false
    var hasKaraokePlayback = false
    /// Primary lyric row for auto-scroll (first line in a simultaneous cluster).
    var currentLineIndex: Int?
    /// Scroll target. Line-synced lyrics can move toward a row before its highlight starts.
    var scrollLineIndex: Int?
    /// All lyric rows with an active vocal stream at the current timestamp
    /// (lead + choir + ad-lib may be concurrent — Apple Music multi-track karaoke).
    var activeLineIndices: Set<Int> = []
    /// TTML rows whose authored vocal interval is still running, including overlapping tails.
    var soundingWordRows: Set<Int> = []
    /// Visual lead emphasis survives short vocal gaps until the next phrase starts.
    var emphasizedLineIndices: Set<Int> = []
    /// Per-line inclusive UTF-8 karaoke byte ends for rows in `activeLineIndices`.
    var karaokeByteEnds: [Int: Int] = [:]
    /// Clock used for word-level karaoke progress (ms, lyrics-offset adjusted).
    /// Views must not read this in `body`: it changes on every tracking tick (10-30 Hz).
    var karaokePlaybackMs: Int = 0 {
        didSet {
            if oldValue != karaokePlaybackMs { refreshVisibleChorusRows() }
        }
    }
    /// Rows whose embedded backing vocal is sounding now. Changes only at chorus boundaries,
    /// so a backing-vocal block re-renders twice per chorus instead of on every tick.
    var visibleChorusRows: Set<Int> = []
    /// Chorus window per row with backing-vocal words; rebuilt when rows or translations change.
    @ObservationIgnored var chorusWindows: [Int: Range<Int>] = [:]
    @ObservationIgnored var karaokeFrameTimeMs: Int = 0
    @ObservationIgnored var positionSyncTask: Task<Void, Never>?
    /// After a lock-screen return the published UI clock can lag the engine for one
    /// progress interval. Keep advancing from the authoritative rebase until it catches up.
    @ObservationIgnored var ignoreStalePositionUntil: CFTimeInterval = 0
    @ObservationIgnored var lastPresentedLyricFrameMs: Int?
    @ObservationIgnored var karaokeSampleHostTime: CFTimeInterval = CACurrentMediaTime()
    /// 0...1 while waiting through a long instrumental / inter-line gap; `nil` when a lyric line is active.
    var instrumentalGapProgress: Double? {
        didSet {
            let visible = instrumentalGapProgress != nil
            if hasInstrumentalGap != visible { hasInstrumentalGap = visible }
        }
    }
    private(set) var hasInstrumentalGap = false
    /// Insert the gap indicator after this lyric index (`nil` = before the first timed line).
    var instrumentalGapAfterIndex: Int?
    var instrumentalGapStartMs = 0
    var instrumentalGapEndMs = 0
    var availableLanguages: [String] = []
    /// Server-provided translation tracks (`kind=translation`) keyed by language code.
    var availableServerTranslations: [(lang: String, title: String)] = []
    /// Reading languages the server supplied for this song.
    var availablePronunciations: [(lang: String, title: String)] = []
    /// The listener's chosen reading language; `nil` picks automatically.
    var selectedPronunciationLang: String? = UserDefaults.standard.string(forKey: LyricsViewModel.pronunciationLanguageKey)
    nonisolated static let pronunciationLanguageKey = "luma.lyrics.pronunciationLanguage"
    /// Selected server translation language (`nil` = use client Apple/OpenAI translation).
    var selectedServerTranslationLang: String?
    @ObservationIgnored var hasExplicitServerTranslationSelection = false
    var selectedLanguage: String?
    var autoScrollEnabled = true
    @ObservationIgnored var unsyncedScrollIndex: Int?
    var followState: LyricsFollowState = .followingPlayback
    @ObservationIgnored var wasBrowsingBeforeHiding = false
    var isUserScrolling: Bool {
        get { followState.isBrowsing }
        set { followState = newValue ? .userDragging : .followingPlayback }
    }
    /// The last line index tapped by the user for seek; reset after scroll restore.
    var pendingSeekScrollIndex: Int?
    /// When true, full-player transport / toolbar collapse so lyrics can fill the screen.
    /// FullPlayerView owns the inactivity/line-transition policy; this value remains
    /// here because the layout observes it.
    var prefersHiddenChrome = false
    /// Absolute floor — never treat a long sung phrase or ordinary verse spacing as
    /// an instrumental break. LRC has starts but no trustworthy phrase ends, so a
    /// conservative floor avoids replacing a still-sung line with dots.
    nonisolated static let instrumentalGapAbsoluteFloorMs = 8_000
    /// A gap must also be clearly longer than this song’s typical line spacing.
    nonisolated static let instrumentalGapMedianMultiplier = 3.5
    /// LRC fallback bounds for estimating when a phrase has actually finished.
    nonisolated static let instrumentalGapMinimumHoldMs = 4_000
    nonisolated static let instrumentalGapMaximumHoldMs = 9_000
    nonisolated static let instrumentalGapMinimumVisibleMs = 2_000
    /// Lines whose timestamps fall within this window are treated as a simultaneous duet
    /// when building display rows; active-track exclusivity is not used (multi-track concurrent).
    nonisolated static let simultaneousLineThresholdMs = 500
    var hasEnglishOnlyLyrics = false
    /// Expanded lead + chorus agent rows for the loaded structured lyrics.
    var displayRows: [LyricDisplayRow] = [] {
        didSet {
            playbackTimeline = LyricPlaybackTimeline(rows: displayRows)
            rebuildLineTimeline()
            rebuildChorusWindows()
            guard let first = displayRows.first else {
                usesSpeakerLayout = false
                return
            }
            usesSpeakerLayout = displayRows.contains { $0.speakerSide != first.speakerSide }
        }
    }
    var playbackTimeline = LyricPlaybackTimeline(rows: [])
    @ObservationIgnored var emphasisTimeline = LyricLineTimeline(spans: [])
    @ObservationIgnored var emphasisDisplayIndices: [Int] = []
    @ObservationIgnored var lineTimeline = LyricLineTimeline(spans: [])
    @ObservationIgnored var lineTimelineDisplayIndices: [Int] = []
    @ObservationIgnored var jumpDetector = PlaybackJumpDetector()
    @ObservationIgnored var forceTimelineJump = true
    /// Set only on a discontinuity, so row animations do not observe the media clock.
    var timelineJumpRevision = 0
    var timelineTransitionIsJump = false
    /// Canonical Apple Music–style lyric document (TTML / karaoke / LRC / plain).
    var lyricDocument: LyricDocument?
    /// Lead timed rows `(displayIndex, startMs)` for instrumental-gap detection — built once per load.
    var instrumentalTimedLeads: [(index: Int, startMs: Int)] = []
    /// Median positive gap between consecutive lead starts — built once per load.
    var instrumentalTypicalGapMs: Int = 15_000

    /// TTML songwriter credits (e.g. "작사: Michael Jackson")
    var songwritersText: String? {
        guard let doc = lyricDocument, !doc.songwriters.isEmpty else { return nil }
        return doc.songwriters.joined(separator: ", ")
    }

    /// True when translated rows are actually on screen. A restored "show
    /// translation" preference for a track with no translated text must not make
    /// the player claim translation is visible.
    var isShowingTranslation: Bool {
        guard case .loaded = state else { return false }
        return areTranslationsVisible && hasStoredTranslation
    }

    var isShowingPronunciation: Bool {
        guard case .loaded = state else { return false }
        return arePronunciationsVisible && hasPronunciation
    }

    /// Attribution shown below translated lyrics, matching the system lyrics presentation.
    var showsAutomaticallyGeneratedTranslationAttribution: Bool {
        guard isShowingTranslation else { return false }
        if lyricDocument?.translations.values.contains(where: \.automaticallyCreated) == true {
            return true
        }
        return translatedLyrics.contains {
            $0.hasTranslation
                && ($0.translationSource == .appleAPI || $0.translationSource == .openAI)
        }
    }

    /// True when lyrics include multiple vocal agents that should use L/R layout.
    private(set) var usesSpeakerLayout = false

    /// How long after the user stops dragging before chrome / auto-scroll return.
    nonisolated static let scrollIdleSeconds: Double = 2.5

    // MARK: Translation

    var translatedLyrics: [TranslatedLyric] = [] {
        didSet {
            let hasTranslation = translatedLyrics.contains(where: \.hasTranslation)
            if hasStoredTranslation != hasTranslation { hasStoredTranslation = hasTranslation }
            updatePronunciationAvailability()
            rebuildChorusWindows()
        }
    }
    private(set) var hasStoredTranslation = false
    private(set) var hasPronunciation = false

    private func updatePronunciationAvailability() {
        let hasReading = translatedLyrics.contains {
            let reading = $0.pronunciationText.trimmingCharacters(in: .whitespacesAndNewlines)
            return !reading.isEmpty && reading != $0.originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        } || pronunciationRows.enumerated().contains { index, words in
            guard displayRows.indices.contains(index), !displayRows[index].isSecondaryAgent else { return false }
            let original = LyricKaraokeText.chorusText(from: displayRows[index].backgroundWords)
            let reading = LyricKaraokeText.chorusText(from: words.filter(\.isBackground))
            return !original.isEmpty && !reading.isEmpty && original != reading
        }
        if hasPronunciation != hasReading { hasPronunciation = hasReading }
    }

    var canGenerateTranslation = false
    @ObservationIgnored var translationVisibilityPreference: Bool?
    @ObservationIgnored var pronunciationVisibilityPreference: Bool?
    /// When false, translated lines stay in memory for instant re-show.
    var areTranslationsVisible = false
    /// Pronunciation / romanization is controlled independently from translations.
    var arePronunciationsVisible = false
    /// English lyrics get a Korean phonetic reading by default. Hiding it persists
    /// across songs; server-provided pronunciation layers keep their own behavior.
    nonisolated static let englishPronunciationPreferenceKey = "luma.lyrics.englishPronunciationVisible"
    var pronunciationPairs: [[LyricPronunciationPair]] = []
    var generatedPronunciationIndices: Set<Int> = []
    var isTranslating = false
    var translationErrorMessage: String?
    var translationErrorCanRetry = true
    var translationErrorOffersStandard = false
    var usesStandardTranslationForCurrentTrack = false

    var effectiveAppleIntelligencePrompt: String {
        usesStandardTranslationForCurrentTrack ? "" : LyricsTranslationSettings.shared.appleIntelligencePrompt
    }
    /// SwiftUI `.translationTask` 트리거용 — Apple 번역이 필요할 때 증가합니다.
    var appleTranslationRequestID = 0
    /// Bumped after translation content changes so LyricsView can re-center on the playing line.
    var scrollRestoreToken = 0
    /// AirPlay sheet opened while translating — finish after dismiss so Translation ↔ route picker don’t fight.
    var resumeTranslationAfterRoutePicker = false

    var translationTask: Task<Void, Error>?
    var appleTranslationTimeoutTask: Task<Void, Never>?
    var resumeTranslationTask: Task<Void, Never>?

    /// Raw TTML response body for parsing embedded Apple Music translations.
    var rawTTMLData: Data?

    var lyricsList: LyricsList?
    var trackingTask: Task<Void, Never>?
    var resumeTask: Task<Void, Never>?
    var isShown = false
    /// Rotation can overlap outgoing/incoming lyric views. Each presentation
    /// releases only its own visibility, never the new view's tracking session.
    @ObservationIgnored var visibilityOwners: Set<UUID> = []
    @ObservationIgnored var legacyVisibility = false
    /// App is foreground & active. Backgrounding must stop the 30/60Hz tracking loop —
    /// the screen is off, so advancing lyrics/karaoke is pure wasted CPU.
    var isActive = true
    @ObservationIgnored var isAwaitingFreshPosition = false
    /// Last discrete transport sample from the player state.
    var lastPositionSampleMs: Int = 0
    /// Wall-clock moment when `lastPositionSampleMs` was seen.
    var lastPositionSampleAt: CFTimeInterval = CACurrentMediaTime()
    /// Last transport value actually fed into lyric timing; keep monotonic except on real seeks.
    var lastDisplayedPositionMs: Int = 0
    @ObservationIgnored var observedTrackRestartRevision: UInt64 = 0
    @ObservationIgnored var wasPositionPinnedForSeek = false
    @ObservationIgnored var lastReconciledPlaybackState: PlaybackState?
    /// True after `userTapped` pins the display position — supress `startTimer` overwrite.
    var justSeeked = false
    @ObservationIgnored var lyricSeekTask: Task<Void, Never>?
    @ObservationIgnored var lyricSeekGeneration: UInt64 = 0
    @ObservationIgnored var lyricSeekTargetMs: Int?


    nonisolated enum State: Equatable {
        case loading
        case loaded(StructuredLyrics)
        case empty
        case unsupported
        case error(String)
    }

    /// True when lyrics finished loading and have at least one non-blank line.
    var hasUsableLyrics: Bool {
        guard case .loaded(let structured) = state else { return false }
        return structured.line.contains {
            !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Lyrics toolbar: enabled while loading (user can open) or when usable lyrics exist.
    var isLyricsButtonEnabled: Bool {
        switch state {
        case .loading: return true
        case .loaded: return hasUsableLyrics
        case .empty, .unsupported, .error: return false
        }
    }

    /// True once load finished with nothing useful — lyrics surface should dismiss.
    var shouldAutoDismissLyrics: Bool {
        switch state {
        case .empty, .unsupported, .error: return true
        case .loaded: return !hasUsableLyrics
        case .loading: return false
        }
    }


    init(
        songId: String,
        serverId: UUID,
        lyricsService: LyricsService,
        playerService: any PlayerServiceProtocol,
        playerState: PlayerState,
        match: LyricsMatchInfo? = nil
    ) {
        self.songId = songId
        self.serverId = serverId
        self.lyricsService = lyricsService
        self.playerService = playerService
        self.playerState = playerState
        self.match = match
    }


    // MARK: Load

    func load() async {
        usesStandardTranslationForCurrentTrack = false
        loadGeneration &+= 1
        let generation = loadGeneration
        guard !Task.isCancelled else { return }
        invalidateTranslationWork()
        state = .loading
        let loadTrace = DiagnosticsCenter.shared.begin(.lyricsLoad)
        var loadResult = DiagnosticsResult.cancelled
        defer { loadTrace.finish(Task.isCancelled ? .cancelled : loadResult) }
        do {
            let list = try await lyricsService.fetchLyrics(
                forSongId: songId, serverId: serverId, match: match
            )
            guard generation == loadGeneration, !Task.isCancelled else { return }
            let ttml = if let rawTTMLData { rawTTMLData } else {
                await lyricsService.fetchRawTTML(songId: songId, serverId: serverId)
            }
            guard generation == loadGeneration, !Task.isCancelled else { return }
            lyricsList = list
            rawTTMLData = ttml
            await applyCurrentLanguage()
            loadResult = .success
        } catch {
            loadResult = DiagnosticsResult.classify(error)
            guard generation == loadGeneration, !Task.isCancelled,
                  !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            switch error {
            case LyricsError.notSupportedByServer: state = .unsupported
            case LyricsError.notFound: state = .empty
            case let lyricsError as LyricsError: state = .error(networkErrorMessage(from: lyricsError))
            default:
                DiagnosticsCenter.shared.report(.lyricsParse)
                state = .error(error.localizedDescription)
            }
        }
    }
}
