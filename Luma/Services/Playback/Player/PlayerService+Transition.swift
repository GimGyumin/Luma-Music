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

// Actor-isolated implementation; PlayerService remains the single playback owner.
extension PlayerService {
    // MARK: - Play

    func play(tracks: [DisplayableSong], startIndex: Int) async throws {
        try await play(tracks: tracks, startIndex: startIndex, preservePlayingState: false, explicitRequest: true)
    }

    /// Starts queue playback at `startIndex`. Track-to-track transitions reuse preparation
    /// when possible. Transport state stays loading until the engine confirms playback.
    func play(
        tracks: [DisplayableSong],
        startIndex: Int,
        preservePlayingState: Bool,
        explicitRequest: Bool = false,
        startsAutoplay: Bool = false
    ) async throws {
        let entryContext = playbackContext
        playAdmissionID &+= 1
        let admissionID = playAdmissionID
        guard await permitsNewTransportCommand(), admissionID == playAdmissionID,
              (explicitRequest || contextIsCurrent(entryContext)),
              stopBarrierCount == 0, tracks.indices.contains(startIndex) else { return }
        if explicitRequest { clearInterruptionForExplicitPlayback() }
        guard !transport.interrupted else { return }
        playbackRequestStartedAt = Date()
        recordPlaybackDiagnostic(event: "play_request", source: explicitRequest ? "explicit_selection" : "queue_advance", target: 0)
        transportCommandID &+= 1
        let selectionCommand = transportCommandID
        pendingSelectionCommand = selectionCommand
        defer {
            if pendingSelectionCommand == selectionCommand { pendingSelectionCommand = nil }
        }
        cancelQualityUpgrade()
        transport.intent = .play
        transport.terminalContext = nil
        let resetContext = playbackContext
        await audioObjectsResetTask?.value
        guard contextIsCurrent(resetContext) else { return }
        isRestoringSession = false
        pendingRestoreInfo = nil
        playbackRequestTask?.cancel()
        cancelAutoExtendFetch()
        playbackRequestID &+= 1
        let requestID = playbackRequestID
        let task = Task {
            try await self.performPlay(
                tracks: tracks, startIndex: startIndex, preservePlayingState: preservePlayingState,
                startsAutoplay: startsAutoplay
            )
        }
        playbackRequestTask = task
        defer {
            if requestID == playbackRequestID { playbackRequestTask = nil }
        }
        var wasCancelled = false
        do {
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch is CancellationError {
            // Superseded selection or pause/stop is not a playback failure.
            wasCancelled = true
        }
        // A cancellation-insensitive resolver may return normally after cancellation.
        // Settle that selection too, rather than leave the visible track loading forever.
        if (wasCancelled || task.isCancelled), requestID == playbackRequestID,
           transport.intent == .play, !transport.interrupted,
           transport.terminalContext == nil, isTrackTransitionPending {
            await pause()
        }
    }

    private func performPlay(
        tracks: [DisplayableSong], startIndex: Int, preservePlayingState: Bool, startsAutoplay: Bool
    ) async throws {
        try Task.checkCancellation()
        // One main-actor read for the whole request. Right after a tap the main actor is busy
        // with the list/mini-player update, so each separate hop queued behind that frame;
        // five consecutive hops were measurable on the path before the engine starts.
        let entryEpoch = playbackEpoch
        let entry = await MainActor.run { () -> PlayEntrySnapshot in
            PlayEntrySnapshot(
                queueIds: state.queue.map(\.id),
                playingTrack: state.currentTrack,
                playingIndex: state.currentIndex,
                position: state.position,
                playbackState: state.playbackState,
                activeServerId: serverService.state.activeServer?.id
            )
        }
        let previousQueueCount = entry.queueIds.count
        try Task.checkCancellation()
        guard tracks.indices.contains(startIndex) else {
            Logger.player.error(
                "[PLAY] out-of-range startIndex — tracks=\(tracks.count, privacy: .public) startIndex=\(startIndex, privacy: .public) previousQueueCount=\(previousQueueCount, privacy: .public) — aborting play()"
            )
            return
        }
        Logger.player.info(
            "[PLAY] tracks=\(tracks.count, privacy: .public) startIndex=\(startIndex, privacy: .public) previousQueueCount=\(previousQueueCount, privacy: .public) preservePlayingState=\(preservePlayingState, privacy: .public)"
        )
        // A new play()/tap supersedes any in-flight background transfer for the previous track.
        // Cancelling here — not in `startPlayback`, which runs *after* the resolve below — keeps
        // the previous track's cache download from competing with this resolve on a slow link,
        // which is what made a freshly tapped track appear "stuck" behind the previous one.
        cancelPendingCacheDownload()

        let currentQueueIds = entry.queueIds
        let requestedQueueIds = tracks.map(\.id)
        // A play request for the track that is *already* playing must not tear the engine down and
        // restart it at 0:00. A re-mounted list view, a re-sent tap, a queue re-sync or an App Intent
        // can all re-issue the same request mid-track — that is what made a song jump back to the
        // beginning part-way through. A genuine restart still works: it either targets a different
        // queue or the scrubber is still at the start.
        if !isTrackTransitionPending, progressTask != nil,
           entry.playingTrack?.id == tracks[startIndex].id,
           entry.playingIndex == startIndex,
           requestedQueueIds == currentQueueIds,
           entry.position > 2,
           entry.playbackState.hasPlaybackIntent {
            let caller = Thread.callStackSymbols.dropFirst().prefix(6).joined(separator: " ← ")
            Logger.player.warning(
                "[PLAY] '\(tracks[startIndex].title, privacy: .private)' is already playing at \(entry.position, format: .fixed(precision: 1))s — ignoring the duplicate start request. Caller: \(caller, privacy: .public)"
            )
            return
        }
        try Task.checkCancellation()
        telemetry.beginRequest()
        playbackAcquisitionTask?.cancel()
        playbackAcquisitionTask = nil
        if await advancePreparedSystemTrack(tracks: tracks, startIndex: startIndex) { return }
        try Task.checkCancellation()
        // The AudioStreaming fallback still needs an engine start for an explicit selection,
        // but it can reuse the resolved URL/headers instead of negotiating the source again.
        let preparedSource = gaplessBridge.epoch == playbackEpoch
            && gaplessBridge.next?.id == tracks[startIndex].id
            && requestedQueueIds == currentQueueIds ? gaplessBridge.source : nil
        // A gapless hand-over bumps the epoch; only then can the snapshot's track be stale.
        let outgoingSnapshotIsCurrent = playbackEpoch == entryEpoch
        stoppedAtEndOfQueue = false
        playbackEpoch &+= 1
        let epoch = playbackEpoch
        let context = playbackContext
        cancelGaplessBridge()
        let replacesQueue = requestedQueueIds != currentQueueIds

        guard let serverId = entry.activeServerId else {
            if replacesQueue { await resetShuffleForNewQueue() }
            await finishPlaybackFailure(.serverNotConfigured, context: context)
            throw LumaError.serverNotConfigured
        }

        try Task.checkCancellation()
        let song = tracks[startIndex]
        // Capture the outgoing track before the visible track flips: listening history must still
        // be attributed to the song the listener actually heard.
        if !isTrackTransitionPending {
            outgoingSourceForHistory = currentSource
            outgoingPositionForHistory = engineProgress()
            outgoingTrackForHistory = outgoingSnapshotIsCurrent
                ? entry.playingTrack
                : await MainActor.run { state.currentTrack }
            listeningSession.endSegment()
        }
        try Task.checkCancellation()
        // The engine still belongs to the outgoing track until `startPlayback` takes over, so the
        // end-of-track watchdog must know a hand-over is in flight. Set *before* the state flip:
        // the progress ticker below reads it on its next 500 ms pass.
        isTrackTransitionPending = true
        let transitionStartedAt = Date()
        self.transitionStartedAt = transitionStartedAt
        // Kept until audio actually starts, so the log can report the latency the listener perceives
        // (engine hand-over *plus* server transcode warm-up and AVPlayer buffering).
        self.systemPlayback.transitionRequestedAt = transitionStartedAt
        // The listener picked another song: silence the outgoing one *now*, not after the network
        // resolve. A hand-over that kept the previous track audible until the new item started reads as
        // "the old song is still playing", which is worse than a short gap.
        stopEngine(preservingNativePlayer: true)
        await replaceCurrentSource(nil)
        // The progress ticker keeps running for scrobbling and the next entry, but
        // it stops *attributing* the outgoing engine's clock to the incoming track while the flag
        // above is set — see `startProgressTimer`. That was the bug behind a skip showing the
        // previous track's progress under the new title.
        guard await commitPresentation(context, { state in
            if state.currentRadio != nil {
                Logger.player.debug("Ending live stream session — switching to queue playback")
            }
            if startsAutoplay {
                guard Self.allowsAutoExtend(enabled: state.isAutoExtendEnabled, repeatMode: state.repeatMode,
                                            isLive: state.isLiveStream),
                      state.currentIndex + 1 == startIndex,
                      state.queue.elementsEqual(tracks.prefix(startIndex)) else { return false }
            }
            // A new explicit queue ends shuffle in the same main-actor transaction as the
            // track flip, rather than in a separate hop ahead of it.
            if replacesQueue { Self.resetShuffle(in: state) }
            if startsAutoplay { state.originalQueueEndIndex = startIndex }
            state.queue = tracks
            state.currentIndex = startIndex
            state.currentRadio = nil
            // Flip the visible track *now*. Resolving the stream below can wait on the network
            // (Jellyfin playbackInfo, credentials, a slow server), and making the title and
            // artwork wait for it is what made a skip feel like it took seconds to change track.
            if state.currentTrack?.id == song.id { state.trackRestartRevision &+= 1 }
            state.currentTrack = song
            state.currentPlaybackTrack = nil
            state.decidedQuality = nil
            // Take the scrubber with it. Leaving the outgoing track's duration/position in place
            // while the ticker ran is what showed the *previous* track's progress under the new
            // track. Starting at 0:00 with the new duration is honest for the whole hand-over.
            state.duration = song.duration
            state.position = 0
            state.pendingSeekPosition = nil
            state.isSeekable = song.duration > 0
            state.playbackState = .loading
            return true
        }) else {
            if contextIsCurrent(context) { isTrackTransitionPending = false }
            return
        }
        if replacesQueue { originalQueueOrder = nil }

        // Warm/activate the audio session while the URL resolver talks to the
        // server. This removes the route/category activation from the critical
        // path between "source resolved" and "first audio".
        configureAudioSessionIfNeeded(preferMultichannel: true)

        // URL resolution happens before the engine's acquisition watchdog exists.
        // Bound this phase too, including a resolver that is slow to honor cancellation.
        let resolutionWatchdog = makePlaybackResolutionWatchdog(context: context, requestID: playbackRequestID)
        defer { resolutionWatchdog.cancel() }
        var source: MediaSource
        do {
            if let preparedSource,
               let local = await preparedLocalURL(source: preparedSource, song: song, serverId: serverId) {
                source = .downloaded(local, playbackSong: preparedSource.playbackSong)
            } else if let preparedSource, preparedSource.playbackSong.map(AtmosVariantCatalogue.isAtmos) != true,
                      let local = await cacheService.cachedURL(forSongId: preparedSource.playbackSong?.id ?? song.id, serverId: serverId) {
                source = .cached(local, playbackSong: preparedSource.playbackSong)
            } else if let preparedSource,
               !preparedSource.isLocal || FileManager.default.fileExists(atPath: preparedSource.url.path) {
                source = preparedSource
                Logger.player.debug("[PLAY] reusing prepared source for '\(song.id, privacy: .public)'")
            } else {
                source = try await mediaResolver.resolve(songId: song.id, serverId: serverId, song: song)
            }
            if !source.isLocal, AudioQualityClassifier.isDolbyAudio(source.playbackSong ?? song),
               await MainActor.run(body: { !streamingSettings.allowsRemoteDolbyAtmos(isCellular: serverService.state.isCellularConnection) }) {
                // A URL prepared on Wi-Fi cannot bypass a newer cellular policy.
                source = try await mediaResolver.resolve(songId: song.id, serverId: serverId, song: song)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let resolveError as LumaError {
            guard epoch == playbackEpoch, !Task.isCancelled else { return }
            if let reopened = await resolveAfterNetworkGap(resolveError, song: song, serverId: serverId, epoch: epoch) {
                source = reopened
            } else {
                guard epoch == playbackEpoch, !Task.isCancelled else { return }
                isTrackTransitionPending = false
                await finishPlaybackFailure(resolveError, context: playbackContext)
                throw resolveError
            }
        } catch {
            guard epoch == playbackEpoch, !Task.isCancelled else { return }
            let failure = PlaybackFailure.classify(error)
            guard PlaybackRecoveryPolicy.decide(failure, permitsAudio: transport.permitsAudio,
                attempted: false, canRefresh: true) == .refreshSource else {
                if failure.kind != .cancelled { await finishPlaybackFailure(.playbackFailed(failure), context: context) }
                throw error
            }
            // One bounded retry for a transient source failure; normal startup stays linear.
            Logger.player.error("Playback resolve failed for '\(song.title, privacy: .private)' (id=\(song.id, privacy: .public)): \(error.logSummary, privacy: .public) — retrying once")
            try await Task.sleep(for: .milliseconds(450))
            guard epoch == playbackEpoch, !Task.isCancelled else { return }
            do {
                source = try await mediaResolver.resolve(songId: song.id, serverId: serverId, song: song)
                Logger.player.info("Playback resolve retry succeeded for '\(song.title, privacy: .private)'")
            } catch let retryError as LumaError {
                guard epoch == playbackEpoch, !Task.isCancelled else { return }
                if let reopened = await resolveAfterNetworkGap(retryError, song: song, serverId: serverId, epoch: epoch) {
                    source = reopened
                } else {
                    guard epoch == playbackEpoch, !Task.isCancelled else { return }
                    isTrackTransitionPending = false
                    await finishPlaybackFailure(retryError, context: playbackContext)
                    throw retryError
                }
            } catch {
                guard epoch == playbackEpoch, !Task.isCancelled else { return }
                if let reopened = await resolveAfterNetworkGap(error, song: song, serverId: serverId, epoch: epoch) {
                    source = reopened
                } else {
                    guard epoch == playbackEpoch, !Task.isCancelled else { return }
                    isTrackTransitionPending = false
                    Logger.player.error("Playback resolve retry failed: \(PlaybackFailure.classify(error).code, privacy: .public)")
                    await finishPlaybackFailure(.playbackFailed(.classify(error)), context: context)
                    throw error
                }
            }
        }

        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        resolutionWatchdog.cancel()
        telemetry.markSourceResolved()
        gaplessBridge.clearPreparedSource()
        Logger.player.info(
            "[TRANSITION-TIMING] resolve finished in \(Int(Date().timeIntervalSince(transitionStartedAt) * 1000), privacy: .public)ms for '\(song.title, privacy: .private)' (id=\(song.id, privacy: .public) queueIndex=\(startIndex, privacy: .public))"
        )
        await startPlayback(song: song, source: source, serverId: serverId, epoch: epoch, preservePlayingState: preservePlayingState)
    }

    /// Main-actor values `performPlay` needs, read in one hop.
    nonisolated struct PlayEntrySnapshot: Sendable {
        let queueIds: [String]
        /// The visible track and its queue row when the request arrived.
        let playingTrack: DisplayableSong?
        let playingIndex: Int
        let position: Double
        let playbackState: PlaybackState
        let activeServerId: UUID?
    }

    @MainActor
    static func resetShuffle(in state: PlayerState) {
        state.isShuffled = false
        state.originalQueueEndIndex = nil
        // Only a running Smart Shuffle session needs ending (and logging).
        guard state.isSmartShuffleActive else { return }
        state.isSmartShuffleActive = false
        Logger.player.debug("Ending Smart Shuffle session — starting new explicit queue")
    }

    private func resetShuffleForNewQueue() async {
        originalQueueOrder = nil
        await MainActor.run { Self.resetShuffle(in: state) }
    }

    func makePlaybackResolutionWatchdog(context: PlaybackContext, requestID: UInt64,
                                        timeout: Duration = .seconds(30)) -> Task<Void, Never> {
        Task { [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                // Cancelled: the source resolved (or was superseded) in time.
                return
            }
            await self?.expirePlaybackResolution(context: context, requestID: requestID)
        }
    }

    private func expirePlaybackResolution(context: PlaybackContext, requestID: UInt64) async {
        guard contextIsCurrent(context), requestID == playbackRequestID,
              isTrackTransitionPending, transport.permitsAudio else { return }
        Logger.player.error("[ACQUIRE] source resolution timed out before engine startup")
        playbackRequestTask?.cancel()
        await finishPlaybackFailure(.timeout, context: context, position: 0)
    }

    private func preparedLocalURL(source: MediaSource, song: DisplayableSong, serverId: UUID) async -> URL? {
        let actual = source.playbackSong ?? song
        if AtmosVariantCatalogue.isAtmos(actual) {
            return await downloadService.downloadedOriginalURL(forSongId: actual.id, serverId: serverId)
        }
        return await downloadService.downloadedURL(forSongId: actual.id, serverId: serverId)
    }

    func startPlayback(
        song: DisplayableSong,
        source: MediaSource,
        serverId: UUID,
        epoch: UInt64,
        preservePlayingState: Bool
    ) async {
        let context = playbackContext
        let publication = makePlaybackPublication()
        let previousJellyfinContext = outgoingSourceForHistory?.jellyfinPlaybackContext
        let previousPosition = outgoingPositionForHistory
        guard epoch == playbackEpoch, !Task.isCancelled else {
            Logger.player.debug("[TRANSITION] dropped stale startPlayback for '\(song.title, privacy: .private)'")
            return
        }
        await recordCurrentTrackPlayback(
            trigger: wasTrackCompletedNaturally ? "track_completed" : "user_skipped",
            overridingTrack: outgoingTrackForHistory
        )
        guard epoch == playbackEpoch, !Task.isCancelled else {
            Logger.player.debug("[TRANSITION] dropped stale startPlayback after history update for '\(song.title, privacy: .private)'")
            return
        }
        outgoingTrackForHistory = nil
        outgoingSourceForHistory = nil
        wasTrackCompletedNaturally = false
        // A fresh track starts with a clean slate: one underrun is a hiccup, and the ceiling we
        // learned from the previous track is remembered on `streamingSettings`, not here.
        underrunCountForCurrentTrack = 0
        didAdaptQualityForCurrentTrack = false
        systemPlayback.resetTrackRecovery()
        progressStallMonitor = PlaybackStallMonitor()
        // The new track is still preparing; do not count artwork/lyrics loading time as listening.
        listeningSession.beginTrack()
        // Background auto-skip must not keep the previous track's scrubber as a health-check anchor
        // (that falsely rebuilds the new track from e.g. 153s while engine is at 40s).
        lastForegroundProgress = 0
        lastForegroundProgressSongId = song.id

        cancelPendingScrobble()
        cancelPendingCacheDownload()
        nowPlaying.cancelLookups()

        // Stop progress timer + detach prior Music Haptics before audio/engine work.
        stopProgressTimer()
        nowPlaying.invalidate()
        // Lock-screen bookkeeping no longer holds the engine start: it was two NowPlayingService
        // hops plus two main-actor commits ahead of every track. The publication sequence keeps
        // a late rate=0 from overwriting the confirmation's newer rate, and this track's
        // metadata task awaits the reset before it publishes ISRC/artwork.
        let resetPublication = makePlaybackPublication()
        let nowPlayingReset: Task<Void, Never>? = nowPlayingService.map { service in
            Task {
                await service.setPlaybackRate(0, publication: resetPublication)
                guard resetPublication.isCurrent, !Task.isCancelled else { return }
                await service.clearISRC()
            }
        }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        // The previous track is already silent: `stopEngine()` runs the moment a song is picked, so this
        // is the belt-and-braces stop for the paths that reach `startPlayback` directly. On AirPlay the
        // player is parked, not released, so the external session survives this boundary.
        stopEngine(preservingNativePlayer: true)
        if let previousJellyfinContext {
            Task { [weak self] in
                await self?.reportJellyfinStopped(previousJellyfinContext, position: previousPosition)
            }
        }

        let (config, isLimitedNetwork) = await MainActor.run {
            (replayGainSettings.config, serverService.state.isLimitedNetwork)
        }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        await applyReplayGain(track: source.playbackSong ?? song, config: config, context: context)
        guard epoch == playbackEpoch, !Task.isCancelled else { return }

        let songId = source.playbackSong?.id ?? song.id
        if Self.isListeningHistoryEnabled {
            // "Now playing" for the server right away; ListenBrainz waits until playback settles.
            Task { [libraryService] in await libraryService.scrobble(songId: songId, submission: false) }
            playingNowTask = Task { [listenBrainzService, weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, Self.isListeningHistoryEnabled, let self else { return }
                let playerState = self.state
                let stillOnSong = await MainActor.run {
                    playerState.playbackState == .playing && playerState.currentTrack?.id == song.id
                }
                if stillOnSong {
                    await listenBrainzService.notifyTrackStarted(song: song)
                }
            }
        }

        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        let useSystemPlayer = shouldUseSystemPlayer(for: song, source: source)
        Logger.player.info(
            "[TRANSITION] advancing to '\(song.title, privacy: .private)' (id=\(song.id, privacy: .public)) — engine=\(useSystemPlayer ? "AVPlayer/Spatial" : "AudioStreaming", privacy: .public)"
        )

        endOfTrackStallStartedAt = nil
        endOfTrackStallProgress = -1
        lastObservedEngineProgress = 0
        seekState = .idle
        seekNeedsCommit = false
        liveStreamStallTask?.cancel()
        liveStreamStallTask = nil
        await replaceCurrentSource(source)
        pendingRestoreInfo = nil

        liftRestoreMute()

        nowPlaying.setISRC(song.isrc, forSongID: song.id)

        let isTranscoding = AudioQualityClassifier.isLossyTranscodeStream(source)
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        // Publish the incoming track *before* the engine is started: an engine that begins
        // playing immediately (a downloaded or cached file) must not have its own confirmation
        // overwritten by this block.
        guard await commitPresentation(context, { state in
            if state.currentTrack?.id == song.id, state.position > 0 { state.trackRestartRevision &+= 1 }
            state.currentTrack = song
            state.duration = song.duration
            state.position = 0
            state.pendingSeekPosition = nil
            state.isSeekable = song.duration > 0
            // A fresh track stays `.loading` until an engine confirms real audio: AVPlayer's
            // time-control status, AudioStreaming's state callback, or measured progress in the
            // progress ticker. Publishing `.playing` here is what made the transport show its
            // pause/stop control for a stream that had not produced a single sample yet.
            state.playbackState = .loading
            state.isPlaybackAvailable = true
            state.isDeliveringTranscodedAudio = isTranscoding
            state.currentPlaybackTrack = source.playbackSong
            return true
        }) else { return }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }

        isTrackTransitionPending = false
        pendingSelectionCommand = nil
        listeningSession.beginTrack()
        let preferredSampleRate = AudioQualityClassifier.nativePlaybackSampleRate(
            for: source.playbackSong ?? song,
            source: source
        )
        startEnginePlayback(
            url: source.url,
            headers: source.customHeaders,
            useSystemPlayer: useSystemPlayer,
            isLimitedNetwork: isLimitedNetwork,
            preferredSampleRate: preferredSampleRate
        )
        if let context = source.jellyfinPlaybackContext {
            Task { [weak self] in await self?.reportJellyfinStarted(context, position: 0) }
        }
        if let started = transitionStartedAt {
            transitionStartedAt = nil
            Logger.player.info(
                "[TRANSITION-TIMING] '\(song.title, privacy: .private)' hand-over completed in \(Int(Date().timeIntervalSince(started) * 1000), privacy: .public)ms (engine=\(useSystemPlayer ? "AVPlayer" : "AudioStreaming", privacy: .public) transcoded=\(isTranscoding, privacy: .public))"
            )
        }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }

        startProgressTimer()
        schedulePlaybackAcquisitionRecovery(song: song, serverId: serverId, epoch: epoch)

        startPositionSaveTimer()
        // The outgoing EOF handler must release the queue before artwork or a server
        // playback report can suspend. The next selection cancels this track's work.
        trackMetadataTask = Task { [weak self] in
            await self?.finishTrackMetadata(song: song, source: source, serverId: serverId,
                                            publication: publication, after: nowPlayingReset)
        }
    }

    private func finishTrackMetadata(song: DisplayableSong, source: MediaSource, serverId: UUID,
                                     publication: PlaybackPublication,
                                     after nowPlayingReset: Task<Void, Never>? = nil) async {
        let epoch = publication.context.epoch
        // Widgets first: the steps below wait on the server, downloads and queue
        // extension, which used to leave the widget on the previous song.
        await publishWidgetStatus(recordTrackStart: true)
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        // Keep the original order: rate=0 and the ISRC clear land before this track's metadata.
        await nowPlayingReset?.value
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        let coverURL = await resolveArtworkURL(for: song)
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        let coverHeaders: [String: String]
        do {
            coverHeaders = try await serverService.activeCredentials().customHeaders
        } catch {
            Logger.player.warning("[CREDENTIALS] activeCredentials failed, using empty artwork headers: \(error.logSummary, privacy: .public)")
            coverHeaders = [:]
        }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }

        let (queueIndex, queueCount, shownState) = await MainActor.run {
            (state.currentIndex, state.queue.count, state.playbackState)
        }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        let lockScreenInfo = nowPlaying.snapshot(
            for: song, duration: song.duration, position: engineProgress(),
            rate: NowPlayingPusher.rate(requested: nil, playbackState: shownState),
            artwork: (coverURL, coverHeaders), queue: (queueIndex, queueCount), publication: publication
        )
        await nowPlayingService?.update(with: lockScreenInfo)
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        await scheduleAutomaticDownload(song: source.playbackSong ?? song, serverId: serverId)
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        scheduleEphemeralCache(song: song, source: source, serverId: serverId)
        await ensureGaplessPreparation()
        guard epoch == playbackEpoch, !Task.isCancelled else { return }

        Task.detached { [weak self] in
            await self?.resolveAndPublishISRC(for: song)
        }
        await saveSession()
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        preloadNextTrackArtwork()
        await evaluateAutoExtend()
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        guard contextIsCurrent(publication.context), transport.permitsAudio else { return }
        await reportOpenSubsonicPlayback(state: .playing, songId: song.id, positionMs: 0)
    }
}
