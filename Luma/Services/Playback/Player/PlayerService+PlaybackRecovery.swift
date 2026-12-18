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
    nonisolated static func isPrematureTranscodeEnd(duration: Double, offset: Double, position: Double) -> Bool {
        duration.isFinite && offset.isFinite && position.isFinite
            && duration - offset > 30 && position >= offset && position - offset < 3
    }

    func recoverUnexpectedStreamReset(position: Double) async {
        let epoch = playbackEpoch
        let commandID = transportCommandID
        let request = seekRequestGeneration
        guard let source = currentSource else { return }
        let snapshot = await MainActor.run { (state.currentTrack, state.playbackState) }
        guard epoch == playbackEpoch, commandID == transportCommandID, request == seekRequestGeneration,
              snapshot.1.hasPlaybackIntent, let song = snapshot.0 else { return }
        if systemPlayback.recoveredCurrentStall {
            await finishPlaybackFailure(.timeout, context: playbackContext, position: position)
            return
        }
        systemPlayback.recoveredCurrentStall = true
        await restartAcquiringPlayback(song: song, source: source, epoch: epoch,
                                       reason: "unexpected stream end or clock reset", resumePosition: position)
        guard epoch == playbackEpoch, commandID == transportCommandID else { return }
        scheduleStallRecoveryCompletion(songID: song.id, epoch: epoch, position: position)
    }

    /// A source that cannot resume by byte range must fail before feeding duplicate bytes.
    /// Reopen once through the native seek-before-play path, retaining the audible checkpoint.
    func recoverRemoteAudioFailure(_ failure: PlaybackFailure, context: PlaybackContext) async -> Bool {
        guard contextIsCurrent(context), !systemPlayback.isActive else { return false }
        recordPlaybackDiagnostic(event: "stream_request_failed", source: "audio_streaming", error: failure)
        let held = max(await MainActor.run { state.position }, engineProgress(), lastObservedEngineProgress)
        if await holdForConnectivity(failure, context: context, position: held) { return true }
        guard contextIsCurrent(context), !systemPlayback.isActive,
              PlaybackRecoveryPolicy.decide(failure, permitsAudio: transport.permitsAudio,
                attempted: systemPlayback.recoveredCurrentStall,
                canRefresh: currentSource?.isLocal == false && currentSource?.isLiveStream == false) == .refreshSource
        else { return false }
        let reconnect = telemetry.beginReconnect()
        var reconnectResult = DiagnosticsResult.success
        defer { reconnect?.finish(reconnectResult) }
        let seekRequest = seekRequestGeneration
        let snapshot = await MainActor.run { (state.currentTrack, state.position, serverService.state.activeServer?.id) }
        guard contextIsCurrent(context), seekRequest == seekRequestGeneration,
              let song = snapshot.0, let serverID = snapshot.2 else { return true }
        let position = max(snapshot.1, engineProgress(), lastObservedEngineProgress)
        systemPlayback.recoveredCurrentStall = true
        recordPlaybackDiagnostic(event: "recovery", source: "remote_continuity", target: position, error: failure)
        do {
            let alternate = currentSource?.playbackSong
            let actual = alternate ?? song
            let fresh = try await mediaResolver.resolveOriginal(songId: actual.id, serverId: serverID, song: actual)
            let source = alternate.map { fresh.withPlaybackSong($0) } ?? fresh
            guard contextIsCurrent(context), seekRequest == seekRequestGeneration, !Task.isCancelled,
                  transport.permitsAudio else { return true }
            await restartAcquiringPlayback(song: song, source: source, epoch: context.epoch,
                reason: "remote byte continuity failed", resumePosition: position)
            guard contextIsCurrent(context) else { return true }
            scheduleStallRecoveryCompletion(songID: song.id, epoch: context.epoch, position: position)
        } catch {
            reconnectResult = .failure
            guard contextIsCurrent(context), seekRequest == seekRequestGeneration else { return true }
            if await holdForConnectivity(.classify(error), context: context, position: position) { return true }
            guard contextIsCurrent(context) else { return true }
            DiagnosticsCenter.shared.report(.streamRecovery)
            await finishPlaybackFailure(.playbackFailed(.classify(error)), context: context, position: position)
        }
        return true
    }

    func scheduleStallRecoveryCompletion(songID: String, epoch: UInt64, position: Double) {
        let context = playbackContext
        playbackAcquisitionTask?.cancel()
        playbackAcquisitionTask = Task { [weak self] in
            guard let self else { return }
            for _ in 0..<30 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard await self.contextIsCurrent(context) else { return }
                let snapshot = await MainActor.run { (self.state.currentTrack?.id, self.state.playbackState) }
                guard await self.contextIsCurrent(context), snapshot.0 == songID,
                      snapshot.1.hasPlaybackIntent else { return }
                if await self.engineProgress() > position + 0.25 { return }
            }
            guard await self.contextIsCurrent(context) else { return }
            await self.failPlaybackAcquisition(songID: songID, epoch: epoch)
        }
    }

    /// A finite stream must not remain in acquisition forever. First prefer a completed download
    /// or cache entry; if neither exists after the initial window, refresh the source once. The
    /// epoch and track id fence every suspension so a late recovery cannot replace a newer song.
    func schedulePlaybackAcquisitionRecovery(song: DisplayableSong, serverId: UUID, epoch: UInt64) {
        guard epoch == playbackEpoch else { return }
        let context = playbackContext
        if currentSource?.isLocal == true {
            scheduleStallRecoveryCompletion(songID: song.id, epoch: epoch, position: engineProgress())
            return
        }
        playbackAcquisitionTask?.cancel()
        playbackAcquisitionTask = Task { [weak self] in
            guard let self else { return }
            let deadline = await self.makePlaybackStartWatchdog(context: context, songID: song.id)
            defer { deadline.cancel() }
            // Real-device logs show large lossless originals legitimately taking 8–14 seconds
            // to open. Poll for a finished local file during that window, but do not create a
            // second remote request until 15 seconds have elapsed.
            for _ in 0..<5 {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard await self.isPlaybackStillAcquiring(songID: song.id, epoch: epoch) else { return }
                if await self.recoverAcquiringPlaybackFromLocalMedia(
                    song: song,
                    serverId: serverId,
                    expectedEpoch: epoch,
                    reason: "local media became available while opening stream"
                ) {
                    await self.scheduleStallRecoveryCompletion(songID: song.id, epoch: epoch, position: 0)
                    return
                }
            }

            do {
                let refreshed = try await self.mediaResolver.resolve(
                    songId: song.id,
                    serverId: serverId,
                    song: song
                )
                guard await self.isPlaybackStillAcquiring(songID: song.id, epoch: epoch) else { return }
                await self.restartAcquiringPlayback(
                    song: song,
                    source: refreshed,
                    epoch: epoch,
                    reason: "refreshed stalled source"
                )
            } catch {
                guard await self.isPlaybackStillAcquiring(songID: song.id, epoch: epoch) else { return }
                Logger.player.error("[ACQUIRE] source refresh failed for '\(song.id, privacy: .public)': \(error.logSummary, privacy: .public)")
            }

            // Give the single refreshed request a generous window, while continuing to notice a
            // download that finishes in parallel. End with an actionable timeout instead of an
            // endless loading state.
            for _ in 0..<10 {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard await self.isPlaybackStillAcquiring(songID: song.id, epoch: epoch) else { return }
                if await self.recoverAcquiringPlaybackFromLocalMedia(
                    song: song,
                    serverId: serverId,
                    expectedEpoch: epoch,
                    reason: "download completed during retry"
                ) {
                    await self.scheduleStallRecoveryCompletion(songID: song.id, epoch: epoch, position: 0)
                    return
                }
            }
            guard await self.isPlaybackStillAcquiring(songID: song.id, epoch: epoch) else { return }
            await self.failPlaybackAcquisition(songID: song.id, epoch: epoch)
        }
    }

    /// Independent of source resolution: a hung refresh must not hold the startup
    /// deadline hostage. Late work is fenced by the transport command and cancellation.
    func makePlaybackStartWatchdog(context: PlaybackContext, songID: String,
                                   timeout: Duration = .seconds(45)) -> Task<Void, Never> {
        Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            await self?.expirePlaybackStart(context: context, songID: songID)
        }
    }

    private func expirePlaybackStart(context: PlaybackContext, songID: String) async {
        guard contextIsCurrent(context), transport.permitsAudio, currentSource?.isLiveStream != true else { return }
        let snapshot = await MainActor.run { (state.currentTrack?.id, state.playbackState) }
        guard contextIsCurrent(context), snapshot.0 == songID, snapshot.1.hasPlaybackIntent,
              engineProgress() < 0.25 else { return }
        if await recoverFailedCachedPlayback(context: context) { return }
        guard contextIsCurrent(context) else { return }
        Logger.player.error("[ACQUIRE] no media progress before startup deadline")
        await finishPlaybackFailure(.timeout, context: context, position: 0)
    }

    /// Pure gate used by recovery and tests. A transition may report `.playing` to preserve the
    /// transport appearance, so a non-advancing clock is also treated as acquisition.
    nonisolated static func shouldRecoverAcquiringPlayback(
        trackMatches: Bool,
        playbackState: PlaybackState,
        engineProgress: TimeInterval,
        sourceIsLocal: Bool,
        transitionPending: Bool
    ) -> Bool {
        guard trackMatches, !sourceIsLocal, !transitionPending else { return false }
        // Engine callbacks can report playing then waiting before the first sample.
        // All pending playback phases must remain covered while the clock is at zero.
        guard engineProgress.isFinite, engineProgress >= 0, engineProgress < 0.25 else { return false }
        return playbackState.hasPlaybackIntent
    }

    nonisolated enum LocalPlaybackRecoveryPhase: Sendable { case acquiring, stalled }

    nonisolated static func shouldRecoverFromLocalMedia(
        phase: LocalPlaybackRecoveryPhase, trackMatches: Bool, playbackState: PlaybackState,
        engineProgress: TimeInterval, sourceIsLocal: Bool, transitionPending: Bool
    ) -> Bool {
        switch phase {
        case .acquiring:
            return shouldRecoverAcquiringPlayback(trackMatches: trackMatches, playbackState: playbackState,
                engineProgress: engineProgress, sourceIsLocal: sourceIsLocal, transitionPending: transitionPending)
        case .stalled:
            return trackMatches && !sourceIsLocal && !transitionPending
                && engineProgress.isFinite && engineProgress >= 0.25 && playbackState.hasPlaybackIntent
        }
    }

    private func isPlaybackStillAcquiring(songID: String, epoch: UInt64) async -> Bool {
        guard epoch == playbackEpoch, let source = currentSource else { return false }
        let snapshot = await MainActor.run { (state.currentTrack?.id, state.playbackState) }
        guard epoch == playbackEpoch, !Task.isCancelled else { return false }
        return Self.shouldRecoverAcquiringPlayback(
            trackMatches: snapshot.0 == songID,
            playbackState: snapshot.1,
            engineProgress: engineProgress(),
            sourceIsLocal: source.isLocal,
            transitionPending: isTrackTransitionPending
        )
    }

    @discardableResult
    func recoverAcquiringPlaybackFromLocalMedia(
        song: DisplayableSong,
        serverId: UUID,
        expectedEpoch: UInt64?,
        reason: String,
        phase: LocalPlaybackRecoveryPhase = .acquiring
    ) async -> Bool {
        let epoch = expectedEpoch ?? playbackEpoch
        let command = transportCommandID
        let generation = systemPlayback.generation
        guard epoch == playbackEpoch, !Task.isCancelled else { return false }
        let localSource: MediaSource?
        let actualSong = currentSource?.playbackSong
        let selectedID = actualSong?.id ?? song.id
        let selectedURL = actualSong.map(AtmosVariantCatalogue.isAtmos) == true
            ? await downloadService.downloadedOriginalURL(forSongId: selectedID, serverId: serverId)
            : await downloadService.downloadedURL(forSongId: selectedID, serverId: serverId)
        if let url = selectedURL {
            localSource = .downloaded(url, playbackSong: actualSong)
        } else if actualSong == nil, !AtmosVariantCatalogue.isAtmos(song),
                  let url = await cacheService.cachedURL(forSongId: song.id, serverId: serverId) {
            localSource = .cached(url)
        } else {
            localSource = nil
        }
        guard let localSource else { return false }
        guard epoch == playbackEpoch, !Task.isCancelled else { return false }

        let snapshot = await MainActor.run { (state.currentTrack?.id, state.playbackState) }
        guard epoch == playbackEpoch, command == transportCommandID,
              generation == systemPlayback.generation, !Task.isCancelled, let activeSource = currentSource,
              Self.shouldRecoverFromLocalMedia(
                phase: phase,
                trackMatches: snapshot.0 == song.id,
                playbackState: snapshot.1,
                engineProgress: engineProgress(),
                sourceIsLocal: activeSource.isLocal,
                transitionPending: isTrackTransitionPending
              ) else { return false }

        Logger.player.warning("[ACQUIRE] \(reason, privacy: .public) — switching '\(song.id, privacy: .public)' to local media")
        await restartAcquiringPlayback(
            song: song,
            source: localSource,
            epoch: epoch,
            reason: reason
        )
        return true
    }

    func restartAcquiringPlayback(
        song: DisplayableSong,
        source: MediaSource,
        epoch: UInt64,
        reason: String,
        resumePosition: TimeInterval? = nil,
        stallID: UUID? = nil,
        ownedRecoveryFile: URL? = nil
    ) async {
        guard epoch == playbackEpoch, transport.permitsAudio else { return }
        let commandID = transportCommandID
        let seekRequest = seekRequestGeneration
        let snapshot = await MainActor.run { (state.currentTrack?.id, state.position) }
        guard epoch == playbackEpoch, commandID == transportCommandID,
              seekRequest == seekRequestGeneration,
              !Task.isCancelled, transport.permitsAudio, snapshot.0 == song.id else { return }
        let resumeAt = max(snapshot.1, engineProgress(), resumePosition ?? 0)
        if let stallID, !stallStillCurrent(stallID) { return }
        let source = resumeAt > 0 ? await positionable(source, at: resumeAt) : source
        guard epoch == playbackEpoch, commandID == transportCommandID, seekRequest == seekRequestGeneration,
              !Task.isCancelled else { return }
        let useSystemPlayer = shouldUseSystemPlayer(for: song, source: source)
            || (resumeAt > 0 && !source.supportsTranscodeOffset)

        isTrackTransitionPending = true
        stopProgressTimer()
        cancelGaplessBridge()
        cancelPendingCacheDownload()
        stopEngine()
        guard epoch == playbackEpoch else {
            isTrackTransitionPending = false
            return
        }
        if let ownedRecoveryFile { recoveryFileURL = ownedRecoveryFile }
        await replaceCurrentSource(source)
        guard epoch == playbackEpoch, commandID == transportCommandID, seekRequest == seekRequestGeneration else { return }
        listeningSession.endSegment()
        pendingRestoreInfo = (useSystemPlayer || source.supportsTranscodeOffset)
            ? (seekTime: resumeAt, pause: false) : nil
        // A restored AVPlayer item can report zero until its seek lands. Keep that
        // temporary clock out of the scrubber and end-of-track wrap detection.
        seekState = resumeAt > 0
            ? .settling(target: resumeAt, deadline: Date().addingTimeInterval(positionStartAllowance)) : .idle
        lastObservedEngineProgress = resumeAt
        systemPlayback.recoveredCurrentStall = true
        guard await commitPresentation(PlaybackContext(command: commandID, epoch: epoch), { state in
            state.position = resumeAt
            state.playbackState = resumeAt > 0 ? .recovering : .loading
            state.isDeliveringTranscodedAudio = AudioQualityClassifier.isLossyTranscodeStream(source)
            state.currentPlaybackTrack = source.playbackSong
            return true
        }) else { return }
        // stopProgressTimer can cancel the task that detected this reset. New transport
        // commands/epochs still win, but that intentional cancellation must not strand recovery.
        guard epoch == playbackEpoch, commandID == transportCommandID else { return }
        let replayGainConfig = await MainActor.run { replayGainSettings.config }
        guard epoch == playbackEpoch, commandID == transportCommandID else { return }
        await applyReplayGain(track: source.playbackSong ?? song, config: replayGainConfig,
                              context: PlaybackContext(command: commandID, epoch: epoch))
        guard epoch == playbackEpoch, commandID == transportCommandID else { return }
        isTrackTransitionPending = false
        systemPlayback.transitionRequestedAt = Date()
        Logger.player.info("[ACQUIRE] restarting '\(song.id, privacy: .public)' from \(resumeAt, format: .fixed(precision: 1))s — \(reason, privacy: .public)")
        startEnginePlayback(
            url: source.url,
            headers: source.customHeaders,
            useSystemPlayer: useSystemPlayer,
            preferredSampleRate: AudioQualityClassifier.nativePlaybackSampleRate(
                for: source.playbackSong ?? song,
                source: source
            ),
            requiresFullTimeline: resumeAt > 0
        )
        if resumeAt > 0 { scheduleSeekSettlement(target: resumeAt, epoch: epoch, request: seekRequest) }
        startProgressTimer()
    }

    private func failPlaybackAcquisition(songID: String, epoch: UInt64) async {
        guard epoch == playbackEpoch else { return }
        let context = playbackContext
        let snapshot = await MainActor.run { (state.currentTrack?.id, state.position) }
        guard contextIsCurrent(context), snapshot.0 == songID else { return }
        if await recoverFailedCachedPlayback(context: context) { return }
        guard contextIsCurrent(context) else { return }
        Logger.player.error("[ACQUIRE] playback timed out for '\(songID, privacy: .public)'")
        await finishPlaybackFailure(.timeout, context: playbackContext, position: snapshot.1)
    }

    /// Evict only a failed transient entry, then resolve once without selecting it again.
    /// Downloads remain pinned. Context checks prevent a late failure replacing a newer song.
    func recoverFailedCachedPlayback(context: PlaybackContext) async -> Bool {
        guard contextIsCurrent(context), transport.terminalContext != context,
              let failedSource = currentSource, case .cached = failedSource else { return false }
        let actualTrack = failedSource.playbackSong
        let snapshot = await MainActor.run { (state.currentTrack, serverService.state.activeServer?.id,
                                              state.playbackState.hasPlaybackIntent, state.position) }
        guard contextIsCurrent(context), snapshot.2, let song = snapshot.0, let server = snapshot.1 else { return false }
        // The failed source still owns the playback lease, and the cache's removal guard
        // refuses to touch a leased file. Detach it first; otherwise eviction is a no-op
        // and the resolver hands the same unplayable payload straight back (the
        // "invalid cached audio" loop).
        await replaceCurrentSource(nil)
        guard contextIsCurrent(context) else { return true }
        await cacheService.invalidate(songId: actualTrack?.id ?? song.id, serverId: server, matching: failedSource.url)
        guard contextIsCurrent(context) else { return true }
        guard !systemPlayback.recoveredCurrentStall else { return false }
        systemPlayback.recoveredCurrentStall = true
        Logger.player.notice("[LOCAL-AUDIO] cached playback failed; evicted entry and resolving replacement")
        let deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            await self?.expireCachedRecovery(context: context, songID: song.id, position: snapshot.3)
        }
        defer { deadline.cancel() }
        do {
            let source = try await mediaResolver.resolve(songId: song.id, serverId: server, song: song)
            guard contextIsCurrent(context), transport.terminalContext != context else { return true }
            await restartAcquiringPlayback(song: song, source: source, epoch: context.epoch,
                                           reason: "invalid cached audio", resumePosition: snapshot.3)
            guard contextIsCurrent(context) else { return true }
            scheduleStallRecoveryCompletion(songID: song.id, epoch: context.epoch, position: snapshot.3)
        } catch {
            guard contextIsCurrent(context) else { return true }
            await finishPlaybackFailure(.playbackFailed(.classify(error)), context: context, position: snapshot.3)
        }
        return true
    }

    private func expireCachedRecovery(context: PlaybackContext, songID: String, position: Double) async {
        guard contextIsCurrent(context), case .cached = currentSource else { return }
        let snapshot = await MainActor.run { (state.currentTrack?.id, state.playbackState.hasPlaybackIntent) }
        guard contextIsCurrent(context), snapshot.0 == songID, snapshot.1 else { return }
        await finishPlaybackFailure(.timeout, context: context, position: position)
    }
}
