// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import AudioStreaming
import SwiftSonic
import OSLog
import AVFoundation

import AVFAudio
import UIKit

/// State for an AudioStreaming entry that is already queued inside the engine.
/// Kept together so queue resets and engine handovers cannot leave a stale bridge flag.
nonisolated struct GaplessBridgeState: Sendable {
    var next: DisplayableSong?
    var source: MediaSource?
    var epoch: UInt64 = 0
    var wasSelected = false
    var recoveryWasRequested = false

    mutating func arm(next: DisplayableSong, source: MediaSource, epoch: UInt64) {
        self.next = next
        self.source = source
        self.epoch = epoch
        wasSelected = false
        recoveryWasRequested = false
    }

    mutating func reset() {
        next = nil
        source = nil
        epoch = 0
        wasSelected = false
        recoveryWasRequested = false
    }

    mutating func clearPreparedSource() {
        next = nil
        source = nil
    }
}

/// AVPlayer handover and stall-recovery state. The generation fences late engine
/// callbacks after a teardown; recovery and seek windows belong to that same engine.
nonisolated struct SystemPlaybackState: Sendable {
    var isActive = false
    var generation: UInt64 = 0
    var transitionRequestedAt: Date?
    var lastWaitingLogAt = Date.distantPast
    var recoveredCurrentStall = false
    var seekSettleDeadline = Date.distantPast
    var lastStallRecoveryAt = Date.distantPast

    mutating func invalidateCallbacks() { generation &+= 1 }
    mutating func resetTrackRecovery() { recoveredCurrentStall = false }
}

/// Main-actor state read once per progress tick, so the tick's helpers do not each hop to
/// the main actor. Valid only while `context` is still the current playback context; a
/// helper that finds it stale reads the main actor itself, exactly as before.
nonisolated struct ProgressTickSnapshot: Sendable {
    let context: PlaybackContext
    var trackID: String?
    var currentTrack: DisplayableSong?
    /// Position before this tick's commit.
    var position: TimeInterval
    var playbackState: PlaybackState
    var duration: TimeInterval
    var isLiveStream: Bool
    var currentIndex: Int
    var queueCount: Int
    var repeatMode: RepeatMode
    var activeServer: ServerSnapshot?
    var isLimitedNetwork: Bool
}

/// The automatic download for this playback attempt was scheduled or already exists, so
/// the 30 s progress check need not repeat the full lookup. A new epoch re-arms it.
nonisolated struct AutomaticDownloadMarker: Sendable, Equatable {
    let epoch: UInt64
    let songID: String
    /// The scheduled transfer; `nil` when the song was already downloaded.
    let workID: UUID?
}

