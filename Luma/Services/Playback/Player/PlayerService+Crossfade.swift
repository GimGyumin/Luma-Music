// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import AudioStreaming
import SwiftSonic
import OSLog
import AVFAudio

// Actor-isolated implementation; PlayerService remains the single playback owner.
extension PlayerService {
    // MARK: - Crossfade prefetch

    func shouldWarmNativeCrossfadeFallback() -> Bool {
        systemPlayback.isActive && crossfadeConfig.mode == .crossfade
    }

    func checkPrefetchThreshold() async {
        guard crossfadeConfig.duration > 0, !crossfadePrefetcher.isScheduled, gaplessBridge.next == nil else { return }
        // Prefetch can compete with the current stream on wireless system routes.
        guard !PlayerService.isWirelessSystemRouteActive() else { return }
        let (playingIndex, trackLength, elapsed) = await MainActor.run { (state.currentIndex, state.duration, state.position) }
        guard trackLength > 0 else { return }
        let timeLeft = trackLength - elapsed
        guard CrossfadePrefetcher.shouldSchedule(crossfadeDuration: crossfadeConfig.duration, remaining: timeLeft) else { return }

        let upcomingIndex = playingIndex + 1
        let upcoming: (song: DisplayableSong, accountID: UUID)? = await MainActor.run {
            guard state.queue.indices.contains(upcomingIndex),
                  let accountID = serverService.state.activeServer?.id else { return nil }
            return (state.queue[upcomingIndex], accountID)
        }
        guard let upcoming else { return }

        Logger.player.debug("[PREFETCH] scheduling prefetch for '\(upcoming.song.title, privacy: .private)'")
        // The progress ticker must not wait for a network resolve or a full-file transfer.
        crossfadePrefetcher.start { [weak self] generation in
            guard let self else { return }
            await self.prefetchUpcomingTrack(upcoming.song, accountID: upcoming.accountID)
            await self.finishPrefetch(generation: generation)
        }
    }

    /// Outside the actor, read prefetch state through these: the prefetcher itself is not thread-safe.
    var isCrossfadePrefetchScheduled: Bool { crossfadePrefetcher.isScheduled }
    var isCrossfadePrefetchTransferring: Bool { crossfadePrefetcher.isTransferring }

    private func finishPrefetch(generation: UInt64) {
        crossfadePrefetcher.finish(generation: generation)
    }

    private func prefetchUpcomingTrack(_ upcoming: DisplayableSong, accountID: UUID) async {
        guard PlayerService.isAutomaticCacheEnabled,
              !Task.isCancelled, gaplessBridge.next == nil else { return }
        let epoch = playbackEpoch
        let upcomingID = upcoming.id

        if await cacheService.cachedURL(forSongId: upcomingID, serverId: accountID) != nil {
            await cacheService.recordMetadata(upcoming, serverId: accountID)
            let cacheHitTrace = DiagnosticsCenter.shared.begin(.prefetch)
            cacheHitTrace.increment(.cacheHits)
            cacheHitTrace.finish(.success)
            Logger.player.debug("[PREFETCH] '\(upcomingID, privacy: .public)' already cached")
            return
        }
        if await downloadService.isDownloaded(songId: upcomingID, serverId: accountID) {
            Logger.player.debug("[PREFETCH] '\(upcomingID, privacy: .public)' already downloaded")
            return
        }

        let (isLimited, allowCellular) = await MainActor.run {
            (serverService.state.isLimitedNetwork, cacheSettings.cacheOverCellular)
        }
        guard CrossfadePrefetcher.mayTransfer(isLimited: isLimited, allowCellular: allowCellular) else {
            Logger.player.debug("[PREFETCH] '\(upcomingID, privacy: .public)' skipped — limited network")
            return
        }

        // Use the same server/authentication/quality policy as foreground playback. A raw
        // Subsonic URL bypassed Jellyfin sessions and the listener's quality preference.
        let prefetchTrace = DiagnosticsCenter.shared.begin(.prefetch)
        var prefetchResult = DiagnosticsResult.failure
        defer { prefetchTrace.finish(prefetchResult) }
        guard let source = try? await mediaResolver.resolve(songId: upcomingID, serverId: accountID, song: upcoming),
              epoch == playbackEpoch, !Task.isCancelled, gaplessBridge.next == nil, !source.isLocal, !source.isLiveStream,
              source.url.pathExtension.lowercased() != "m3u8",
              !AudioQualityClassifier.shouldBypassEphemeralCache(source.playbackSong ?? upcoming) else { return }

        do {
            try await downloadAndCache(
                songId: source.playbackSong?.id ?? upcomingID,
                serverId: accountID,
                streamURL: source.url,
                customHeaders: source.customHeaders, using: crossfadePrefetcher.session
            )
            await cacheService.recordMetadata(upcoming, serverId: accountID)
            prefetchResult = .success
            Logger.player.info("[PREFETCH] '\(upcomingID, privacy: .public)' prefetch complete")
        } catch {
            prefetchResult = DiagnosticsResult.classify(error)
            Logger.player.debug("[PREFETCH] '\(upcomingID, privacy: .public)' prefetch failed: \(error.logSummary, privacy: .public)")
        }
    }

    nonisolated static func didEngineProgressWrap(previous: Double, current: Double) -> Bool {
        previous >= 5 && current >= 0 && current < 1 && current + 2 < previous
    }

    nonisolated static func isWirelessSystemRoute(portTypes: [AVAudioSession.Port]) -> Bool {
        let wireless: Set<AVAudioSession.Port> = [.airPlay, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
        return portTypes.contains(where: { wireless.contains($0) })
    }

    nonisolated static func isWirelessSystemRouteActive() -> Bool {
        isWirelessSystemRoute(
            portTypes: AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        )
    }

    /// AirPlay specifically (not Bluetooth): its external playback session survives in the
    /// player object, so a track boundary can adopt it instead of renegotiating.
    nonisolated static func isAirPlayRouteActive() -> Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    nonisolated static func isPersonalAudioRoute(portTypes: [AVAudioSession.Port]) -> Bool {
        let personalOutputs: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE,
                                                         .bluetoothHFP, .airPlay, .carAudio]
        return !personalOutputs.isDisjoint(with: portTypes)
    }
}
