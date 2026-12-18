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
    // MARK: - Gapless pre-queue

    /// Hands the AudioStreaming engine the next queue entry ahead of time so it pre-buffers and
    /// transitions without a gap. When a bridge is armed, `handleEndOfTrack` advances app state
    /// instead of re-creating the engine.
    ///
    /// The *decision* lives in `GaplessPolicy` (user setting, crossfade arbitration, metered
    /// network, multichannel routing, device budget); this method only carries it out.
    func ensureGaplessPreparation(snapshot: ProgressTickSnapshot? = nil) async {
        prepareArmedStreamAutoMixIfReady()
        guard gaplessEnabled, !isTrackTransitionPending, !isHandlingEndOfTrack,
              seekState == .idle,
              gaplessBridge.next == nil, gaplessPreparationTask == nil,
              Date() >= nextGaplessPreparationAttempt else { return }
        let isPlaying = systemPlayback.isActive
            ? systemEngine.state == .playing : engine.state == .playing
        let stable = gaplessPreparationStability.observe(mediaTime: engineProgress(),
            now: ProcessInfo.processInfo.systemUptime, isPlaying: isPlaying)
        guard isPlaying, currentSource?.isLocal == true || stable else { return }
        let epoch = playbackEpoch
        // The progress tick's snapshot replaces both main-actor reads; any other caller,
        // or a tick whose context has moved on, reads them as before.
        let tick = currentTickSnapshot(snapshot)
        if systemPlayback.isActive, let source = currentSource {
            let trackLength: Double
            if let tick { trackLength = tick.duration } else { trackLength = await MainActor.run { state.duration } }
            if !PlaybackBufferPolicy.canPrepareNext(isLocal: source.isLocal,
                    bufferedAhead: systemEngine.bufferedDuration,
                    remaining: trackLength - engineProgress(),
                    isWireless: engineCapabilities.wirelessRoute) { return }
        }
        let context: (DisplayableSong?, UUID?, RepeatMode, Int, Int)
        if let tick {
            context = (tick.currentTrack, tick.activeServer?.id, tick.repeatMode, tick.currentIndex, tick.queueCount)
        } else {
            context = await MainActor.run { (state.currentTrack, serverService.state.activeServer?.id,
                                             state.repeatMode, state.currentIndex, state.queue.count) }
        }
        guard epoch == playbackEpoch, gaplessPreparationTask == nil,
              GaplessPolicy.nextIndex(current: context.3, count: context.4, repeatMode: context.2) != nil,
              let song = context.0, let serverId = context.1 else { return }
        nextGaplessPreparationAttempt = Date().addingTimeInterval(5)
        gaplessPreparationGeneration &+= 1
        let preparation = gaplessPreparationGeneration
        gaplessPreparationTask = Task { [weak self] in
            guard let self else { return }
            await self.scheduleGaplessPreQueue(current: song, serverId: serverId, epoch: epoch)
            await self.finishGaplessPreparation(generation: preparation)
        }
    }

    /// The next track was resolved and cannot be bridged for a reason that will not
    /// change within this track (route, format or policy). The normal 5 s backoff
    /// repeated the resolve — which can be a server round trip — about 48 times per
    /// four-minute song. Queue edits and track changes still reset the attempt time.
    private func deferGaplessRetry(epoch: UInt64, preparation: UInt64) {
        guard epoch == playbackEpoch, preparation == gaplessPreparationGeneration else { return }
        nextGaplessPreparationAttempt = Date().addingTimeInterval(60)
    }

    private func finishGaplessPreparation(generation: UInt64) {
        if generation == gaplessPreparationGeneration { gaplessPreparationTask = nil }
    }

    func scheduleGaplessPreQueue(current: DisplayableSong, serverId: UUID, epoch: UInt64) async {
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        guard gaplessBridge.next == nil else { return }
        let systemGeneration = systemPlayback.generation
        let preparationGeneration = gaplessPreparationGeneration
        let (queue, currentIndex, repeatMode) = await MainActor.run { (state.queue, state.currentIndex, state.repeatMode) }
        let transitionConfig = crossfadeConfig
        guard let next = GaplessPolicy.nextIndex(current: currentIndex, count: queue.count, repeatMode: repeatMode)
            .map({ queue[$0] }) else { return }

        let (isLimited, account, accountRevision) = await MainActor.run {
            let serverState = serverService.state
            return (serverState.isLimitedNetwork, serverState.activeServer, serverState.accountRevision)
        }
        guard let account, account.id == serverId else { return }
        // Buffering one already-selected next song is continuous playback, not an offline
        // cache download. The active network's streaming-quality preference still applies.
        let allowCellular = true
        let isAlbumPair = GaplessPolicy.isAlbumPair(currentAlbumId: current.albumId, currentTrackNumber: current.trackNumber,
                                                    nextAlbumId: next.albumId, nextTrackNumber: next.trackNumber)
        // A multichannel / Atmos next track must not be handed to the gapless AudioStreaming
        // bridge — AudioStreaming hardcodes a stereo output and would silently downmix surround
        // beds / Atmos to stereo. Skipping the bridge lets end-of-track fall through to play(),
        // which re-routes the track through AVPlayer and preserves multichannel.
        var requiresSystemPlayer = !transitionConfig.mode.overlapsTracks
            && !systemPlayback.isActive && AudioQualityClassifier.requiresSystemPlayer(next)

        func decision(nextSourceIsLocal: Bool, allowMeteredNetwork: Bool) -> GaplessDecision {
            GaplessPolicy.decision(
                hasNextTrack: true,
                crossfadeDuration: 0,
                crossfadeDisabledForAlbumPairs: false,
                isAlbumPair: isAlbumPair,
                requiresSystemPlayer: requiresSystemPlayer,
                gaplessEnabled: gaplessEnabled,
                isMeteredNetwork: isLimited,
                nextSourceIsLocal: nextSourceIsLocal,
                allowMeteredNetwork: allowMeteredNetwork,
                deviceAllowsPrebuffer: LumaPerformance.allowsGaplessPrebuffer
            )
        }

        // Resolving the next source can reach the network (Jellyfin `playbackInfo`), so the
        // preflight treats a metered network as permitted: the resolve below then only happens for
        // a transition that is going to bridge anyway.
        let preflight = decision(nextSourceIsLocal: false, allowMeteredNetwork: true)
        guard preflight == .bridge else {
            logGaplessSkip(next, reason: preflight)
            return
        }

        guard let nextSource = try? await mediaResolver.resolve(songId: next.id, serverId: serverId, song: next) else {
            return
        }
        if transitionConfig.mode.overlapsTracks {
            let canUseMixer = Self.supportsPCMTransition(source: nextSource, song: next)
            // Return to the PCM engine on the next eligible track after a native
            // route or format. Pre-queuing it natively would retain the fallback.
            if systemPlayback.isActive, canUseMixer, engineCapabilities.routeAllowsPCMMixing,
               engine is AudioStreamingPlayerEngine {
                deferGaplessRetry(epoch: epoch, preparation: preparationGeneration)
                return
            }
            requiresSystemPlayer = !systemPlayback.isActive && !canUseMixer
        } else {
            requiresSystemPlayer = !systemPlayback.isActive && AudioQualityClassifier.requiresSystemPlayer(nextSource.playbackSong ?? next)
        }
        let resolved = decision(nextSourceIsLocal: nextSource.isLocal, allowMeteredNetwork: allowCellular)
        guard resolved == .bridge else {
            logGaplessSkip(next, reason: resolved)
            deferGaplessRetry(epoch: epoch, preparation: preparationGeneration)
            return
        }
        logGaplessFormat(current: current, next: nextSource.playbackSong ?? next)

        guard epoch == playbackEpoch, !Task.isCancelled,
              systemGeneration == systemPlayback.generation else { return }
        guard systemPlayback.isActive || nextSource.url.pathExtension.lowercased() != "m3u8" else {
            deferGaplessRetry(epoch: epoch, preparation: preparationGeneration)
            return
        }
        let transition = await preparePCMTransition(current: current, next: next, nextSource: nextSource,
                                                     account: account, config: transitionConfig, isAlbumPair: isAlbumPair)
        let gainSettings = await MainActor.run { replayGainSettings.config }
        let nextGain = ReplayGainService.plan(track: nextSource.playbackSong ?? next, config: gainSettings).gainDB
        let lease: URL?
        if case .cached(let url, _) = nextSource {
            await cacheService.retainPlayback(url: url)
            lease = url
        } else {
            lease = nil
        }
        let nextIsStillQueued = await MainActor.run {
            guard serverService.state.accountRevision == accountRevision,
                  let index = GaplessPolicy.nextIndex(current: state.currentIndex, count: state.queue.count,
                                                      repeatMode: state.repeatMode) else { return false }
            return state.queue[index].id == next.id
        }
        guard nextIsStillQueued, epoch == playbackEpoch, !Task.isCancelled,
              systemGeneration == systemPlayback.generation, transitionConfig == crossfadeConfig,
              gaplessBridge.next == nil, preparationGeneration == gaplessPreparationGeneration else {
            if let lease { await cacheService.releasePlayback(url: lease) }
            return
        }
        // Album gapless can take precedence over an enabled crossfade setting. Its prepared
        // stream already owns the next song; avoid a competing full-file prefetch.
        crossfadePrefetcher.cancel()
        preparedCacheLease = lease
        gaplessBridge.arm(next: next, source: nextSource, epoch: epoch)
        if systemPlayback.isActive {
            // An AirPlay receiver re-buffers on its own side, so a queued successor has to be
            // deep enough to cross the boundary without a re-negotiation.
            let buffer = PreparedNextBufferPolicy.forwardBuffer(
                isLocal: nextSource.isLocal,
                isLimited: isLimited,
                isWireless: engineCapabilities.wirelessRoute
            )
            guard systemEngine.prepareNext(url: nextSource.url, headers: nextSource.customHeaders,
                                           permitsSpatialAudio: streamingSettings.permitsSpatialAudio,
                                           forwardBuffer: buffer) else {
                telemetry.finishGapless(.failure, failed: true)
                DiagnosticsCenter.shared.report(.gapless)
                cancelGaplessBridge()
                return
            }
        } else if let streaming = engine as? AudioStreamingPlayerEngine {
            let selectedTransition = engineCapabilities.supportsOverlappingCrossfade ? transition : nil
            let capture = transitionConfig.mode == .autoMix && AutoMixAnalysisStore.analysisAllowed
            if capture, engineCapabilities.supportsOverlappingCrossfade, let source = currentSource,
               !source.isLiveStream, streamTimeOffset == 0,
               !source.isLocal || !nextSource.isLocal,
               !Self.prefersIntactTransition(current), !Self.prefersIntactTransition(next),
               current.duration.isFinite, current.duration > 8 {
                streaming.setTransitionAnalysisEnabled(true, expectedURL: source.url)
                pendingStreamAutoMix = PendingStreamAutoMix(outgoingURL: source.url, incomingURL: nextSource.url,
                    expectedDuration: current.duration, incomingDuration: next.duration,
                    epoch: epoch, accountRevision: accountRevision, isAlbumPair: isAlbumPair,
                    recipeSeed: AutoMixRecipe.seed(outgoing: current.id, incoming: next.id))
            }
            streaming.queue(url: nextSource.url, headers: nextSource.customHeaders,
                            transition: selectedTransition, gain: pow(10, nextGain / 20),
                            capturesTransitionAnalysis: capture)
        } else {
            engine.queue(url: nextSource.url, headers: nextSource.customHeaders)
        }
        telemetry.beginGapless()
        Logger.player.info("[GAPLESS] pre-queued '\(next.title, privacy: .private)' for seamless transition")
    }

    private func preparePCMTransition(
        current: DisplayableSong, next: DisplayableSong, nextSource: MediaSource,
        account: ServerSnapshot, config: CrossfadeConfig, isAlbumPair: Bool
    ) async -> PCMTransition? {
        guard config.mode.overlapsTracks, engineCapabilities.supportsOverlappingCrossfade,
              engine is AudioStreamingPlayerEngine, let currentSource else { return nil }
        if config.mode == .crossfade {
            guard !isAlbumPair || !config.disableForGapless else { return nil }
            let trackLimit = [current.duration, next.duration].filter { $0.isFinite && $0 > 0 }
                .map { $0 * 0.5 }.min() ?? config.duration
            let duration = min(config.duration, trackLimit)
            return duration >= 1 ? PCMTransition(duration: duration, allowsShorterOverlap: true) : nil
        }

        // Already-local tracks can use whole-track features. A streamed pair
        // stays queued gaplessly while its ordinary decoders supply the PCM.
        guard !Self.prefersIntactTransition(current), !Self.prefersIntactTransition(next),
              currentSource.isLocal, nextSource.isLocal,
              let budget = AutoMixPlanner.analysisBudget(remaining: current.duration - engineProgress()),
              let pair = await Self.analyses(within: budget, current: (currentSource.url, current.id),
                                             next: (nextSource.url, next.id), account: account) else { return nil }
        let (outgoing, incoming) = pair
        let remaining = max(0, outgoing.duration - engineProgress())
        let plan = AutoMixPlanner.plan(AutoMixRequest(outgoing: outgoing, incoming: incoming,
            fadeDuration: AutoMixPlanner.preferredDuration(outgoing: outgoing), remaining: remaining, trackDuration: outgoing.duration,
            hasNext: true, repeatOne: false, autoMixEnabled: true, supportsOverlap: true,
            isLocal: true, isWireless: false, gaplessEnabled: true, isGaplessAlbumPair: false,
            isAlbumPair: isAlbumPair, recipeSeed: AutoMixRecipe.seed(outgoing: current.id, incoming: next.id)))
        let execution = AutoMixPlanner.execution(for: plan, trackDurations: [current.duration, next.duration],
                                                 incomingLeadingSilence: AutoMixPlanner.leadingSilence(incoming))
        lastAutoMixDecision = AutoMixPlanner.decision(for: plan, execution: execution)
        Logger.player.info("[AUTOMIX] local style=\(execution.style.rawValue, privacy: .public) reason=\(plan.reason, privacy: .public) duration=\(execution.transition?.duration ?? 0)")
        return execution.transition
    }

    /// Both analyses, or `nil` once the deadline passes so the successor still gets queued.
    private nonisolated static func analyses(
        within seconds: Double, current: (url: URL, id: String), next: (url: URL, id: String),
        account: ServerSnapshot
    ) async -> (AutoMixAnalysis, AutoMixAnalysis)? {
        await withTaskGroup(of: (AutoMixAnalysis, AutoMixAnalysis)?.self) { group in
            group.addTask {
                guard let outgoing = await AutoMixAnalysisStore.shared.analysis(
                        for: current.url, server: account.id, account: account.username, track: current.id),
                      let incoming = await AutoMixAnalysisStore.shared.analysis(
                        for: next.url, server: account.id, account: account.username, track: next.id) else { return nil }
                return (outgoing, incoming)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func prepareArmedStreamAutoMixIfReady() {
        guard let pending = pendingStreamAutoMix, pending.epoch == playbackEpoch,
              gaplessPreparationTask == nil, gaplessBridge.source?.url == pending.incomingURL,
              !isTrackTransitionPending, !isHandlingEndOfTrack, !systemPlayback.isActive,
              seekState == .idle, crossfadeConfig.mode == .autoMix,
              engineCapabilities.supportsOverlappingCrossfade, AutoMixAnalysisStore.analysisAllowed,
              let streaming = engine as? AudioStreamingPlayerEngine, streaming.state == .playing,
              pending.expectedDuration - streaming.progress < 25,
              let input = streaming.transitionAnalysis(outgoingURL: pending.outgoingURL,
                                                       incomingURL: pending.incomingURL) else { return }
        // A premature server EOF can produce a perfectly analysable tail at the
        // wrong position. Keep normal transport recovery in charge in that case.
        pendingStreamAutoMix = nil
        guard abs(input.outgoingDuration - pending.expectedDuration) <= 1.5 else { return }
        let generation = gaplessPreparationGeneration
        gaplessPreparationTask = Task { [weak self] in
            guard let self else { return }
            if let analysis = await AutoMixAnalysisStore.shared.analyzeStreamWindows(
                outgoing: input.outgoingTail, incoming: input.incomingHead, sampleRate: input.sampleRate
            ) {
                await self.applyStreamAutoMix(analysis, input: input, pending: pending, generation: generation)
            }
            await self.finishGaplessPreparation(generation: generation)
        }
    }

    private func applyStreamAutoMix(_ analysis: (outgoing: AutoMixAnalysis, incoming: AutoMixAnalysis),
                                    input: PCMTransitionAnalysis, pending: PendingStreamAutoMix,
                                    generation: UInt64) async {
        let revision = await MainActor.run { serverService.state.accountRevision }
        guard !Task.isCancelled, generation == gaplessPreparationGeneration,
              revision == pending.accountRevision, pending.epoch == playbackEpoch,
              crossfadeConfig.mode == .autoMix, gaplessBridge.source?.url == pending.incomingURL,
              seekState == .idle, !systemPlayback.isActive, engineCapabilities.supportsOverlappingCrossfade,
              let streaming = engine as? AudioStreamingPlayerEngine else { return }
        let plan = AutoMixPlanner.plan(AutoMixRequest(outgoing: analysis.outgoing, incoming: analysis.incoming,
            fadeDuration: AutoMixPlanner.preferredDuration(outgoing: analysis.outgoing), remaining: max(0, input.outgoingDuration - streaming.progress),
            trackDuration: input.outgoingDuration, hasNext: true, repeatOne: false, autoMixEnabled: true,
            supportsOverlap: true, isLocal: false, isWireless: false, gaplessEnabled: true,
            isGaplessAlbumPair: false, isAlbumPair: pending.isAlbumPair, outgoingWindowStart: input.outgoingTailStart,
            recipeSeed: pending.recipeSeed))
        let execution = AutoMixPlanner.execution(for: plan,
            trackDurations: [input.outgoingDuration, pending.incomingDuration],
            incomingLeadingSilence: AutoMixPlanner.leadingSilence(analysis.incoming))
        Logger.player.info("[AUTOMIX] stream style=\(execution.style.rawValue, privacy: .public) reason=\(plan.reason, privacy: .public) duration=\(execution.transition?.duration ?? 0)")
        let applied = execution.transition.map {
            streaming.applyAnalyzedTransition($0, outgoingID: input.outgoingID, incomingID: input.incomingID)
        }
        if applied == false { Logger.player.info("[AUTOMIX] stream mix arrived too late; gapless join kept") }
        // Diagnostics report a mix only when the renderer accepted it.
        lastAutoMixDecision = applied == false ? nil : AutoMixPlanner.decision(for: plan, execution: execution)
    }

    private nonisolated static func prefersIntactTransition(_ song: DisplayableSong) -> Bool {
        let genre = song.genre?.lowercased() ?? ""
        return genre.contains("classical") || genre == "opera" || genre == "live"
    }

    /// One debug line per skipped transition: "why did I hear a gap?" is answered from a device log.
    /// Records a format change across a bridged join; the join still bridges (see
    /// `GaplessFormatContinuity`).
    private func logGaplessFormat(current: DisplayableSong, next: DisplayableSong) {
        let continuity = GaplessPolicy.formatContinuity(
            currentSampleRate: current.samplingRate, currentChannels: current.channelCount,
            currentCodec: current.contentType, nextSampleRate: next.samplingRate,
            nextChannels: next.channelCount, nextCodec: next.contentType)
        guard continuity != .matching else { return }
        Logger.player.debug("[GAPLESS] format continuity: \(continuity.rawValue, privacy: .public)")
    }

    private func logGaplessSkip(_ next: DisplayableSong, reason: GaplessDecision) {
        let skippedTitle = next.title
        Logger.player.debug("[GAPLESS] '\(skippedTitle, privacy: .private)' not pre-queued — \(reason.rawValue, privacy: .public)")
    }

    // MARK: - End of track

    /// Reuse AVQueuePlayer's native prepared item for an explicit next-track request.
    /// Claim the transition before emitting engine events so EOF and manual next cannot both pop.
    func advancePreparedSystemTrack(tracks: [DisplayableSong], startIndex: Int) async -> Bool {
        guard systemPlayback.isActive, progressTask != nil, !isRestoringSession,
              !isTrackTransitionPending, !isHandlingEndOfTrack,
              gaplessBridge.epoch == playbackEpoch, let next = gaplessBridge.next,
              let source = gaplessBridge.source, tracks.indices.contains(startIndex),
              tracks[startIndex].id == next.id else { return false }
        let epoch = playbackEpoch
        let requestID = playbackRequestID
        let matches = await MainActor.run {
            state.playbackState == .playing && startIndex == GaplessPolicy.nextIndex(current: state.currentIndex, count: state.queue.count, repeatMode: state.repeatMode)
                && tracks.map(\.id) == state.queue.map(\.id)
        }
        guard matches, epoch == playbackEpoch, requestID == playbackRequestID, !Task.isCancelled,
              !isHandlingEndOfTrack, !isTrackTransitionPending else { return false }
        isHandlingEndOfTrack = true
        defer { isHandlingEndOfTrack = false }
        guard systemEngine.advanceToPreparedNext(expectedURL: source.url) else { return false }
        stopSystemPlayerProgressWatchdog()
        let advanced = await finalizeGaplessBridge(epoch: epoch, completedNaturally: false)
        if systemPlayback.isActive { startSystemPlayerProgressWatchdog(generation: systemPlayback.generation) }
        return advanced
    }

    func handleEndOfTrack(
        engineConfirmed: Bool = false,
        finishedEntryIdentifier: String? = nil,
        expectedContext: PlaybackContext? = nil,
        finishedProgress: Double? = nil
    ) async {
        guard expectedContext == nil || expectedContext == playbackContext else { return }
        guard !hasPendingSelection, seekState == .idle, Date() >= systemPlayback.seekSettleDeadline,
              !isTrackTransitionPending else { return }
        guard finishedEntryIdentifier == nil || !systemPlayback.isActive else { return }
        // AVQueuePlayer owns the armed transition; its currentItem observer confirms the swap.
        if systemPlayback.isActive, systemEngine.hasQueuedItem { return }
        guard !isRestoringSession, pendingRestoreInfo == nil, restorePauseTask == nil else {
            Logger.player.warning("[END-OF-TRACK] suppressed — session restore in progress")
            return
        }
        guard !isHandlingEndOfTrack else {
            Logger.player.warning("[END-OF-TRACK] already handling — skipping duplicate")
            return
        }
        guard Date().timeIntervalSince(lastEndOfTrackTransitionAt) >= 0.75 else {
            Logger.player.debug("[END-OF-TRACK] duplicate EOF/watchdog event ignored")
            return
        }
        if let finishedEntryIdentifier,
           finishedEntryIdentifier != currentSource?.url.absoluteString,
           finishedEntryIdentifier != currentSource?.transcodeRequest(at: streamTimeOffset)?.url.absoluteString {
            Logger.player.debug("[END-OF-TRACK] stale engine entry ignored")
            return
        }
        let context = playbackContext
        let epochAtEntry = playbackEpoch
        let eofSnapshot = await MainActor.run { (state.duration, state.position, state.playbackState) }
        guard contextIsCurrent(context), !hasPendingSelection, eofSnapshot.2.hasPlaybackIntent,
              !isTrackTransitionPending else { return }
        let eofPosition = max(engineProgress(), eofSnapshot.1, finishedProgress ?? 0, lastObservedEngineProgress)
        if !gaplessBridge.wasSelected, currentSource?.isLocal == false, currentSource?.isLiveStream == false,
           Self.isPrematureTranscodeEnd(duration: eofSnapshot.0, offset: streamTimeOffset, position: eofPosition) {
            // A truncated original/encoder response is a transport failure, never a completed listen
            // or a repeat-one request. Retry at the retained position once, then expose failure.
            await recoverUnexpectedStreamReset(position: eofPosition)
            return
        }
        let parsedDuration = engineDuration()
        let expectedCachedDuration = parsedDuration.isFinite && parsedDuration > 0 ? parsedDuration : eofSnapshot.0
        if engineConfirmed, !gaplessBridge.wasSelected, case .cached = currentSource,
           expectedCachedDuration > 10,
           eofPosition < expectedCachedDuration - max(5, expectedCachedDuration * 0.1) {
            // A cached body without Content-Length can truncate while its record still
            // matches the stored size. A grossly early EOF must recover this song, not skip it.
            if await recoverFailedCachedPlayback(context: context) { return }
            guard contextIsCurrent(context) else { return }
        }
        if engineConfirmed, gaplessBridge.next == nil, eofSnapshot.0 > 1, eofPosition < 0.1 {
            // Empty/truncated responses may report EOF without ever producing audio.
            // Keep the user's selection available for retry instead of skipping it.
            await finishPlaybackFailure(.timeout, context: context, position: eofSnapshot.1)
            return
        }
        let trackIdAtEntry = await MainActor.run { state.currentTrack?.id }
        guard contextIsCurrent(context), !isHandlingEndOfTrack else { return }
        isHandlingEndOfTrack = true
        defer { isHandlingEndOfTrack = false }
        let trackIdNow = await MainActor.run { state.currentTrack?.id }
        guard epochAtEntry == playbackEpoch, trackIdAtEntry == trackIdNow,
              seekState == .idle, Date() >= systemPlayback.seekSettleDeadline else {
            Logger.player.debug("[END-OF-TRACK] ignored — track changed during skip")
            return
        }
        lastEndOfTrackTransitionAt = Date()
        let loopMode = await MainActor.run { state.repeatMode }
        guard contextIsCurrent(context), transport.permitsAudio else { return }
        if loopMode != .one,
           await engineMovedIntoArmedEntry(epoch: epochAtEntry),
           await finalizeGaplessBridge(epoch: epochAtEntry) {
            // The queued entry is audibly advancing. App state can now follow it without
            // re-creating the engine or requiring a manual resume.
            Logger.player.info("[GAPLESS] transition confirmed by engine start/progress")
            return
        }
        guard await MainActor.run(body: { state.playbackState != .paused }) else { return }
        guard contextIsCurrent(context), transport.permitsAudio else { return }
        if gaplessBridge.next != nil, loopMode == .one {
            cancelGaplessBridge()
        }
        // A failed bridge still owns a resolved source. Normal play captures and then
        // cancels it; clearing it here would force a second server resolution at EOF.
        if loopMode == .one {
            wasTrackCompletedNaturally = true
            await recordCurrentTrackPlayback(trigger: "repeat_one")
            guard contextIsCurrent(context), transport.permitsAudio else { return }
            wasTrackCompletedNaturally = false
            listeningSession.beginTrack()
            if let replaySource = currentSource {
                // The restart owns a new clock. Retaining the previous EOF sample makes the
                // progress fallback interpret the first new sample as another completed loop.
                lastObservedEngineProgress = 0
                endOfTrackStallStartedAt = nil
                progressStallMonitor = PlaybackStallMonitor()
                systemPlayback.resetTrackRecovery()
                setEngineVolume(restoredVolume)
                guard await commitPresentation(context, { presented in
                    presented.position = 0
                    presented.pendingSeekPosition = nil
                    presented.trackRestartRevision &+= 1
                    presented.playbackState = .loading
                    return true
                }) else { return }
                let song = await MainActor.run { state.currentTrack }
                guard contextIsCurrent(context), transport.permitsAudio else { return }
                let useSystem = song.map { shouldUseSystemPlayer(for: $0, source: replaySource) } == true
                    || systemPlayback.isActive
                startEnginePlayback(
                    url: replaySource.url,
                    headers: replaySource.customHeaders,
                    useSystemPlayer: useSystem,
                    preferredSampleRate: song.flatMap {
                        AudioQualityClassifier.nativePlaybackSampleRate(for: $0, source: replaySource)
                    }
                )
            }
        } else {
            wasTrackCompletedNaturally = true
            guard epochAtEntry == playbackEpoch else {
                Logger.player.debug("[END-OF-TRACK] ignored — playback advanced before skip")
                return
            }
            do {
                try await skipToNext()
            } catch let advanceError {
                Logger.player.error("[TRANSITION] handleEndOfTrack: skipToNext() failed: \(advanceError.logSummary, privacy: .public)")
            }
        }
    }

    /// Grace window for a bridged transition that the end-of-track watchdog reached first.
    ///
    /// The watchdog runs off the *metadata* duration, which is frequently a little shorter than the
    /// real stream. It can therefore fire while the engine is still finishing the current entry and
    /// about to switch into the pre-buffered one. Tearing the bridge down at that moment is what
    /// produced "one second of the next track, then silence, then it plays from the beginning":
    /// the engine had already advanced, and `play()` restarted it from zero.
    ///
    /// Returns true when the engine demonstrably moved into the armed entry (its clock came back
    /// to ~0, or it jumped backwards by more than a second), or when app state already advanced.
    private func engineMovedIntoArmedEntry(epoch: UInt64) async -> Bool {
        guard gaplessBridge.next != nil, !systemPlayback.isActive else { return false }
        let baseline = engineProgress()
        var previous = baseline
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(Self.bridgedEntryGracePeriod)
        while Date() < deadline {
            if epoch != playbackEpoch { return true }
            let progress = engineProgress()
            let state = activeEngine.state
            if Self.confirmsBridgedEntryProgress(
                previous: previous,
                current: progress,
                engineState: state, selected: gaplessBridge.wasSelected
            ) {
                return true
            }
            // Normal selection briefly reports buffering. Do not pause the audio graph
            // unless the selected entry has actually remained motionless for a grace period.
            let wantsPlayback = await MainActor.run { self.state.playbackState != .paused }
            guard wantsPlayback, epoch == playbackEpoch else { return false }
            if Self.shouldRecoverBridgedEntry(
                selected: gaplessBridge.wasSelected,
                elapsed: Date().timeIntervalSince(startedAt),
                previous: previous, current: progress, engineState: state
            ) {
                recoverQueuedAudioStreamingTransitionIfNeeded()
            }
            previous = progress
            do {
                try await Task.sleep(for: .milliseconds(120))
            } catch {
                return false
            }
        }
        Logger.player.debug("[GAPLESS] armed entry never appeared in the engine clock — falling back to a normal advance")
        return false
    }

    /// AudioStreaming calls this when it *selects* the queued entry. The callback is emitted while
    /// its internal state is still `waitingForData`, so it is only a hand-off signal and never
    /// proof that audio is moving. Leave the renderer uninterrupted; the progress watchdog
    /// handles recovery only if this selected entry remains stalled.
    func handleEngineStartedEntry(entryIdentifier: String, expectedContext: PlaybackContext? = nil) async {
        guard expectedContext == nil || expectedContext == playbackContext else { return }
        guard !hasPendingSelection, !gaplessBridge.wasSelected, let armed = gaplessBridge.source else { return }
        guard entryIdentifier == armed.url.absoluteString else { return }
        gaplessBridge.wasSelected = true
        // Some engine handoffs do not emit an EOF stop reason. Start the same progress
        // confirmation from selection as well, so a parked zero clock still gets recovered.
        await handleEndOfTrack(engineConfirmed: true)
    }

    private func recoverQueuedAudioStreamingTransitionIfNeeded() {
        guard !systemPlayback.isActive, !gaplessBridge.recoveryWasRequested else { return }
        gaplessBridge.recoveryWasRequested = true
        (engine as? any AudioStreamingPlaybackEngine)?.recoverQueuedTransitionIfNeeded()
    }

    nonisolated static func shouldRecoverBridgedEntry(
        selected: Bool, elapsed: TimeInterval,
        previous: Double, current: Double, engineState: AudioPlayerState
    ) -> Bool {
        selected && elapsed >= 0.6
            && previous.isFinite && current.isFinite
            && abs(current - previous) < 0.01
            && (engineState == .bufferring || engineState == .paused)
    }

    private nonisolated static let bridgedEntryGracePeriod: TimeInterval = 2.5
    /// Engine progress below this means the engine restarted its clock, i.e. it moved on to the
    /// pre-buffered entry.
    private nonisolated static let bridgedEntryProgressResetThreshold: Double = 2.0

    /// A zero clock at EOF is ambiguous: it can mean the queued entry is playing, or that the
    /// completed transport is parked. Require both a playing engine and forward clock motion (or
    /// an obvious wrap) before treating it as a successful gapless handoff.
    nonisolated static func confirmsBridgedEntryProgress(
        previous: Double,
        current: Double,
        engineState: AudioPlayerState, selected: Bool = false
    ) -> Bool {
        guard engineState == .playing, previous.isFinite, current.isFinite else { return false }
        if previous > Self.bridgedEntryProgressResetThreshold, current + 1 < previous {
            return true
        }
        return (selected || current < Self.bridgedEntryProgressResetThreshold) && current > previous + 0.02
    }

    /// Completes a seamless gapless transition. Returns `true` when a bridge was armed and the
    /// engine already advanced to its pre-buffered next entry, in which case app state is advanced
    /// in place — the engine must NOT be restarted.
    func finalizeGaplessBridge(epoch: UInt64, completedNaturally: Bool = true) async -> Bool {
        var gaplessResult: DiagnosticsResult = .cancelled
        var gaplessFailed = false
        defer { telemetry.finishGapless(gaplessResult, failed: gaplessFailed) }
        let context = playbackContext
        guard transport.permitsAudio, !completedNaturally || !hasPendingSelection else { return false }
        guard let next = gaplessBridge.next, let nextSource = gaplessBridge.source else {
            return false
        }
        guard epoch == playbackEpoch, gaplessBridge.epoch == epoch else {
            gaplessBridge.clearPreparedSource()
            return false
        }
        // The pre-queued entry must still be the queue's actual next track. If the queue was
        // mutated (remove / move / clear) after arming, finalizing would advance app state to a
        // track the engine may no longer be playing — or to an out-of-range index — which shows
        // up as "jumped back to the start / repeating". Fall back to the normal skipToNext path.
        let (queue, currentIndex, repeatMode) = await MainActor.run { (state.queue, state.currentIndex, state.repeatMode) }
        guard contextIsCurrent(context), transport.permitsAudio else { return true }
        guard let expectedNextIndex = GaplessPolicy.nextIndex(current: currentIndex, count: queue.count, repeatMode: repeatMode),
              queue[expectedNextIndex].id == next.id else {
            Logger.player.warning("[GAPLESS] bridge stale — queue changed after arming; falling back to normal advance")
            gaplessResult = .failure
            gaplessFailed = true
            telemetry.finishGapless(.failure, failed: true)
            DiagnosticsCenter.shared.report(.gapless)
            cancelGaplessBridge()
            return false
        }
        wasTrackCompletedNaturally = completedNaturally
        await recordCurrentTrackPlayback(trigger: completedNaturally ? "track_completed" : "user_skipped")
        guard contextIsCurrent(context), transport.permitsAudio else { return true }
        let (config, previousPosition) = await MainActor.run { (replayGainSettings.config, state.position) }
        guard contextIsCurrent(context), transport.permitsAudio else { return true }
        // A pause may supersede the awaits above. Leave the native acknowledgment
        // available to resume until we can install the new source in this actor turn.
        guard !systemPlayback.isActive || systemEngine.consumeQueuedTransition() else {
            gaplessResult = .failure
            gaplessFailed = true
            DiagnosticsCenter.shared.report(.gapless)
            return false
        }
        wasTrackCompletedNaturally = false
        listeningSession.beginTrack()
        if pendingStreamAutoMix != nil || gaplessPreparationTask != nil {
            pendingStreamAutoMix = nil
            gaplessPreparationGeneration &+= 1
            gaplessPreparationTask?.cancel()
            gaplessPreparationTask = nil
        }
        await MainActor.run { state.isMixingTracks = false }
        playbackEpoch &+= 1
        let bridgedEpoch = playbackEpoch
        let bridgedContext = playbackContext
        let publication = makePlaybackPublication()

        let nextIndex = expectedNextIndex
        let duration = next.duration
        let isTranscoding = AudioQualityClassifier.isLossyTranscodeStream(nextSource)

        cancelPendingScrobble()
        nowPlaying.cancelLookups()

        nowPlaying.invalidate()
        let previousJellyfinContext = currentSource?.jellyfinPlaybackContext
        if let url = seekBufferURL { try? FileManager.default.removeItem(at: url) }
        seekBufferURL = nil
        let lease = preparedCacheLease
        preparedCacheLease = nil
        await replaceCurrentSource(nextSource)
        if let lease { await cacheService.releasePlayback(url: lease) }
        Task { @MainActor in PlaybackBeatMeter.shared.resetForNewItem() }
        Logger.player.debug("[VISUALIZER] playback_engine=\(self.systemPlayback.isActive ? "AVPlayer" : "AudioStreaming", privacy: .public) source_type=\(nextSource.visualizationSourceType, privacy: .public) transition=gapless")
        streamTimeOffset = 0
        systemPlayback.resetTrackRecovery()
        cancelPendingCacheDownload()
        gaplessBridge.clearPreparedSource()
        gaplessBridge.wasSelected = false
        gaplessBridge.recoveryWasRequested = false
        endOfTrackStallStartedAt = nil
        endOfTrackStallProgress = -1
        lastObservedEngineProgress = 0
        underrunCountForCurrentTrack = 0
        didAdaptQualityForCurrentTrack = false
        seekState = .idle
        seekNeedsCommit = false
        let bridgedSeekable = engineIsSeekable()
        let isAudible = systemPlayback.isActive ? systemEngine.state == .playing : engine.state == .playing
        let position = engineProgress()
        if !systemPlayback.isActive, let streaming = engine as? AudioStreamingPlayerEngine {
            let overlap = streaming.overlappedHeadDuration(for: nextSource.url)
            listeningSession.accumulatedSeconds = overlap
            listeningSession.trackStart = Date().addingTimeInterval(-overlap)
        }
        if isAudible { listeningSession.segmentStart = Date() }

        guard await commitPresentation(bridgedContext, { presented in
            if presented.currentTrack?.id == next.id { presented.trackRestartRevision &+= 1 }
            presented.currentTrack = next
            presented.currentPlaybackTrack = nextSource.playbackSong
            presented.decidedQuality = nil
            presented.currentIndex = nextIndex
            presented.duration = duration
            presented.position = position
            presented.pendingSeekPosition = nil
            presented.isSeekable = bridgedSeekable
            presented.playbackState = isAudible ? .playing : .loading
            presented.isPlaybackAvailable = true
            presented.isDeliveringTranscodedAudio = isTranscoding
            return true
        }) else { return true }
        guard contextIsCurrent(bridgedContext), transport.permitsAudio else { return true }

        await applyReplayGain(track: nextSource.playbackSong ?? next, config: config, context: bridgedContext)
        guard contextIsCurrent(bridgedContext), transport.permitsAudio else { return true }

        let bridgedQueueCount = await MainActor.run { state.queue.count }
        guard contextIsCurrent(bridgedContext), transport.permitsAudio else { return true }
        // Without artwork; the metadata task republishes once its URL is known.
        await nowPlayingService?.publishTrackChange(nowPlaying.snapshot(
            for: next, duration: duration, position: position, rate: isAudible ? 1 : 0,
            queue: (nextIndex, bridgedQueueCount), publication: publication
        ))
        guard contextIsCurrent(bridgedContext), transport.permitsAudio else { return true }

        if let serverID = await MainActor.run(body: { serverService.state.activeServer?.id }),
           contextIsCurrent(bridgedContext) {
            schedulePlaybackAcquisitionRecovery(song: next, serverId: serverID, epoch: bridgedEpoch)
        }
        nextGaplessPreparationAttempt = .distantPast
        // Release the handover/EOF guard now. Artwork, session persistence and recommendations
        // must not prevent the progress loop from prebuffering the following track.
        trackMetadataTask = Task { [weak self] in
            await self?.finishBridgedMetadata(next: next, source: nextSource, epoch: bridgedEpoch,
                                            nextIndex: nextIndex, queueCount: bridgedQueueCount,
                                            previousContext: previousJellyfinContext, previousPosition: previousPosition)
        }
        Logger.player.info("[GAPLESS] bridged to '\(next.title, privacy: .private)'")
        gaplessResult = .success
        return true
    }

    private func finishBridgedMetadata(next: DisplayableSong, source: MediaSource, epoch: UInt64,
                                       nextIndex: Int, queueCount: Int,
                                       previousContext: JellyfinPlaybackContext?, previousPosition: TimeInterval) async {
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        // This task runs after the handover guard is released. Start buffering before
        // artwork, automatic downloads or recommendations can suspend metadata work.
        await ensureGaplessPreparation()
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        if let serverId = await MainActor.run(body: { serverService.state.activeServer?.id }) {
            await scheduleAutomaticDownload(song: source.playbackSong ?? next, serverId: serverId)
            guard epoch == playbackEpoch, !Task.isCancelled else { return }
            scheduleEphemeralCache(song: next, source: source, serverId: serverId)
        }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }

        let resolvedArtwork = await resolveArtworkURL(for: next)
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        let requestHeaders = (try? await serverService.activeCredentials().customHeaders) ?? [:]
        let publication = makePlaybackPublication()
        let (shownPosition, shownState) = await MainActor.run { (state.position, state.playbackState) }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        await nowPlayingService?.update(with: nowPlaying.snapshot(
            for: next, duration: next.duration, position: shownPosition,
            rate: NowPlayingPusher.rate(requested: nil, playbackState: shownState),
            artwork: (resolvedArtwork, requestHeaders),
            queue: (nextIndex, queueCount), publication: publication
        ))
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        if Self.isListeningHistoryEnabled {
            // Now-playing notification only; the real scrobble waits for the listen threshold.
            let playedID = source.playbackSong?.id ?? next.id
            Task { [library = libraryService] in
                await library.scrobble(songId: playedID, submission: false)
            }
        }
        await publishWidgetStatus(recordTrackStart: true)
        await saveSession()
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        preloadNextTrackArtwork()
        await evaluateAutoExtend()
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        if let previousContext {
            await reportJellyfinStopped(previousContext, position: previousPosition)
        }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        if let context = source.jellyfinPlaybackContext {
            await reportJellyfinStarted(context, position: 0)
        }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        let currentTransport = await MainActor.run { (state.position, state.playbackState) }
        guard currentTransport.1 == .playing, epoch == playbackEpoch, !Task.isCancelled else { return }
        await reportOpenSubsonicPlayback(state: .playing, songId: next.id, positionMs: Int(currentTransport.0 * 1000))
    }

    func pauseAtEndOfQueue() async {
        let context = playbackContext
        await recordCurrentTrackPlayback(trigger: "end_of_queue")
        guard contextIsCurrent(context) else { return }
        transport.intent = .pause
        wasTrackCompletedNaturally = false
        listeningSession.clearTiming()

        stopProgressTimer()
        stopPositionSaveTimer()
        stopEngine()
        audioRoute.cancelActivationRetry()
        // Do NOT call setActive(false) here. Deactivating the session — even without
        // .notifyOthersOnDeactivation — can signal other audio apps to resume playback.
        // The session is retained by the running process and released naturally.
        pendingRestoreInfo = nil
        stoppedAtEndOfQueue = true

        Logger.player.info("[PLAYBACK] End of queue (repeat off)")

        guard await commitPresentation(context, { presented in
            presented.playbackState = .paused
            presented.position = presented.duration
            presented.pendingSeekPosition = nil
            return true
        }) else { return }
        await pushPositionSnapshot(rate: 0)
        await saveSession()

        await publishWidgetStatus()
    }
}
