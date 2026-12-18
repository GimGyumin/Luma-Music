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

// Internet radio playback. Runs on the PlayerService actor, which stays the only owner of playback.
extension PlayerService {
    // MARK: - Live Stream

    /// Loudness normalisation has nothing to measure on a live stream, so radio runs with it off.
    private nonisolated static let liveStreamGainConfig = ReplayGainConfig(
        enabled: false, mode: .track, preAmp: 0, preventClipping: true
    )

    func playRadio(_ station: InternetRadioStation) async throws {
        guard await permitsNewTransportCommand(), stopBarrierCount == 0 else { return }
        clearInterruptionForExplicitPlayback()
        transportCommandID &+= 1
        transport.intent = .play
        transport.terminalContext = nil

        // An audio-object reset may still be running; any command issued while we wait wins.
        let preResetContext = playbackContext
        await audioObjectsResetTask?.value
        guard contextIsCurrent(preResetContext) else { return }

        let radioContext = claimLiveStreamEpoch()
        let publication = makePlaybackPublication()
        cancelGaplessBridge()
        cancelPendingScrobble()
        cancelPendingCacheDownload()

        let source = try await mediaResolver.resolveRadio(station)
        guard liveRequestMayContinue(radioContext) else { return }

        let verdict = await probeRadioFormat(url: source.url, headers: source.customHeaders)
        if case .rejected(let mimeType) = verdict {
            await reportUnsupportedRadioFormat(mimeType)
            return
        }

        guard liveRequestMayContinue(radioContext) else { return }
        await applyReplayGain(track: nil, config: Self.liveStreamGainConfig, context: radioContext)
        guard liveRequestMayContinue(radioContext) else { return }
        isTrackTransitionPending = false
        stopProgressTimer()
        cancelAutoExtendFetch()
        liveStreamStallTask?.cancel()
        liveStreamStallTask = nil
        await replaceCurrentSource(source)
        pendingRestoreInfo = nil
        cancelRestoreFadeIn()

        let staged = await commitPresentation(radioContext) { Self.stageLiveStation(station, on: $0) }
        guard staged, liveRequestMayContinue(radioContext) else { return }
        startEnginePlayback(url: source.url, headers: source.customHeaders, useSystemPlayer: false)

        // Leave the published state at `.loading`: only the engine may report `.playing`, once
        // audio actually flows (AudioStreaming's state callback on iOS, AVPlayer's time-control
        // status on macOS). Announcing it early showed a stop control for a station that had not
        // even connected yet. The stall watchdog does not depend on the state either way: eight
        // seconds without progress fails the station over.
        await MainActor.run { state.isPlaybackAvailable = true }

        startProgressTimer()
        armLiveStreamStallWatchdog(stationName: station.name)

        let headers = await liveStreamArtworkHeaders()
        guard contextIsCurrent(radioContext) else { return }
        let snapshot = Self.liveNowPlayingSnapshot(for: station, headers: headers, publication: publication)
        await nowPlayingService?.update(with: snapshot)

        guard contextIsCurrent(radioContext) else { return }
        startPositionSaveTimer()
        Logger.player.info("Started live stream radio '\(station.name, privacy: .private)'")
    }

    /// Drops any restore in progress and starts a new playback epoch; returns the context that
    /// identifies this radio request from now on.
    private func claimLiveStreamEpoch() -> PlaybackContext {
        isRestoringSession = false
        pendingRestoreInfo = nil
        playbackRequestTask?.cancel()
        playbackEpoch &+= 1
        return playbackContext
    }

    /// True while the radio request that captured `context` still owns playback and audio may run.
    private func liveRequestMayContinue(_ context: PlaybackContext) -> Bool {
        contextIsCurrent(context) && transport.permitsAudio
    }

    /// Ends a muted session-restore fade, putting the user's volume back if it was held at zero.
    private func cancelRestoreFadeIn() {
        restorePauseTask?.cancel()
        restorePauseTask = nil
        guard isMutedForRestore else { return }
        setEngineVolume(restoredVolume)
        isMutedForRestore = false
    }

    /// Clears the queue-specific presentation and shows `station` as connecting.
    @MainActor
    private static func stageLiveStation(_ station: InternetRadioStation, on player: PlayerState) -> Bool {
        player.currentTrack = nil
        player.currentPlaybackTrack = nil
        player.currentRadio = station
        player.isSmartShuffleActive = false
        player.originalQueueEndIndex = nil
        player.playbackState = .loading
        player.position = 0
        player.pendingSeekPosition = nil
        player.duration = 0
        player.isSeekable = false
        player.isDeliveringTranscodedAudio = false
        return true
    }

    /// Server headers for fetching the station's cover; an empty set when credentials are unavailable.
    private func liveStreamArtworkHeaders() async -> [String: String] {
        do {
            return try await serverService.activeCredentials().customHeaders
        } catch {
            Logger.player.warning("[CREDENTIALS] activeCredentials failed, using empty headers: \(error.logSummary, privacy: .public)")
            return [:]
        }
    }

