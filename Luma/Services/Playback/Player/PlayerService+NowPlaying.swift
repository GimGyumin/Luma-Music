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
    // MARK: - NowPlaying position push

    func reassertCurrentNowPlayingSnapshot(rate: Float? = nil) async {
        let publication = makePlaybackPublication()
        let epoch = nowPlaying.epoch
        let (track, position, playbackState, duration, isLiveStream, queueIndex, queueCount) = await MainActor.run {
            (state.currentTrack, state.position, state.playbackState, state.duration,
             state.isLiveStream, state.currentIndex, state.queue.count)
        }
        guard let track, !isLiveStream else { return }
        guard epoch == nowPlaying.epoch else { return }

        let effectiveRate = NowPlayingPusher.rate(requested: rate, playbackState: playbackState)
        let shownPosition = NowPlayingPusher.position(position, duration: duration)
        // Text first, so the lock screen flips immediately; artwork follows once resolved.
        let textOnly = nowPlaying.snapshot(
            for: track, duration: duration, position: shownPosition, rate: effectiveRate,
            queue: (queueIndex, queueCount), publication: publication
        )
        await nowPlayingService?.publishTrackChange(textOnly)
        guard epoch == nowPlaying.epoch else { return }

        let resolvedArtwork = await resolveArtworkURL(for: track)
        let requestHeaders = (try? await serverService.activeCredentials().customHeaders) ?? [:]
        guard epoch == nowPlaying.epoch else { return }
        let withArtwork = nowPlaying.snapshot(
            for: track, duration: duration, position: shownPosition, rate: effectiveRate,
            artwork: (resolvedArtwork, requestHeaders),
            queue: (queueIndex, queueCount), publication: publication,
            timestamp: textOnly.timestamp
        )
        await nowPlayingService?.update(with: withArtwork)
        await publishWidgetStatus()
    }

    func pushPositionSnapshot(rate: Float? = nil) async {
        let publication = makePlaybackPublication()
        let epoch = nowPlaying.epoch
        let (track, position, playbackState, duration, queueIndex, queueCount) = await MainActor.run {
            (state.currentTrack, state.position, state.playbackState, state.duration,
             state.currentIndex, state.queue.count)
        }
        guard let track else { return }
        guard epoch == nowPlaying.epoch else { return }

        let positionSnapshot = nowPlaying.snapshot(
            for: track,
            duration: duration,
            position: NowPlayingPusher.position(position, duration: duration),
            rate: NowPlayingPusher.rate(requested: rate, playbackState: playbackState),
            queue: (queueIndex, queueCount),
            publication: publication
        )
        guard epoch == nowPlaying.epoch else { return }
        await nowPlayingService?.update(with: positionSnapshot)
    }

    func periodicNowPlayingPush(elapsed: TimeInterval) async {
        // System progress is extrapolated from the last event's time and rate. This
        // timer only reports to the music server; it must not rewrite system metadata.
        let now = Date()
        guard now.timeIntervalSince(lastPlaybackReportAt) >= 30, periodicPlaybackReportTask == nil else { return }
        let epoch = nowPlaying.epoch
        let (phase, trackLength, isLive, hasTrack) = await MainActor.run { (state.playbackState, state.duration, state.isLiveStream, state.currentTrack != nil) }
        guard case .playing = phase, !isLive, hasTrack else { return }
        guard elapsed >= 0, trackLength > 0 else { return }
        guard epoch == nowPlaying.epoch else { return }
        let clamped = min(elapsed, trackLength)
        guard epoch == nowPlaying.epoch else { return }
        // OpenSubsonic playbackReport (Navidrome 0.62+) — keep server Now Playing rich without double-scrobbling.
        if now.timeIntervalSince(lastPlaybackReportAt) >= 30, periodicPlaybackReportTask == nil {
            let playbackEpoch = self.playbackEpoch
            let reportedSongID = await MainActor.run { state.currentTrack?.id }
            guard epoch == nowPlaying.epoch, playbackEpoch == self.playbackEpoch, let reportedSongID else { return }
            let context = currentSource?.jellyfinPlaybackContext
            lastPlaybackReportAt = now
            // A slow server must not freeze the 500 ms progress/EOF/prebuffer loop.
            periodicPlaybackReportTask = Task { [weak self] in
                await self?.sendPeriodicPlaybackReport(songId: reportedSongID, context: context,
                                                      position: clamped, epoch: playbackEpoch)
            }
        }
    }

    private func sendPeriodicPlaybackReport(songId: String, context: JellyfinPlaybackContext?, position: TimeInterval, epoch: UInt64) async {
        defer { if epoch == playbackEpoch { periodicPlaybackReportTask = nil } }
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        await reportOpenSubsonicPlayback(state: .playing, songId: songId, positionMs: Int(position * 1000))
        guard epoch == playbackEpoch, !Task.isCancelled else { return }
        if let context { await reportJellyfinProgress(context, position: position, isPaused: false) }
    }

    func reportJellyfinStarted(_ context: JellyfinPlaybackContext, position: TimeInterval) async {
        guard let jellyfinService else { return }
        do {
            try await jellyfinService.perform(feature: .playbackReporting) { client in
                try await client.reportPlaybackStarted(
                    itemID: context.itemID,
                    positionTicks: Self.jellyfinTicks(position),
                    playSessionID: context.playSessionID,
                    mediaSourceID: context.mediaSourceID,
                    playMethod: context.playMethod
                )
            }
        } catch {
            Logger.player.debug("Jellyfin playback start report skipped: \(error.logSummary, privacy: .public)")
        }
    }

    func reportJellyfinProgress(
        _ context: JellyfinPlaybackContext,
        position: TimeInterval,
        isPaused: Bool
    ) async {
        guard let jellyfinService else { return }
        do {
            let volume = Int((max(0, min(1, Double(restoredVolume))) * 100).rounded())
            try await jellyfinService.perform(feature: .playbackReporting) { client in
                try await client.reportPlaybackProgress(
                    itemID: context.itemID,
                    positionTicks: Self.jellyfinTicks(position),
                    playSessionID: context.playSessionID,
                    isPaused: isPaused,
                    volumeLevel: volume
                )
            }
        } catch {
            Logger.player.debug("Jellyfin playback progress report skipped: \(error.logSummary, privacy: .public)")
        }
    }

    func reportJellyfinStopped(_ context: JellyfinPlaybackContext, position: TimeInterval) async {
        guard let jellyfinService else { return }
        do {
            try await jellyfinService.perform(feature: .playbackReporting) { client in
                try await client.reportPlaybackStopped(
                    itemID: context.itemID,
                    positionTicks: Self.jellyfinTicks(position),
                    playSessionID: context.playSessionID
                )
            }
        } catch {
            Logger.player.debug("Jellyfin playback stop report skipped: \(error.logSummary, privacy: .public)")
        }
    }

    private nonisolated static func jellyfinTicks(_ seconds: TimeInterval) -> Int64 {
        Int64(max(0, seconds) * 10_000_000)
    }

    /// Best-effort OpenSubsonic `reportPlayback` (ignoreScrobble — Luma still uses classic scrobble).
    func reportOpenSubsonicPlayback(
        state reportState: SwiftSonicClient.PlaybackReportState,
        songId: String,
        positionMs: Int
    ) async {
        // Always advance the throttle timestamp — even on failure — so a persistently
        // timing-out server can't turn the intended 30s cadence into a 2.5s retry storm.
        lastPlaybackReportAt = Date()
        let actualID = currentSource?.playbackSong?.id ?? songId

        do {
            // Capability is probed once per service lifetime; an unreadable answer means unsupported.
            if playbackReportSupported == nil {
                let probeClient = try await serverService.makeSwiftSonicClient()
                let capabilities = try? await probeClient.loadCapabilities()
                playbackReportSupported = capabilities?.supports(.playbackReport) ?? false
            }
            guard playbackReportSupported == true else { return }

            let reportingClient = try await serverService.makeSwiftSonicClient()
            try await reportingClient.reportPlayback(mediaId: actualID, positionMs: positionMs,
                                                     state: reportState, ignoreScrobble: true)
        } catch {
            Logger.player.debug("playbackReport skipped: \(error.logSummary, privacy: .public)")
        }
    }

    // nonisolated: safe — only called during app termination
    nonisolated func stopAudioEngineSync() {
        engine.stop()
        systemEngine.stop()
    }
}
