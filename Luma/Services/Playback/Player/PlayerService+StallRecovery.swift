// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import AVFoundation
import AudioStreaming
import OSLog

extension PlayerService {
    var isWaitingForStreamData: Bool {
        guard let source = currentSource, !source.isLiveStream, !source.isLocal,
              seekState == .idle, !isHandlingEndOfTrack, !gaplessBridge.wasSelected else { return false }
        if !systemPlayback.isActive { return engine.state == .bufferring }
        return systemEngine.isWaitingForMedia
    }

    func cancelStallCandidate() {
        stallAttemptID = nil
        stallCheckpoint = nil
        stallCandidateTask?.cancel()
        stallCandidateTask = nil
        progressStallMonitor = PlaybackStallMonitor()
    }

    func stallStillCurrent(_ id: UUID) -> Bool {
        guard stallAttemptID == id, let checkpoint = stallCheckpoint, !Task.isCancelled else { return false }
        return transport.permitsAudio && !isTrackTransitionPending && isWaitingForStreamData
            && abs(engineProgress() - checkpoint) < 0.05
    }

    func beginStallCandidateIfNeeded(position: Double) {
        guard position >= 0.25, stallAttemptID == nil, isWaitingForStreamData, transport.permitsAudio,
              ProcessInfo.processInfo.systemUptime >= stallRetryAfter else { return }
        recordPlaybackDiagnostic(event: "playback_stalled", source: "progress_monitor", target: position)
        stallFollowsHandover = handoverStallPending
            && secondsSinceHandover.map { $0 < PlaybackConnectivityPolicy.handoverWindow } == true
        handoverStallPending = false
        let id = UUID()
        stallAttemptID = id
        stallCheckpoint = position
        stallRetryAfter = ProcessInfo.processInfo.systemUptime + StreamContinuityPolicy.retryCooldown
        let context = playbackContext
        stallCandidateTask = Task { [weak self] in
            await self?.runStallRecovery(id: id, context: context, position: position)
        }
    }

    private func runStallRecovery(id: UUID, context: PlaybackContext, position: Double) async {
        defer {
            if stallAttemptID == id {
                stallAttemptID = nil
                stallCheckpoint = nil
                stallCandidateTask = nil
            }
        }
        await attemptStallRecovery(id: id, context: context, position: position)
        if stallStillCurrent(id), contextIsCurrent(context),
           await MainActor.run(body: { serverService.state.isOnline && serverService.state.isServerReachable }),
           stallStillCurrent(id) {
            await recoverFromStalledStream(stallID: id)
        }
    }

    /// Final bounded same-recording retry. A changed network setting during a failure
    /// must not turn the retry into an unverified quality replacement.
    func recoverFromStalledStream(stallID: UUID? = nil) async {
        let context = playbackContext
        let position = engineProgress()
        guard let original = currentSource, !original.isLocal, !original.isLiveStream else { return }
        let snapshot = await MainActor.run { (state.currentTrack, serverService.state.activeServer?.id, state.playbackState) }
        guard contextIsCurrent(context), snapshot.2.hasPlaybackIntent,
              let song = snapshot.0, let serverID = snapshot.1 else { return }
        let actual = original.playbackSong ?? song
        do {
            let resolved = try await mediaResolver.resolveOriginal(songId: actual.id, serverId: serverID, song: actual)
            guard contextIsCurrent(context), stallID.map(stallStillCurrent) != false else { return }
            let source = resolved.isLocal ? resolved : original
            await restartAcquiringPlayback(song: song, source: original.playbackSong.map { source.withPlaybackSong($0) } ?? source,
                epoch: context.epoch, reason: "same-quality retry", resumePosition: position, stallID: stallID)
            guard contextIsCurrent(context) else { return }
            scheduleStallRecoveryCompletion(songID: song.id, epoch: context.epoch, position: position)
        } catch {
            guard contextIsCurrent(context), stallID.map(stallStillCurrent) != false else { return }
            if await holdForConnectivity(.classify(error), context: context, position: position) { return }
            guard contextIsCurrent(context) else { return }
            await finishPlaybackFailure(.playbackFailed(.classify(error)), context: context, position: position)
        }
    }