    private nonisolated static func liveNowPlayingSnapshot(
        for radio: InternetRadioStation,
        headers: [String: String],
        publication current: PlaybackPublication
    ) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            title: radio.name,
            artist: "Live Radio",
            album: nil,
            duration: 0,
            position: 0,
            playbackRate: 1.0,
            artworkURL: nil,
            artworkHeaders: headers,
            coverArtId: radio.coverArt,
            isLiveStream: true,
            radioStationName: radio.name,
            isrc: nil,
            publication: current
        )
    }

    // MARK: - Live Stream Codec Check & Failsafe

    /// What a HEAD probe reveals about a station's audio format before the engine opens it.
    private nonisolated enum RadioFormatVerdict {
        case playable
        case rejected(mimeType: String)
        case undetermined
    }

    /// Formats both engines decode from a live stream.
    private nonisolated static let playableRadioMimeTypes: Set<String> = [
        "audio/mpeg", "audio/mp4", "audio/aac", "audio/x-aac", "audio/aacp",
    ]

    /// Formats that are known not to play as a live stream.
    private nonisolated static let rejectedRadioMimeTypes: Set<String> = [
        "audio/flac", "audio/x-flac", "audio/opus", "audio/ogg", "audio/vorbis",
    ]

    private func reportUnsupportedRadioFormat(_ mimeType: String) async {
        Logger.player.warning("[RADIO-CODEC] rejected stream, content-type=\(mimeType, privacy: .public)")
        await MainActor.run {
            toastService.show("This radio uses an unsupported audio format. Luma can play MP3 and AAC live streams currently.", style: .error, duration: 5.0)
        }
    }

    /// Asks the station for its Content-Type with a short HEAD request. A failed or slow probe is
    /// not a verdict: the engine gets to try the stream.
    private func probeRadioFormat(url: URL, headers: [String: String]) async -> RadioFormatVerdict {
        var probe = URLRequest(url: url, cachePolicy: .reloadIgnoringCacheData, timeoutInterval: 2.0)
        probe.httpMethod = "HEAD"
        headers.forEach { probe.setValue($0.value, forHTTPHeaderField: $0.key) }

        let reply = try? await URLSession.shared.data(for: probe).1
        guard let http = reply as? HTTPURLResponse else {
            Logger.player.debug("[RADIO-CODEC] HEAD request failed or timed out — letting player try")
            return .undetermined
        }

        let declared = (http.allHeaderFields["Content-Type"] as? String) ?? ""
        let mimeType = declared.lowercased()
            .prefix(while: { $0 != ";" })
            .trimmingCharacters(in: .whitespaces)

        if Self.playableRadioMimeTypes.contains(mimeType) {
            Logger.player.debug("[RADIO-CODEC] content-type=\(mimeType, privacy: .public) → supported")
            return .playable
        }
        guard !Self.rejectedRadioMimeTypes.contains(mimeType) else {
            return .rejected(mimeType: mimeType)
        }
        let shown = mimeType.isEmpty ? "(empty)" : mimeType
        Logger.player.debug("[RADIO-CODEC] content-type=\(shown, privacy: .public) → ambiguous, letting player try")
        return .undetermined
    }

    /// Fails the station over when it has produced no progress eight seconds after starting.
    private func armLiveStreamStallWatchdog(stationName: String) {
        let watchedContext = playbackContext
        liveStreamStallTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self else { return }
            let stalled = await MainActor.run { self.state.isLiveStream && self.state.position < 1.0 }
            guard stalled else { return }
            await self.handleLiveStreamFailure(stationName: stationName, error: nil, expectedContext: watchedContext)
        }
    }

    func handleLiveStreamFailure(stationName: String, error: Error?, expectedContext: PlaybackContext? = nil) async {
        let failedContext = expectedContext ?? playbackContext
        let radioStillCurrent = await MainActor.run { state.isLiveStream }
        guard radioStillCurrent, contextIsCurrent(failedContext),
              transport.terminalContext != failedContext else { return }

        let reason = error?.logSummary ?? "stall timeout"
        Logger.player.error("[RADIO-FAILSAFE] live stream '\(stationName, privacy: .private)' failed: \(reason, privacy: .public)")

        let terminal: LumaError
        if let error {
            terminal = .playbackFailed(.classify(error))
        } else {
            terminal = .timeout
        }
        await finishPlaybackFailure(terminal, context: failedContext)
        await commitPresentation(failedContext) { player in
            player.currentRadio = nil
            player.playbackState = .idle
            toastService.show(
                "Stream unavailable. The radio may be down or use an unsupported format.",
                style: .error,
                duration: 5.0
            )
            return true
        }
    }
}
