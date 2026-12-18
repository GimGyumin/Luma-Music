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

extension PlayerService {
    func handleSystemEngineEvent(_ event: AVPlayerPlaybackEngine.Event, expectedContext: PlaybackContext? = nil) async {
        guard expectedContext == nil || expectedContext == playbackContext else { return }
        switch event {
        case .itemChanged(let generation): await handleSystemPlayerItemChanged(generation: generation)
        case .ended(let generation, let itemID, let itemTime):
            await handleSystemPlayerDidReachEnd(generation: generation, itemID: itemID, itemTime: itemTime)
        case .failed(let generation, let itemID, let failure):
            guard systemEngine.observedItemID == itemID else { return }
            await handleSystemPlayerFailure(generation: generation, failure: failure)
        case .timeControl(let generation, let status): await handleSystemPlayerTimeControlStatus(status, generation: generation)
        case .seekFailed(let generation, let itemID, let sequence):
            guard generation == systemPlayback.generation, systemEngine.observedItemID == itemID,
                  sequence == systemEngine.seekSequenceNumber, let target = seekState.target else { return }
            await recoverFailedSeek(target: target, failedGeneration: generation)
        case .codec(let generation, let itemID, let codec):
            guard generation == systemPlayback.generation, systemEngine.observedItemID == itemID else { return }
            // Codec describes the decoded bytes, not whether the server transformed them.
            let isTranscoded = currentSource.map(AudioQualityClassifier.isLossyTranscodeStream) ?? false
            let deliveredLossy = ["AAC", "MP3", "Opus", "E-AC-3", "AC-3"].contains(codec)
            let claimsLossless = await MainActor.run {
                guard let song = state.currentPlaybackTrack ?? state.currentTrack else { return false }
                switch AudioQualityClassifier.classify(song) {
                case .lossless, .hiResLossless: return true
                default: return false
                }
            }
            await MainActor.run {
                guard systemEngine.observedItemID == itemID else { return }
                // A cached/downloaded AAC of a lossless catalog entry is not Lossless,
                // even though its URL carries no transcode marker.
                state.isDeliveringTranscodedAudio = isTranscoded || (deliveredLossy && claimsLossless)
            }
            guard systemEngine.observedItemID == itemID else { return }
            inspectedNativeFormat = (itemID, codec)
            await publishDecidedQuality()
        case .stalled(let generation):
            guard generation == systemPlayback.generation, !systemPlayback.recoveredCurrentStall,
                  seekState == .idle, Date() >= systemPlayback.seekSettleDeadline else { return }
            if transport.permitsAudio, isWaitingForStreamData { systemEngine.resume() }
        }
    }

    func handleSystemPlayerItemChanged(generation: UInt64) async {
        guard generation == systemPlayback.generation, systemPlayback.isActive,
              transport.permitsAudio, !hasPendingSelection, !isHandlingEndOfTrack, systemEngine.hasSelectedQueuedItem else { return }
        isHandlingEndOfTrack = true
        defer { isHandlingEndOfTrack = false }
        stopSystemPlayerProgressWatchdog()
        _ = await finalizeGaplessBridge(epoch: playbackEpoch)
        guard generation == systemPlayback.generation else { return }
        startSystemPlayerProgressWatchdog(generation: generation)
    }