    private func attemptStallRecovery(id: UUID, context: PlaybackContext, position: Double) async {
        guard stallStillCurrent(id), let original = currentSource else { return }
        // Keep the old decoder and its network retries alive. Give same-quality buffering
        // an explicit opportunity before issuing any alternate request.
        if systemPlayback.isActive { systemEngine.resume() }
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard stallStillCurrent(id), contextIsCurrent(context) else { return }
        let info = await MainActor.run {
            let s = serverService.state
            return (state.currentTrack, s.activeServer?.id, s.accountRevision, s.playbackNetworkRevision,
                    streamingSettings.formatForCurrentNetwork(isLimited: s.usesCellularQuality),
                    state.duration, state.playbackState.hasPlaybackIntent)
        }
        guard info.6, let song = info.0, let serverID = info.1, stallStillCurrent(id) else { return }
        let actual = original.playbackSong ?? song
        let local = AudioQualityClassifier.shouldSkipTranscoding(actual)
            ? await downloadService.downloadedOriginalURL(forSongId: actual.id, serverId: serverID)
            : await downloadService.downloadedURL(forSongId: actual.id, serverId: serverID)
        var candidate = local.map { MediaSource.downloaded($0, playbackSong: original.playbackSong) }
        if candidate == nil, !AudioQualityClassifier.shouldSkipTranscoding(actual),
           let url = await cacheService.cachedURL(forSongId: actual.id, serverId: serverID) {
            candidate = .cached(url, playbackSong: original.playbackSong)
        }
        // Throughput measured on the link that was just left says nothing about this one.
        // Reopen the same quality instead of fetching a lower one.
        if candidate == nil, stallFollowsHandover { return }
        var temporary: URL?
        var tier: CacheFormat?
        defer { if let temporary, temporary != recoveryFileURL { try? FileManager.default.removeItem(at: temporary) } }
        if candidate == nil {
            // Unknown delivery bitrate is not evidence that another encoding would be lower.
            let rate = systemPlayback.isActive ? systemEngine.actualBitrateKbps
                : (engine as? AudioStreamingPlayerEngine)?.inputBitrateKbps
            // An unspecified /stream format can silently be a server-default MP3.
            let raw = URLComponents(url: original.url, resolvingAgainstBaseURL: false)?.queryItems?
                .contains { $0.name.lowercased() == "format" && $0.value?.lowercased() == "raw" } == true
            let currentRate = rate ?? (raw ? actual.bitRate : nil)
            // A stall is not proof that the link cannot carry the stream. AVPlayer's access log
            // reports the throughput this item actually received; when that comfortably exceeds the
            // stream's own bit rate the bytes were arriving fine, and the same-quality retry above
            // is the right answer instead of a lasting tier drop. A second stall overrides the
            // average — retrying identical bytes has already been tried.
            if systemPlayback.isActive {
                let observation = await systemEngine.streamObservation()
                guard PlaybackUnderrunEvidence.permitsDowngrade(observation: observation,
                                                                requiredKbps: currentRate) else {
                    Logger.player.info(
                        "[QUALITY] stall without a throughput shortfall — keeping \(info.4.rawValue, privacy: .public) (observed=\(observation?.throughputKbps ?? -1, privacy: .public)kbps stalls=\(observation?.numberOfStalls ?? 0, privacy: .public))"
                    )
                    return
                }
            }
            guard stallStillCurrent(id), let currentRate,
                  let next = StreamContinuityPolicy.fallback(target: info.4, currentKbps: currentRate,
                        protectedMix: AudioQualityClassifier.shouldSkipTranscoding(actual)),
                  let bitrate = next.subsonicMaxBitRate else { return }
            do {
                guard let stream = try await mediaResolver.recoveryStream(song: actual, serverID: serverID, format: next),
                      stallStillCurrent(id) else { return }
                let file = try await VerifiedRecoveryFile.prepare(stream, rate: bitrate, previousRate: currentRate,
                                                                  duration: info.5, position: position)
                temporary = file
                candidate = .downloaded(file, playbackSong: original.playbackSong)
                tier = next
            } catch { return } // The original stream still owns recovery.
        }
        let valid = await MainActor.run {
            let s = serverService.state
            return s.activeServer?.id == serverID && s.accountRevision == info.2 && s.playbackNetworkRevision == info.3
                && streamingSettings.formatForCurrentNetwork(isLimited: s.usesCellularQuality) == info.4
                && state.currentTrack?.id == song.id && state.playbackState.hasPlaybackIntent
        }
        guard valid, stallStillCurrent(id), contextIsCurrent(context), let candidate else { return }
        await restartAcquiringPlayback(song: song, source: candidate, epoch: context.epoch,
                                      reason: "verified stall recovery", resumePosition: position, stallID: id,
                                      ownedRecoveryFile: temporary)
        guard context == playbackContext, currentSource?.url == candidate.url else { return }
        if let tier {
            // Counted so the "quality changes" KPI from the streaming research has a source;
            // the event carries no track or format identifiers.
            recordPlaybackDiagnostic(event: "quality_downshift", source: "verified_stall_recovery", target: position)
            await MainActor.run {
                guard serverService.state.accountRevision == info.2, serverService.state.playbackNetworkRevision == info.3,
                      streamingSettings.formatForCurrentNetwork(isLimited: serverService.state.usesCellularQuality) == info.4
                else { return }
                streamingSettings.adaptiveCeiling = tier
            }
        }
    }
}
