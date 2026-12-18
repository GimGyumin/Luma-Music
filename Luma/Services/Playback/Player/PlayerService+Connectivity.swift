// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import OSLog
import UIKit

// Actor-isolated implementation; PlayerService remains the single playback owner.
extension PlayerService {
    var secondsSinceHandover: TimeInterval? {
        networkHandoverAt.map { ProcessInfo.processInfo.systemUptime - $0 }
    }

    /// Records a path change. A new link earns one more recovery attempt and clears the stall
    /// cooldown that belonged to the old one. Nothing is reopened here.
    func noteNetworkPathChange(from old: PlaybackNetworkPath?, to new: PlaybackNetworkPath) {
        guard old != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        networkChangedAt = now
        guard PlaybackConnectivityPolicy.isHandover(from: old, to: new) else { return }
        networkHandoverAt = now
        handoverStallPending = true
        stallRetryAfter = 0
        systemPlayback.recoveredCurrentStall = false
        recordPlaybackDiagnostic(event: "network_interface_changed", source: "path")
    }

    /// Releases a failed request but keeps the song, queue and position until the server can be
    /// used again. Returns false when the failure should be handled the ordinary way.
    func holdForConnectivity(_ failure: PlaybackFailure, context: PlaybackContext,
                             position: TimeInterval) async -> Bool {
        if connectivityHold == context { return true } // Engines can report one failure twice.
        guard contextIsCurrent(context), transport.permitsAudio, transport.terminalContext != context,
              let source = currentSource, !source.isLocal, !source.isLiveStream else { return false }
        let snapshot = await MainActor.run {
            (serverService.state.canUseServer, state.currentTrack, serverService.state.activeServer?.id,
             state.playbackState.hasPlaybackIntent)
        }
        if connectivityHold == context { return true }
        // A handover buys one reopen. If that also fails on a usable server, report it.
        guard contextIsCurrent(context), snapshot.3, let song = snapshot.1, let serverID = snapshot.2,
              PlaybackConnectivityPolicy.canWaitOut(failure, serverUsable: snapshot.0,
                  sinceHandover: systemPlayback.recoveredCurrentStall ? nil : secondsSinceHandover) else { return false }
        connectivityHold = context
        recordPlaybackDiagnostic(event: "waiting_for_network", source: "connectivity",
                                 target: position, error: failure)
        stopProgressTimer()
        playbackAcquisitionTask?.cancel()
        playbackAcquisitionTask = nil
        cancelStallCandidate()
        cancelPendingCacheDownload()
        cancelGaplessBridge()
        stopEngine()
        listeningSession.endSegment()
        seekState = .idle
        seekNeedsCommit = false
        // An explicit pause and play while waiting reopens here, not at the start.
        pendingRestoreInfo = (seekTime: position, pause: false)
        _ = await commitPresentation(context) { state in
            state.position = position
            state.pendingSeekPosition = nil
            state.playbackState = state.playbackState.resuming(reopensSource: true, position: position)
            return true
        }
        guard contextIsCurrent(context) else { return true }
        await pushPositionSnapshot(rate: 0)
        guard contextIsCurrent(context) else { return true }
        connectivityTask?.cancel()
        connectivityTask = Task { [weak self] in
            await self?.reconnect(song: song, serverID: serverID, source: source,
                                  failure: failure, context: context, position: position)
        }
        return true
    }

    private func reconnect(song: DisplayableSong, serverID: UUID, source: MediaSource,
                           failure: PlaybackFailure, context: PlaybackContext,
                           position: TimeInterval) async {
        // No audio is playing while waiting, so ask for time to finish a short outage.
        let assertion = await MainActor.run { ReconnectAssertion() }
        defer { Task { @MainActor in assertion.end() } }
        defer { if connectivityHold == context { connectivityHold = nil } }
        let deadline = ProcessInfo.processInfo.systemUptime + PlaybackConnectivityPolicy.reconnectLimit
        var attempts = 0
        while contextIsCurrent(context), !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline,
              attempts < PlaybackConnectivityPolicy.retryDelays.count {
            guard await MainActor.run(body: { serverService.state.canUseServer }) else {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                continue
            }
            do { try await Task.sleep(for: .seconds(PlaybackConnectivityPolicy.retryDelays[attempts])) } catch { return }
            attempts += 1
            guard contextIsCurrent(context), transport.permitsAudio else { return }
            recordPlaybackDiagnostic(event: "stream_retry_started", source: "connectivity", target: position)
            do {
                // Only a different recording (an Atmos variant) is carried over; quality
                // follows the setting for the network now in use.
                let variant = source.playbackSong.flatMap { $0.id == song.id ? nil : $0 }
                let actual = variant ?? song
                let fresh = try await mediaResolver.resolveOriginal(songId: actual.id, serverId: serverID,
                                                                    song: source.playbackSong ?? song)
                guard contextIsCurrent(context), !Task.isCancelled, transport.permitsAudio else { return }
                connectivityHold = nil
                await restartAcquiringPlayback(song: song, source: variant.map { fresh.withPlaybackSong($0) } ?? fresh,
                                               epoch: context.epoch, reason: "network returned", resumePosition: position)
                guard contextIsCurrent(context) else { return }
                recordPlaybackDiagnostic(event: "stream_retry_succeeded", source: "connectivity", target: position)
                scheduleStallRecoveryCompletion(songID: song.id, epoch: context.epoch, position: position)
                return
            } catch {
                guard contextIsCurrent(context), !Task.isCancelled else { return }
                recordPlaybackDiagnostic(event: "stream_retry_failed", source: "connectivity",
                                         target: position, error: PlaybackFailure.classify(error))
            }
        }
        guard contextIsCurrent(context), !Task.isCancelled else { return }
        connectivityHold = nil
        await finishPlaybackFailure(.playbackFailed(failure), context: context, position: position)
    }

    /// A song change that lands in the gap between two networks waits briefly for the new one.
    /// Returns nil when the error should be reported as before.
    func resolveAfterNetworkGap(_ error: Error, song: DisplayableSong, serverId: UUID,
                                epoch: UInt64) async -> MediaSource? {
        let usable = await MainActor.run { serverService.state.canUseServer }
        let recentChange = networkChangedAt.map {
            ProcessInfo.processInfo.systemUptime - $0 < PlaybackConnectivityPolicy.songChangeGapWindow
        } == true
        guard epoch == playbackEpoch, !Task.isCancelled, transport.permitsAudio,
              recentChange || (wasTrackCompletedNaturally && !usable),
              PlaybackConnectivityPolicy.isConnectionFailure(PlaybackFailure.classify(error),
                                                             serverUsable: usable) else { return nil }
        recordPlaybackDiagnostic(event: "waiting_for_network", source: "song_change")
        let deadline = ProcessInfo.processInfo.systemUptime + PlaybackConnectivityPolicy.songChangeWaitLimit
        repeat {
            do { try await Task.sleep(for: .seconds(1)) } catch { return nil }
            guard epoch == playbackEpoch, transport.permitsAudio else { return nil }
        } while !(await MainActor.run { serverService.state.canUseServer })
            && ProcessInfo.processInfo.systemUptime < deadline
        guard epoch == playbackEpoch, !Task.isCancelled else { return nil }
        recordPlaybackDiagnostic(event: "stream_retry_started", source: "song_change")
        return try? await mediaResolver.resolve(songId: song.id, serverId: serverId, song: song)
    }
}

@MainActor
private final class ReconnectAssertion {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Luma reconnect") { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