    private func handleSystemPlayerFailure(generation: UInt64, failure: PlaybackFailure) async {
        let context = playbackContext
        guard systemPlayback.isActive, generation == systemPlayback.generation else { return }
        let isLive = await MainActor.run { state.isLiveStream }
        guard contextIsCurrent(context), systemPlayback.isActive, generation == systemPlayback.generation else { return }
        if isLive {
            let name = await MainActor.run { state.currentRadio?.name ?? "" }
            await handleLiveStreamFailure(stationName: name, error: nil)
        } else {
            guard failure.kind != .cancelled else { return }
            if await recoverFailedCachedPlayback(context: context) { return }
            guard contextIsCurrent(context) else { return }
            recordPlaybackDiagnostic(event: "stream_request_failed", source: "native_item", error: failure)
            let pendingTarget = seekState.target
            var held = await MainActor.run { state.position }
            held = pendingTarget ?? max(held, engineProgress())
            if await holdForConnectivity(failure, context: context, position: held) { return }
            guard contextIsCurrent(context), generation == systemPlayback.generation else { return }
            if failure.kind == .network || failure.kind == .unknown, let target = seekState.target {
                await recoverFailedSeek(target: target, failedGeneration: generation)
                return
            }
            let epoch = playbackEpoch
            let commandID = transportCommandID
            let snapshot = await MainActor.run {
                (state.currentTrack, state.position, state.playbackState,
                 serverService.state.activeServer?.id)
            }
            guard generation == systemPlayback.generation, epoch == playbackEpoch,
                  commandID == transportCommandID else { return }
            let position = max(snapshot.1, engineProgress())
            // A failed item cannot be resumed. Refresh once, preserving the last audible
            // position; a repeated failure ends with a retryable error instead of looping.
            let decision = PlaybackRecoveryPolicy.decide(failure,
                permitsAudio: transport.permitsAudio && snapshot.2.hasPlaybackIntent,
                attempted: systemPlayback.recoveredCurrentStall,
                canRefresh: currentSource?.isLocal == false || currentSource?.playbackSong != nil,
                canFallBackToOriginal: currentSource?.playbackSong?.id != nil && currentSource?.playbackSong?.id != snapshot.0?.id)
            if decision == .refreshSource, let song = snapshot.0, let serverID = snapshot.3 {
                systemPlayback.recoveredCurrentStall = true
                do {
                    let alternate = currentSource?.playbackSong
                    let actual = alternate ?? song
                    let fresh = try await mediaResolver.resolveOriginal(songId: actual.id, serverId: serverID, song: actual)
                    let source = alternate.map { fresh.withPlaybackSong($0) } ?? fresh
                    guard generation == systemPlayback.generation, epoch == playbackEpoch,
                          commandID == transportCommandID, !Task.isCancelled else { return }
                    await restartAcquiringPlayback(song: song, source: source, epoch: epoch,
                                                   reason: "failed native item")
                    guard epoch == playbackEpoch, commandID == transportCommandID else { return }
                    scheduleStallRecoveryCompletion(songID: song.id, epoch: epoch, position: position)
                    return
                } catch {
                    guard generation == systemPlayback.generation, epoch == playbackEpoch,
                          commandID == transportCommandID, !Task.isCancelled else { return }
                    if await holdForConnectivity(.classify(error), context: context, position: position) { return }
                    guard contextIsCurrent(context) else { return }
                }
            }
            await finishPlaybackFailure(.playbackFailed(failure), context: PlaybackContext(command: commandID, epoch: epoch), position: position)
        }
    }

