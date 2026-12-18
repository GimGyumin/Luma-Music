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
    // MARK: - Session persistence

    func saveCurrentPosition() async {
        // While not playing, suspension can reset the engine clock; the position
        // on screen is the one to keep.
        let (isPlaying, shown) = await MainActor.run { (state.playbackState == .playing, state.position) }
        let checkpoint = isPlaying ? engineProgress() : shown
        guard checkpoint > 0 else { return }
        await savePositionCheckpoint(checkpoint)
    }

    func handleAppBecameActive() async {
        if nowPlaying.needsArtworkPreload {
            nowPlaying.needsArtworkPreload = false
            preloadNextTrackArtwork()
        }
        await handleAppBecameActiveiOS()
    }

    /// Inactive (Control Center, app switcher peek): do not mark health-check — brief
    /// inactive + buffering used to false-trigger a full engine rebuild and freeze UI.
    func handleAppWillResignActive() async {}

    /// True background only — schedule a progress health-check when returning to foreground.
    func handleAppDidEnterBackground() async {
        let (isPlaying, uiPos, songId) = await MainActor.run {
            (state.playbackState == .playing, state.position, state.currentTrack?.id)
        }
        if isPlaying && !systemPlayback.isActive {
            mayNeedPlaybackHealthCheck = true
            // Prefer UI scrubber + engine — after suspend `engine.progress` may collapse to ~0.
            lastForegroundProgress = max(engineProgress(), uiPos)
            lastForegroundProgressSongId = songId
            await savePositionCheckpoint(lastForegroundProgress)
        }
    }

    func savePositionCheckpoint(_ position: TimeInterval) async {
        guard !isTrackTransitionPending else { return }
        guard PlaybackSessionStore.isCheckpoint(position) else { return }
        if Self.playbackTraceEnabled {
            let track = await MainActor.run { state.currentTrack?.id }
            print("[PB-STATE] checkpoint attempt=\(playbackEpoch) track=\(track ?? "nil") position=\(String(format: "%.2f", position))")
        }
        let publication = makePlaybackPublication()
        let snapshot = await MainActor.run { (state.currentTrack?.id, state.currentIndex, serverService.state.activeServer?.id) }
        guard publication.isCurrent, !isTrackTransitionPending else { return }
        await sessionStore.saveCheckpoint(position, accountID: snapshot.2, trackID: snapshot.0,
                                          queueIndex: snapshot.1, publication: publication)
    }

    func saveSession() async {
        let publication = makePlaybackPublication()
        let (snapshot, accountID) = await MainActor.run {
            (SessionPayload(currentIndex: state.currentIndex, currentPosition: state.position,
                queue: state.queue, currentTrack: state.currentTrack, repeatMode: state.repeatMode,
                originalQueueEndIndex: state.originalQueueEndIndex),
             serverService.state.activeServer?.id)
        }
        if Self.playbackTraceEnabled {
            let uiState = await MainActor.run { state.playbackState }
            print("[PB-STATE] saveSession attempt=\(playbackEpoch) track=\(snapshot.currentTrack?.id ?? "nil") position=\(String(format: "%.2f", snapshot.currentPosition)) state=\(uiState)")
        }
        guard publication.isCurrent else { return }
        await sessionStore.save(snapshot, accountID: accountID, publication: publication)
    }

    /// Used only by the explicit recovery action in Playback settings. The source row is kept.
    func restoreLegacySession() async {
        let publication = makePlaybackPublication()
        let account = await MainActor.run { state.currentTrack == nil ? serverService.state.activeServer?.id : nil }
        guard publication.isCurrent, let account,
              await sessionStore.copyLegacySession(to: account, publication: publication),
              publication.isCurrent else { return }
        transport.intent = .pause
        await restoreSession()
    }

    func restoreSession() async {
        guard stopBarrierCount == 0, transport.intent != .stop,
              await permitsNewTransportCommand() else { return }
        let epoch = playbackEpoch
        let command = transportCommandID
        let expectedServer = await MainActor.run { serverService.state.activeServer?.id }
        // A Siri/App Intent request can begin playback while the deferred cold-start restore
        // is waiting for Home. Never let that old persisted session overwrite live playback.
        guard await MainActor.run(body: { state.currentTrack == nil && state.playbackState == .idle }) else {
            Logger.player.info("[RESTORE] skipped because playback is already active")
            return
        }
        guard let expectedServer,
              let saved = await sessionStore.load(accountID: expectedServer),
              epoch == playbackEpoch, command == transportCommandID, !Task.isCancelled,
              await MainActor.run(body: { serverService.state.activeServer?.id == expectedServer }) else { return }
        guard await MainActor.run(body: { state.currentTrack == nil && state.playbackState == .idle }) else {
            Logger.player.info("[RESTORE] discarded because playback started while loading the session")
            return
        }
        guard saved.queue.indices.contains(saved.currentIndex) else {
            Logger.player.error("Session restore: invalid index \(saved.currentIndex) for queue of \(saved.queue.count) — clearing")
            DiagnosticsCenter.shared.report(.restore)
            // Preserve unreadable/legacy rows for recovery instead of deleting user data.
            return
        }

        let restoredTrack = saved.queue[saved.currentIndex]
        let installed = await commitPresentation(PlaybackContext(command: command, epoch: epoch)) { state in
            guard state.currentTrack == nil, state.playbackState == .idle, !Task.isCancelled,
                  serverService.state.activeServer?.id == expectedServer else { return false }
            let queue = saved.installedQueue(allowsAutoExtend: Self.allowsAutoExtend(
                enabled: state.isAutoExtendEnabled, repeatMode: saved.repeatMode, isLive: false))
            state.queue = queue.songs
            state.currentIndex = saved.currentIndex
            state.originalQueueEndIndex = queue.originalEndIndex
            state.currentTrack = restoredTrack
            state.currentRadio = nil
            state.position = saved.currentPosition
            state.pendingSeekPosition = nil
            state.duration = saved.currentTrackDuration
            state.repeatMode = saved.repeatMode
            state.playbackState = .paused
            return true
        }
        guard installed, epoch == playbackEpoch, command == transportCommandID, !Task.isCancelled else { return }

        if saved.isParkedAtQueueEnd {
            stoppedAtEndOfQueue = true
            Logger.player.info("[RESTORE] session was parked at end of queue")
        }

        await prepareCurrentTrackForRestoration(track: restoredTrack, position: saved.currentPosition,
                                                serverID: expectedServer, epoch: epoch, command: command)
        guard epoch == playbackEpoch, command == transportCommandID, !Task.isCancelled else { return }
        // Establish this process's occurrence token before any checkpoint.
        await saveSession()
        Logger.player.info("Session restored: \(saved.queue.count) tracks, index \(saved.currentIndex), pos=\(saved.currentPosition, format: .fixed(precision: 1))s")
    }

    private func prepareCurrentTrackForRestoration(track: DisplayableSong, position: TimeInterval,
                                                 serverID: UUID?, epoch: UInt64, command: UInt64) async {
        guard let serverId = serverID else {
            Logger.player.warning("Session restore: no active server")
            if epoch == playbackEpoch, command == transportCommandID { isRestoringSession = false }
            return
        }
        guard await restorationIsCurrent(trackID: track.id, serverID: serverId, epoch: epoch, command: command) else { return }
        isRestoringSession = true
        defer {
            if Task.isCancelled, epoch == playbackEpoch, command == transportCommandID { isRestoringSession = false }
        }

        let source: MediaSource
        do {
            source = try await mediaResolver.resolve(songId: track.id, serverId: serverId, song: track)
        } catch {
            guard await restorationIsCurrent(trackID: track.id, serverID: serverId, epoch: epoch, command: command) else { return }
            Logger.player.error("Session restore: failed to resolve media — \(error)")
            DiagnosticsCenter.shared.report(.restore)
            await MainActor.run { state.isPlaybackAvailable = false }
            isRestoringSession = false
            return
        }

        guard await restorationIsCurrent(trackID: track.id, serverID: serverId, epoch: epoch, command: command) else { return }

        stopProgressTimer()
        await replaceCurrentSource(source)
        // `replaceCurrentSource` suspends to retain a cache lease. A deep link, Siri,
        // or the user can start playback during that suspension. Never inject the
        // restored seek into that live attempt; it would pause and jump the new audio.
        guard await restorationIsCurrent(trackID: track.id, serverID: serverId, epoch: epoch, command: command) else {
            isRestoringSession = false
            if Self.playbackTraceEnabled {
                print("[PB-STATE] restore abandoned after source swap track=\(track.id) epoch=\(epoch)")
            }
            return
        }
        pendingRestoreInfo = (seekTime: position, pause: true)
        systemPlayback.isActive = shouldUseSystemPlayer(for: track, source: source)

        let gainConfig = await MainActor.run { replayGainSettings.config }
        guard await restorationIsCurrent(trackID: track.id, serverID: serverId, epoch: epoch, command: command) else { return }
        await applyReplayGain(track: source.playbackSong ?? track, config: gainConfig,
                              context: PlaybackContext(command: command, epoch: epoch))
        guard await restorationIsCurrent(trackID: track.id, serverID: serverId, epoch: epoch, command: command) else { return }
        Logger.player.debug("[RESTORE] ReplayGain applied")

        await MainActor.run { state.isPlaybackAvailable = true; state.currentPlaybackTrack = source.playbackSong }
        Logger.player.info("Session restore: '\(track.title)' queued at \(position, format: .fixed(precision: 1))s")

        let (storedDuration, restoredQueueIndex, restoredQueueCount) = await MainActor.run {
            (state.duration, state.currentIndex, state.queue.count)
        }
        let coverURL = await resolveArtworkURL(for: track)
        let coverHeaders: [String: String]
        do {
            coverHeaders = try await serverService.activeCredentials().customHeaders
        } catch {
            Logger.player.warning("[CREDENTIALS] activeCredentials failed: \(error.logSummary, privacy: .public)")
            coverHeaders = [:]
        }
        guard await restorationIsCurrent(trackID: track.id, serverID: serverId, epoch: epoch, command: command) else { return }
        let publication = makePlaybackPublication()
        nowPlaying.setISRC(track.isrc, forSongID: track.id)
        // Paused until the listener presses play, so the lock screen shows rate 0.
        let restoredInfo = nowPlaying.snapshot(
            for: track, duration: storedDuration, position: position, rate: 0,
            artwork: (coverURL, coverHeaders),
            queue: (restoredQueueIndex, restoredQueueCount), publication: publication
        )
        await nowPlayingService?.update(with: restoredInfo)
        guard await restorationIsCurrent(trackID: track.id, serverID: serverId, epoch: epoch, command: command) else { return }
        Task.detached { [weak self] in
            await self?.resolveAndPublishISRC(for: track)
        }
        // Cold-start restore no longer auto-plays (avoids phantom audio). The `.playing`
        // callback therefore may never arrive until the user taps play — do not discard the
        // seek target on a timer. Only clear the restore *lock* so end-of-track / network
        // handlers are not blocked forever.
        Task {
            try? await Task.sleep(for: .seconds(10))
            guard epoch == playbackEpoch, command == transportCommandID,
                  !Task.isCancelled, isRestoringSession else { return }
            switch pendingRestoreInfo {
            case let pending? where pending.pause:
                // Paused restore: keep the seek for the listener's first play.
                Logger.player.info(
                    "[RESTORE] idle restore settled — retaining seek \(pending.seekTime, format: .fixed(precision: 1))s until play"
                )
            case .some:
                Logger.player.warning("[RESTORE] safety clear — playing callback never arrived")
                pendingRestoreInfo = nil
            case .none:
                break
            }
            isRestoringSession = false
        }
    }

    private func restorationIsCurrent(trackID: String, serverID: UUID, epoch: UInt64, command: UInt64) async -> Bool {
        guard epoch == playbackEpoch, command == transportCommandID, !Task.isCancelled else { return false }
        let intent = transport.intent
        let matches = await MainActor.run {
            state.currentTrack?.id == trackID
                && RestorationAdmissionPolicy.permits(
                    trackMatches: true,
                    playbackState: state.playbackState,
                    intent: intent
                )
                && serverService.state.activeServer?.id == serverID
        }
        return matches && epoch == playbackEpoch && command == transportCommandID && !Task.isCancelled
    }

    func handleNetworkRestored() async {
        guard stopBarrierCount == 0, transport.intent != .stop,
              await permitsNewTransportCommand() else { return }
        if isRestoringSession {
            Logger.player.info("Network restored — session restore in progress")
            return
        }
        let (available, visibleTrack, position, serverID) = await MainActor.run {
            (state.isPlaybackAvailable, state.currentTrack, state.position, serverService.state.activeServer?.id)
        }
        // Only a track whose source could not be prepared earlier needs another attempt.
        guard !available, let visibleTrack else { return }
        Logger.player.info("Network restored — re-preparing '\(visibleTrack.title)'")
        await prepareCurrentTrackForRestoration(track: visibleTrack, position: position,
                                                serverID: serverID, epoch: playbackEpoch, command: transportCommandID)
    }

    // MARK: - Position save timer

    func startPositionSaveTimer() {
        sessionStore.startCheckpoints { [weak self] in
            await self?.savePeriodicPosition()
        }
    }

    private func savePeriodicPosition() async {
        guard !Task.isCancelled, !isRestoringSession, engineIsSeekable() else { return }
        let epoch = playbackEpoch
        let (playingNow, position) = await MainActor.run { (state.playbackState == .playing, state.position) }
        guard epoch == playbackEpoch, !Task.isCancelled, playingNow else { return }
        await savePositionCheckpoint(position)
    }

    func stopPositionSaveTimer() {
        sessionStore.stopCheckpoints()
    }
}