actor PlayerService: PlayerServiceProtocol {
    nonisolated let state: PlayerState

    let mediaResolver: any MediaResolverProtocol
    let serverService: any ServerServiceProtocol
    /// Session checkpoints and the saved queue. Restoring into the player stays in this actor.
    let sessionStore: PlaybackSessionStore
    let artworkImageCache: ArtworkImageCache
    let lyricsService: LyricsService
    let libraryService: any LibraryServiceProtocol
    let cacheService: any CacheServiceProtocol
    let downloadService: any DownloadServiceProtocol
    let cacheSettings: CacheSettings
    let streamingSettings: StreamingSettings
    let replayGainSettings: ReplayGainSettings
    let crossfadeSettings: CrossfadeSettings
    var crossfadeConfig = CrossfadeConfig(duration: 0, disableForGapless: true, mode: .gapless)
    let gaplessSettings: GaplessSettings
    /// Snapshot of the gapless preference; refreshed by `gaplessSettingsDidChange()`.
    var gaplessEnabled = GaplessSettings.defaultEnabled
    var preparedCacheLease: URL?
    // AppContainer owns both services; the return link must not form a retain cycle.
    weak var nowPlayingService: (any NowPlayingServiceProtocol)?
    var widgetSyncService: WidgetSyncService?
    /// Durable play history (queue screen). Set once after construction.
    var playHistory: PlayHistoryStore?
    /// Listening session already written to `playHistory` (one row per occurrence).
    var historyLoggedSessionID: UUID?
    var replayGainService: ReplayGainService?
    var playbackGain = PlaybackGainState()
    var nativeGainMultiplier: Float = 1
    let toastService: ToastService
    let statsService: StatsService
    let listenBrainzService: ListenBrainzService
    let jellyfinService: JellyfinService?

    /// The audio engine, behind `PlaybackEngine` so queue/transition logic is testable with a fake
    /// and a future adaptive-buffer path can swap the engine. Single instance for the app lifetime.
    let engine: any PlaybackEngine
    /// The engine's AVFoundation graph (ReplayGain EQ node, beat tap). Nil for engines without one.
    let audioGraph: (any AudioGraphHosting)?
    private let audioDelegate: AudioStreamingDelegate
    var progressTask: Task<Void, Never>?
    var playbackRequestTask: Task<Void, Error>?
    /// Bounded recovery for a finite track whose engine never advances beyond initial loading.
    /// Cancelled whenever the user changes transport state or selects another track.
    var playbackAcquisitionTask: Task<Void, Never>?
    var qualityUpgradeTask: Task<Void, Never>?
    var stallCandidateTask: Task<Void, Never>?
    var stallAttemptID: UUID?
    var stallCheckpoint: TimeInterval?
    var recoveryFileURL: URL?
    var restoringFullTimeline = false
    var stallRetryAfter: TimeInterval = 0
    var qualityUpgradeRevision: UInt64 = 0
    var lastPlaybackNetworkPath: PlaybackNetworkPath?
    /// Uptime of the last path change, and of the last move to another usable link.
    var networkChangedAt: TimeInterval?
    var networkHandoverAt: TimeInterval?
    /// Only the first stall after a handover is retried early and at the same quality.
    var handoverStallPending = false
    var stallFollowsHandover = false
    /// The context whose song is waiting for the network, and the task that waits.
    var connectivityHold: PlaybackContext?
    var connectivityTask: Task<Void, Never>?
    /// What the native decoder reported for an item; the quality label waits for it.
    var inspectedNativeFormat: (item: ObjectIdentifier, codec: String)?
    var awaitingUnmeteredPlaybackPath = false
    var playbackRequestID: UInt64 = 0
    var gaplessPreparationTask: Task<Void, Never>?
    var gaplessPreparationGeneration: UInt64 = 0
    struct PendingStreamAutoMix {
        let outgoingURL: URL
        let incomingURL: URL
        let expectedDuration: Double
        let incomingDuration: Double
        let epoch: UInt64
        let accountRevision: UInt64
        var isAlbumPair = false
        var recipeSeed: UInt64?
    }
    var pendingStreamAutoMix: PendingStreamAutoMix?
    /// Last AutoMix decision, for Current Playback diagnostics.
    var lastAutoMixDecision: AutoMixDecision?
    var gaplessPreparationStability = PlaybackPreparationStability()
    var nextGaplessPreparationAttempt = Date.distantPast
    /// Pending seek + optional pause applied once the player first reaches `.playing`.
    var pendingRestoreInfo: (seekTime: Double, pause: Bool)?
    /// While a user seek is settling, hold the scrubber at the requested target until the
    /// engine reports that it actually landed. Remote streams can take longer than a fixed
    /// delay, especially when seeking backward outside the current buffer.
    var seekState: PlaybackSeekState = .idle
    /// Only the latest scrub may reopen a stream after an actor/MainActor hop.
    var seekRequestGeneration: UInt64 = 0
    var seekRecoveryRequest: UInt64?
    var seekRecoveryInFlight: UInt64?
    var seekDownloadTask: Task<Void, Never>?
    var seekBufferURL: URL?
    var seekQualityTask: Task<Bool, Never>?
    var seekQualityToken: UUID?
    var seekCommitTask: Task<Void, Never>?
    var seekCommitReopensSource = false
    var seekNeedsCommit = false
    var seekSettlementTask: Task<Void, Never>?
    /// Gapless bridge: when the AudioPlayer's internal queue already holds the next
    /// pre-buffered entry, a natural EOF transitions seamlessly. Luma must then advance app
    /// state to that already-playing track instead of re-calling `play()` (which would flush the
    /// engine and re-create the gap). Whether an entry may be armed at all is decided by
    /// `GaplessPolicy` (user setting, crossfade arbitration, metered network, device budget).
    var gaplessBridge = GaplessBridgeState()
    /// Source of the currently playing track; kept for repeat-one replay.
    var currentSource: MediaSource?
    /// Serializes cache-lease handoff when play/stop commands interleave at an await.
    var cacheLeaseGeneration: UInt64 = 0
    /// Invalidates a suspended resume when a newer transport command arrives.
    nonisolated let authority = PlaybackAuthority()
    var transport = PlaybackTransportModel()
    var stopBarrierCount = 0
    var playAdmissionID: UInt64 = 0
    var pendingSelectionCommand: UInt64?
    var hasPendingSelection: Bool { pendingSelectionCommand == transportCommandID }

    var transportCommandID: UInt64 {
        get { authority.snapshot.command }
        set { authority.setCommand(newValue) }
    }
    /// A server-offset response starts its engine clock at zero. App/UI clocks remain song-relative.
    var streamTimeOffset: TimeInterval = 0
    /// The URL of a stand-in installed by `positionable(_:at:)`. A later seek must
    /// not "correct" it back to the route that cannot start at a position.
    var positionableSourceURL: URL?
    var engineFailureTask: Task<Void, Never>?
    var liveStreamStallTask: Task<Void, Never>?
    /// Fixed-name traces owned by this actor. No audio render callback touches it.
    var telemetry = PlaybackTelemetry()

    /// AVPlayer path for Dolby Atmos / E-AC-3 / multichannel so Spatial Audio can engage.
    nonisolated let systemEngine = AVPlayerPlaybackEngine()
    var systemPlayback = SystemPlaybackState()
    /// True when `stopEngine` parked a healthy native player instead of releasing it, so the
    /// next track can adopt the same external playback session (AirPlay) in place.
    var retainedNativePlayerForReuse = false

    var audioObjectsResetTask: Task<Void, Never>?
    /// The shared audio session's configuration, its observers and the interruption state.
    let audioRoute = AudioRouteCoordinator()
    /// True when we left the foreground while AudioStreaming was supposed to be playing.
    /// Used for a cheap progress health-check on return (not an automatic rebuild).
    var mayNeedPlaybackHealthCheck = false
    /// Scrubber position snapshot taken on background — engine progress can reset to ~0 after suspend.
    var lastForegroundProgress: TimeInterval = 0
    /// Song id for `lastForegroundProgress` — must not span auto-skip to the next track in background.
    var lastForegroundProgressSongId: String?
    /// When the listener or the system paused. A stream left paused longer than
    /// `pausedStreamLifetime` is reopened at the saved position on resume.
    var pausedAt: Date?
    nonisolated static let pausedStreamLifetime: TimeInterval = 45
    /// Prevents stacked rebuilds (rapid app switching) from freezing the player actor.
    var isRebuildingEngine = false
    var lastEngineRebuildAt: Date = .distantPast

    var isHandlingEndOfTrack = false
    /// Debounces an engine EOF and the progress watchdog observing the same transition.
    /// Without this, a late duplicate callback can be interpreted as the next track ending.
    var lastEndOfTrackTransitionAt: Date = .distantPast
    /// Detects AudioStreaming's progress wrapping to zero when its pre-queued item starts.
    var lastObservedEngineProgress: TimeInterval = 0
    /// Progress near end of track — used when AudioStreaming EOF never fires (common on AirPlay).
    var endOfTrackStallStartedAt: Date?
    var endOfTrackStallProgress: Double = -1
    /// True when playback stopped cleanly at the END of the queue (repeat off).
    var stoppedAtEndOfQueue = false
    /// True during the URL-resolution phase of session restore.
    var isRestoringSession = false
    /// Stored handle for the 150 ms deferred-pause task during session restore.
    var restorePauseTask: Task<Void, Never>?
    /// True while the player is muted for the restore seek window (150 ms).
    var isMutedForRestore = false
    /// Last saved volume from UserDefaults, defaulting to 0.7.
    nonisolated var restoredVolume: Float {
        // iOS exposes device/route volume through MPVolumeView. Keep the software player at
        // unity gain or every route is capped a second time (the UI slider appeared unable to
        // reach full volume, and AudioStreaming/AVPlayer did not have matching loudness).
        return 1.0
    }
    /// Task reserved for the playing-now notification. Cancelled on track change.
    var playingNowTask: Task<Void, Never>?
    /// One cache transfer after the current media clock has stayed stable.
    var cacheDownloadRetry = AutomaticMediaRetryPolicy()
    var cacheDownloadID: UUID?
    var cacheDownloadTask: Task<Void, Never>?
    /// Ordered history writes survive track changes; audio never waits for their persistence.
    var historyWriteTask: Task<Void, Never>?
    var periodicPlaybackReportTask: Task<Void, Never>?
    var trackMetadataTask: Task<Void, Never>?
    let cacheSession: URLSession
    let transferCoordinator: MediaTransferCoordinator
    /// Owns the background copy of the next queued track ahead of the crossfade window.
    let crossfadePrefetcher = CrossfadePrefetcher(
        session: PlayerService.makeTransferSession(bypassingLocalCache: false)
    )
    /// Bounded re-evaluation of the native item's forward-buffer target from access-log evidence.
    var forwardBufferReview = PlaybackBufferPolicy.ForwardBufferReview()
    /// Last time the access log was sampled. The review only acts every five
    /// seconds, so sampling it on every 0.5 s progress tick was wasted main-thread work.
    var lastBufferReviewUptime: TimeInterval = 0
    // Saved before a shuffle activation; nil when shuffle is off.
    var originalQueueOrder: [DisplayableSong]?
    /// Single-slot guard preventing concurrent auto-extend fetches.
    var autoExtendFetchTask: Task<Void, Never>?
    var autoExtendFetchGeneration: UInt64 = 0
    nonisolated static let autoExtendUserDefaultsKey = "luma.player.autoExtendEnabled"
    nonisolated static let automaticDownloadUserDefaultsKey = "luma.download.automaticAfterStreaming"
    nonisolated static let automaticDownloadOverCellularUserDefaultsKey = "luma.download.automaticOverCellular"
    /// Automatic streaming cache follows the Automatic Downloads preference. Turning
    /// automatic downloads off leaves already-cached or downloaded files playable,
    /// but stops new background file transfers.
    nonisolated static var isAutomaticCacheEnabled: Bool {
        UserDefaults.standard.object(forKey: automaticDownloadUserDefaultsKey) as? Bool ?? false
    }
    /// Temporary device audit tracing; normal launches never set this variable.
    nonisolated static var playbackTraceEnabled: Bool {
        ProcessInfo.processInfo.environment["LUMA_PLAYBACK_TRACE"] == "1"
    }
    private nonisolated static let listeningHistoryUserDefaultsKey = "luma.history.enabled"
    nonisolated static var isListeningHistoryEnabled: Bool {
        UserDefaults.standard.object(forKey: listeningHistoryUserDefaultsKey) as? Bool ?? true
    }
    var automaticDownloadCheckDate = Date.distantPast
    /// Set once this attempt's automatic download is scheduled or found downloaded; the
    /// periodic check skips while it matches. Direct callers of `scheduleAutomaticDownload`
    /// (track start, gapless hand-over) do not consult it.
    var automaticDownloadMarker: AutomaticDownloadMarker?
    var automaticDownloadTasks: Set<String> = []
    var automaticDownloadWork: [String: (id: UUID, task: Task<Void, Never>)] = [:]
    var automaticDownloadRetry = AutomaticMediaRetryPolicy()

    var listeningSession = PlaybackListeningSession()
    /// Request-level timing for the 8s/lossless audit; not used by transport decisions.
    var playbackRequestStartedAt: Date?
    var engineInstalledAt: Date?
    /// Set to true by handleEndOfTrack before a natural completion transition.
    var wasTrackCompletedNaturally: Bool = false
    /// Push validity, the resolved ISRC and its follow-up tasks. Invalidated on pause, stop,
    /// seek and track change, so an in-flight push cannot restore rate 1.
    let nowPlaying = NowPlayingPusher()
    var presentationSequence: UInt64 = 0
    /// Bumped on every `play()` / `startPlayback` — stale resolves and EOF handlers bail out.
    var playbackEpoch: UInt64 {
        get { authority.snapshot.epoch }
        set { authority.setEpoch(newValue) }
    }
    var progressStallMonitor = PlaybackStallMonitor()
    /// The track the next `startPlayback` replaces. The visible track flips as soon as a tap is
    /// accepted (so the UI never waits on a network resolve), which means listening history has to
    /// read the outgoing track from here instead of `state.currentTrack`.
    var outgoingTrackForHistory: DisplayableSong?
    var outgoingPositionForHistory: TimeInterval = 0
    var outgoingSourceForHistory: MediaSource?
    /// Set from the moment a new track is accepted (and its title has flipped) until `startPlayback`
    /// takes over the engine. The progress timer must not attribute the *outgoing* engine's
    /// position, EOF or scrobble threshold to the *incoming* track during that window.
    var isTrackTransitionPending = false
    /// When the last skip/tap was accepted, so `[TRANSITION-TIMING]` can report how long the
    /// hand-over actually took (resolve vs. engine start) on a real device.
    var transitionStartedAt: Date?
    /// Buffer underruns seen for the current track, and whether the Automatic ceiling was already
    /// lowered because of them. Two underruns in one track mean the chosen rate is too high for
    /// this link; one is a hiccup.
    var underrunCountForCurrentTrack = 0
    var didAdaptQualityForCurrentTrack = false
    var lastPlaybackReportAt: Date = .distantPast
    var playbackReportSupported: Bool?

    init(
        state: PlayerState,
        mediaResolver: any MediaResolverProtocol,
        serverService: any ServerServiceProtocol,
        sessionService: PlaybackSessionService,
        artworkImageCache: ArtworkImageCache,
        lyricsService: LyricsService,
        libraryService: any LibraryServiceProtocol,
        cacheService: any CacheServiceProtocol,
        downloadService: any DownloadServiceProtocol,
        cacheSettings: CacheSettings,
        streamingSettings: StreamingSettings,
        replayGainSettings: ReplayGainSettings,
        crossfadeSettings: CrossfadeSettings,
        gaplessSettings: GaplessSettings,
        toastService: ToastService,
        statsService: StatsService,
        listenBrainzService: ListenBrainzService,
        jellyfinService: JellyfinService? = nil,
        engine: (any PlaybackEngine)? = nil,
        transferCoordinator: MediaTransferCoordinator = MediaTransferCoordinator()
    ) {
        self.transferCoordinator = transferCoordinator
        self.state = state
        self.mediaResolver = mediaResolver
        self.serverService = serverService
        self.sessionStore = PlaybackSessionStore(service: sessionService)
        self.artworkImageCache = artworkImageCache
        self.lyricsService = lyricsService
        self.libraryService = libraryService
        self.cacheService = cacheService
        self.downloadService = downloadService
        self.cacheSettings = cacheSettings
        self.streamingSettings = streamingSettings
        self.replayGainSettings = replayGainSettings
        self.crossfadeSettings = crossfadeSettings
        self.gaplessSettings = gaplessSettings
        self.toastService = toastService
        self.statsService = statsService
        self.listenBrainzService = listenBrainzService
        self.jellyfinService = jellyfinService

        self.cacheSession = PlayerService.makeTransferSession(bypassingLocalCache: true)

        let playbackEngine = engine ?? AudioStreamingPlayerEngine()
        let streamingDelegate = AudioStreamingDelegate()
        self.engine = playbackEngine
        self.audioGraph = playbackEngine as? any AudioGraphHosting
        self.audioDelegate = streamingDelegate

        streamingDelegate.service = self
        (playbackEngine as? any AudioStreamingPlaybackEngine)?.delegate = streamingDelegate
        if let streaming = playbackEngine as? AudioStreamingPlayerEngine {
            Task { @MainActor [weak streaming] in
                let meter = PlaybackBeatMeter.shared
                meter.analysisActivityChanged = { [weak streaming] active in
                    streaming?.setBeatMeterTapEnabled(active)
                }
                streaming?.setBeatMeterTapEnabled(meter.isAnalysisActive)
            }
        }
        systemEngine.eventHandler = { [weak self] event in
            guard let self else { return }
            // Fence the event to the transport context that was current when it fired.
            let firedContext = self.authority.snapshot
            Task { [weak self] in await self?.handleSystemEngineEvent(event, expectedContext: firedContext) }
        }
    }

    /// Session for the optional background copies (ephemeral cache and crossfade prefetch).
    /// Playback owns the foreground connection, so both yield bandwidth to the stream instead
    /// of competing with it mid-track. The cache copy also skips the shared URL cache.
    private nonisolated static func makeTransferSession(bypassingLocalCache: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        if bypassingLocalCache {
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        }
        configuration.networkServiceType = .background
        return URLSession(configuration: configuration)
    }

    /// Call from AppContainer after both PlayerService and NowPlayingService are created.
    func setNowPlayingService(_ nowPlaying: any NowPlayingServiceProtocol) {
        nowPlayingService = nowPlaying
    }

    func setWidgetSyncService(_ widgetSync: WidgetSyncService) {
        widgetSyncService = widgetSync
    }

    func setPlayHistory(_ historyStore: PlayHistoryStore) {
        playHistory = historyStore
    }

    func setReplayGainService(_ replayGain: ReplayGainService) async {
        replayGainService = replayGain
        // The streaming engine wires its own EQ node; only graph-hosting engines attach here.
        guard !(engine is AudioStreamingPlayerEngine) else { return }
        await replayGain.attach(to: audioGraph)
    }

    deinit {
        progressTask?.cancel()
        playbackRequestTask?.cancel()
        let recoveryWork: [Task<Void, Never>?] = [playbackAcquisitionTask, qualityUpgradeTask, stallCandidateTask]
        recoveryWork.forEach { $0?.cancel() }
        if let file = recoveryFileURL { try? FileManager.default.removeItem(at: file) }
        let transportWork: [Task<Void, Never>?] = [
            engineFailureTask, liveStreamStallTask, seekCommitTask, seekSettlementTask,
            seekDownloadTask, restorePauseTask, cacheDownloadTask
        ]
        transportWork.forEach { $0?.cancel() }
        for work in automaticDownloadWork.values { work.task.cancel() }
        let backgroundWork: [Task<Void, Never>?] = [
            autoExtendFetchTask, gaplessPreparationTask, trackMetadataTask,
            playingNowTask, periodicPlaybackReportTask
        ]
        backgroundWork.forEach { $0?.cancel() }
        sessionStore.stopCheckpoints()
        cacheSession.invalidateAndCancel()
    }
}