    private func handleSystemPlayerDidReachEnd(generation: UInt64, itemID: ObjectIdentifier, itemTime: Double?) async {
        let endedContext = playbackContext
        guard systemPlayback.isActive, generation == systemPlayback.generation,
              systemEngine.observedItemID == itemID else { return }
        if let target = seekState.target, !systemEngine.isSeeking, !systemEngine.lastSeekFailed {
            let end = await MainActor.run { (state.duration, state.playbackState.hasPlaybackIntent) }
            guard contextIsCurrent(endedContext), generation == systemPlayback.generation,
                  systemEngine.observedItemID == itemID else { return }
            if end.1, end.0 > 0, target >= end.0 - 1 {
                seekState = .idle
                seekNeedsCommit = false
                systemPlayback.seekSettleDeadline = .distantPast
                seekSettlementTask?.cancel()
                seekSettlementTask = nil
                await MainActor.run {
                    state.position = end.0
                    state.pendingSeekPosition = nil
                }
            }
        }
        if systemEngine.hasQueuedItem {
            let epoch = playbackEpoch
            // End notification can precede AVQueuePlayer's current-item KVO. Give the
            // native handoff time to settle; a queued item alone is not proof of playback.
            for _ in 0..<20 {
                await handleSystemPlayerItemChanged(generation: generation)
                guard systemPlayback.isActive, generation == systemPlayback.generation,
                      epoch == playbackEpoch, systemEngine.observedItemID == itemID else { return }
                if !systemEngine.hasQueuedItem { break }
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            await handleSystemPlayerItemChanged(generation: generation)
            guard !isHandlingEndOfTrack, epoch == playbackEpoch else { return }
            // Preserve an explicit user pause; resume will retain the queued item.
            let next = await MainActor.run {
                let index = GaplessPolicy.nextIndex(current: state.currentIndex, count: state.queue.count, repeatMode: state.repeatMode)
                let id = index.map { state.queue[$0].id }
                return (paused: state.playbackState == .paused, id: id)
            }
            guard !next.paused, generation == systemPlayback.generation, contextIsCurrent(endedContext),
                  !hasPendingSelection, !isHandlingEndOfTrack,
                  systemEngine.observedItemID == itemID, transport.permitsAudio else { return }
            if let id = next.id, gaplessBridge.next?.id == id, gaplessBridge.epoch == epoch,
               let source = gaplessBridge.source,
               systemEngine.advanceToPreparedNext(expectedURL: source.url) {
                await handleSystemPlayerItemChanged(generation: generation)
                return
            }
            Logger.player.warning("[GAPLESS] native handoff did not complete — advancing through the regular queue")
            // play() can reuse the resolved source even when the native item failed to advance.
            systemEngine.cancelQueuedItem()
        }
        let liveStation = await MainActor.run { state.currentRadio?.name }
        guard systemPlayback.isActive, generation == systemPlayback.generation,
              contextIsCurrent(endedContext), systemEngine.observedItemID == itemID else { return }
        if let liveStation {
            await handleLiveStreamFailure(stationName: liveStation, error: nil)
        } else {
            let finished = itemTime.flatMap { $0.isFinite && $0 >= 0 ? streamTimeOffset + $0 : nil }
            await handleEndOfTrack(engineConfirmed: true, expectedContext: endedContext, finishedProgress: finished)
        }
    }

    /// Re-evaluate the forward-buffer target from the access log while audio is healthy.
    ///
    /// `handleSystemPlayerTimeControlStatus` applies the first target when playback starts.
    /// A link that keeps carrying the stream but stops keeping up later is not visible to that
    /// one-shot decision; Media3's load control re-evaluates continuously. This bounded review
    /// (five seconds, +2 s / -5 s hysteresis) does the same without changing the chosen quality.
    func reviewAdaptiveForwardBuffer(snapshot: ProgressTickSnapshot? = nil) async {
        let epoch = playbackEpoch
        guard systemPlayback.isActive, transport.permitsAudio,
              currentSource?.isLiveStream != true,
              seekState == .idle, !isTrackTransitionPending,
              Date() >= systemPlayback.seekSettleDeadline else { return }
        // `streamObservation()` copies the whole AVPlayer access log on the main
        // thread. Sample it at the review's own cadence, not every progress tick.
        let sampleTime = ProcessInfo.processInfo.systemUptime
        guard sampleTime - lastBufferReviewUptime >= PlaybackBufferPolicy.ForwardBufferReview.interval else { return }
        lastBufferReviewUptime = sampleTime
        let isLimited: Bool
        if let tick = currentTickSnapshot(snapshot) {
            // The progress tick already read both values on the main actor.
            guard tick.playbackState == .playing, !Task.isCancelled else { return }
            isLimited = tick.isLimitedNetwork
        } else {
            let playing = await MainActor.run { state.playbackState == .playing }
            guard playing, epoch == playbackEpoch, !Task.isCancelled else { return }
            isLimited = await MainActor.run { serverService.state.isLimitedNetwork }
            guard epoch == playbackEpoch, !Task.isCancelled else { return }
        }
        let observation = await MainActor.run { systemEngine.streamObservation() }
        let current = systemEngine.preferredForwardBufferSeconds
        let target = PlaybackBufferPolicy.adaptiveForwardBuffer(
            isLocal: currentSource?.isLocal == true,
            isLimited: isLimited,
            isWireless: engineCapabilities.wirelessRoute,
            measuredKbps: observation?.throughputKbps,
            requiredKbps: observation?.indicatedBitRateKbps,
            stalls: observation?.numberOfStalls ?? 0
        )
        let now = ProcessInfo.processInfo.systemUptime
        guard forwardBufferReview.shouldApply(
            now: now, current: current, target: target,
            playing: true, transitioning: isTrackTransitionPending, seeking: seekState != .idle
        ) else { return }
        systemEngine.setForwardBuffer(target)
        recordPlaybackDiagnostic(event: "buffer_review", source: "access_log", target: target)
    }

    private func handleSystemPlayerTimeControlStatus(_ rawStatus: Int, generation: UInt64) async {
        guard systemPlayback.isActive, generation == systemPlayback.generation,
              let status = AVPlayer.TimeControlStatus(rawValue: rawStatus),
              systemEngine.timeControlStatus == status else { return }

        switch status {
        case .playing:
            if Self.playbackTraceEnabled {
                print("[PB-TRACE] avplayer playing t=\(Int(Date().timeIntervalSince1970)) buffered=\(String(format: "%.1f", systemEngine.bufferedDuration)) progress=\(String(format: "%.2f", engineProgress()))")
            }
            let limited = await MainActor.run { serverService.state.isLimitedNetwork }
            guard generation == systemPlayback.generation, !isTrackTransitionPending,
                  systemEngine.timeControlStatus == .playing else { return }
            // The access log is the only honest source for "is this link keeping up", and it
            // is free to read. Without a measurement the fixed floor stays in place.
            let observation = await MainActor.run { systemEngine.streamObservation() }
            systemEngine.setForwardBuffer(PlaybackBufferPolicy.adaptiveForwardBuffer(
                isLocal: currentSource?.isLocal == true, isLimited: limited,
                isWireless: engineCapabilities.wirelessRoute,
                measuredKbps: observation?.throughputKbps,
                requiredKbps: observation?.indicatedBitRateKbps,
                stalls: observation?.numberOfStalls ?? 0
            ))
            // A state notification is not proof of output: the watchdog also observes media time.
            startSystemPlayerProgressWatchdog(generation: generation)
            if let requested = systemPlayback.transitionRequestedAt {
                systemPlayback.transitionRequestedAt = nil
                Logger.player.info(
                    "[TRANSITION-TIMING] AVPlayer audio started \(Int(Date().timeIntervalSince(requested) * 1000), privacy: .public)ms after the request"
                )
            }
            let seekable = engineIsSeekable()
            await publishEnginePlaybackConfirmation()
            await MainActor.run {
                state.isPlaybackAvailable = true
                state.isSeekable = seekable
            }
        case .waitingToPlayAtSpecifiedRate:
            if Self.playbackTraceEnabled {
                print("[PB-TRACE] avplayer waiting t=\(Int(Date().timeIntervalSince1970)) buffered=\(String(format: "%.1f", systemEngine.bufferedDuration)) likely=\(systemEngine.isLikelyToKeepUp) progress=\(String(format: "%.2f", engineProgress()))")
            }
            cancelPendingCacheDownload()
            // A waiting notification can precede both EOF and the current-item change.
            // Keep AVQueuePlayer's prepared item. Sustained stall recovery owns teardown.
            // Throttled diagnostics: "no audio at all" from the AVPlayer path is almost always this
            // state, and the buffered amount tells us whether the incoming stream is simply faster than
            // the link (a hi-res lossless original on a slower connection).
            let buffered = systemEngine.bufferedDuration
            let likely = systemEngine.isLikelyToKeepUp
            if Date().timeIntervalSince(systemPlayback.lastWaitingLogAt) >= 2 {
                systemPlayback.lastWaitingLogAt = Date()
                Logger.player.warning(
                    "[AVPLAYER] waiting to play — buffered \(buffered, format: .fixed(precision: 1))s likelyToKeepUp=\(likely, privacy: .public)"
                )
            }
            startSystemPlayerProgressWatchdog(generation: generation)
            await publishEngineWaiting()
        case .paused:
            break
        @unknown default:
            break
        }
    }

    /// Publishes the "an engine is really producing audio" confirmation.
    ///
    /// A fresh track is published as `.loading`, and `.playing` is published only once an engine
    /// has actually started: the transport must never show its pause/stop control for a stream
    /// that has not produced a sample yet (see `PlaybackState.controlAppearance`). Three
    /// independent confirmations call this — AVPlayer's time-control status, AudioStreaming's
    /// state callback, and measured engine progress in the progress ticker.
    ///
    /// Promotes pending audio phases only. A user pause while the stream was still opening has
    /// already written `.paused`, and a session restore that is about to pause itself must not
    /// flash the pause control on its way there.
    func publishEnginePlaybackConfirmation(settledPosition: TimeInterval? = nil, confirmsPlayback: Bool = true) async {
        if transport.intent == .pause, confirmsPlayback, activeEngine.state == .playing {
            // A late resume can reach the engine before its callback reaches the actor.
            // Reassert the held transport only if the active engine actually resumed.
            pauseEngine()
            return
        }
        // A pre-seek .playing callback is not proof that the requested clock has landed.
        // The settlement monitor promotes playback after confirming the latest target.
        guard seekState == .idle, transport.permitsAudio, !isTrackTransitionPending else { return }
        // A seek or buffered clock jump while waiting is not audible playback.
        let confirmsPlayback = confirmsPlayback && activeEngine.state == .playing
        let context = playbackContext
        let restoringIntoPause = pendingRestoreInfo?.pause == true
        let confirmed = await commitPresentation(context) { state in
            guard !Task.isCancelled else { return false }
            if let settledPosition {
                state.position = min(settledPosition, state.duration)
                state.pendingSeekPosition = nil
            } else if state.pendingSeekPosition != nil {
                return false
            }
            guard confirmsPlayback else { return false }
            guard let promoted = state.playbackState.confirmingPlayback(
                restoringIntoPause: restoringIntoPause
            ) else { return false }
            state.playbackState = promoted
            Logger.player.debug("[PLAYER] engine confirmed playback — publishing .playing")
            return true
        }
        guard confirmed, context == playbackContext, transport.permitsAudio else { return }
        if Self.playbackTraceEnabled {
            let requestElapsed = playbackRequestStartedAt.map { Date().timeIntervalSince($0) } ?? -1
            let engineElapsed = engineInstalledAt.map { Date().timeIntervalSince($0) } ?? -1
            print("[PB-TRACE] first-audio epoch=\(playbackEpoch) requestToAudio=\(String(format: "%.2f", requestElapsed))s engineToAudio=\(String(format: "%.2f", engineElapsed))s native=\(systemPlayback.isActive) position=\(String(format: "%.2f", engineProgress()))")
        }
        telemetry.markConfirmed()
        DiagnosticsCenter.shared.updateContext(.playbackMode,
            value: systemPlayback.isActive ? .native : .audioStreaming)
        RuntimeDiagnostics.mark(.playbackReady)
        Logger.player.notice("[PLAYBACK] run=\(RuntimeDiagnostics.sessionID, privacy: .public) event=confirmed epoch=\(self.playbackEpoch, privacy: .public) engine=\(self.systemPlayback.isActive ? "AVPlayer" : "AudioStreaming", privacy: .public) position_s=\(self.engineProgress(), format: .fixed(precision: 2), privacy: .public)")
        // Buffer acquisition is not audible time: start the ramp only after confirmation.
        if listeningSession.segmentStart == nil { listeningSession.segmentStart = Date() }
        await publishDecidedQuality()
        guard context == playbackContext else { return }
        await pushPositionSnapshot()
        guard context == playbackContext else { return }
        await publishWidgetStatus()
        guard context == playbackContext else { return }
        await ensureGaplessPreparation()
    }

    func publishEngineWaiting() async {
        guard transport.permitsAudio else { return }
        let context = playbackContext
        let epoch = playbackEpoch
        let buffered = systemPlayback.isActive ? systemEngine.bufferedDuration : -1
        let waiting = await commitPresentation(context) { state in
            guard let pending = state.playbackState.waitingForAudio() else { return false }
            if state.playbackState == .playing {
                Logger.player.notice("[PLAYBACK] run=\(RuntimeDiagnostics.sessionID, privacy: .public) event=waiting epoch=\(epoch, privacy: .public) position_s=\(state.position, format: .fixed(precision: 2), privacy: .public) avplayer_buffered_s=\(buffered, format: .fixed(precision: 2), privacy: .public)")
            }
            state.playbackState = pending
            return true
        }
        guard waiting, context == playbackContext else { return }
        listeningSession.endSegment()
        await pushPositionSnapshot(rate: 0)
        guard context == playbackContext else { return }
        await publishWidgetStatus()
    }

    /// Reopening a current track is recovery, even when the reason is an output-route change.
    func publishEngineRecovery() async -> Bool {
        guard transport.permitsAudio else { return false }
        let context = playbackContext
        let recovering = await commitPresentation(context) { state in
            guard state.playbackState.hasPlaybackIntent else { return false }
            state.playbackState = state.playbackState.resuming(reopensSource: true, position: state.position)
            return true
        }
        guard recovering, contextIsCurrent(context) else { return false }
        listeningSession.endSegment()
        return true
    }
}
