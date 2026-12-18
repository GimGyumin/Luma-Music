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
    // MARK: - Playback engine (AudioStreaming vs AVPlayer Spatial)

    /// Keeps the streaming-cache lease in lockstep with the engine's current
    /// source. This is deliberately actor-owned: cleanup re-checks the lease
    /// immediately before unlinking a file.
    func replaceCurrentSource(_ source: MediaSource?) async {
        cacheLeaseGeneration &+= 1
        let generation = cacheLeaseGeneration
        let previous = currentSource
        currentSource = source
        if let file = recoveryFileURL, source?.url != file {
            recoveryFileURL = nil
            try? FileManager.default.removeItem(at: file)
        }
        if let previous, case .cached(let url, _) = previous {
            await cacheService.releasePlayback(url: url)
        }
        guard generation == cacheLeaseGeneration else { return }
        if let source, case .cached(let url, _) = source {
            await cacheService.retainPlayback(url: url)
            // A newer source won while the actor was awaiting; do not leak this lease.
            if generation != cacheLeaseGeneration {
                await cacheService.releasePlayback(url: url)
            }
        }
    }

    func startEnginePlayback(
        url: URL,
        headers: [String: String],
        useSystemPlayer: Bool,
        reusingSystemPlayer: Bool = false,
        isLimitedNetwork: Bool = true,
        preferredSampleRate: Double? = nil,
        requiresFullTimeline: Bool = false
    ) {
        let opensPaused = pendingRestoreInfo?.pause == true
        // A source that takes a time offset resumes from it. Loading it from 0:00 to
        // seek would receive the whole transcode first, which it cannot be asked to skip.
        let loadsFullTimeline = requiresFullTimeline && currentSource?.supportsTranscodeOffset != true
            && currentSource?.isOpenSubsonicTranscodeStream != true
        guard !transport.interrupted, transport.permitsAudio || (transport.intent == .pause && opensPaused) else { return }
        telemetry.markEngineStarted()
        recordPlaybackDiagnostic(event: "engine_start", source: "startEnginePlayback",
            target: pendingRestoreInfo?.seekTime ?? 0)
        Logger.player.notice("[ENGINE-START] epoch=\(self.playbackEpoch) requestedNative=\(useSystemPlayer) reuseNative=\(reusingSystemPlayer) restore=\(self.pendingRestoreInfo?.seekTime ?? 0, format: .fixed(precision: 2))s")
        let restoreInfo = pendingRestoreInfo
        restoringFullTimeline = loadsFullTimeline
        let continuousPCM = !useSystemPlayer && crossfadeConfig.mode.overlapsTracks && restoreInfo == nil
            && !requiresFullTimeline && currentSource?.isProgressivePCMTranscode == true
        let transcodeRequest = continuousPCM || url.isFileURL || loadsFullTimeline
            ? nil : currentSource?.transcodeRequest(at: restoreInfo?.seekTime ?? 0)
        let requestURL = transcodeRequest?.url ?? url
        streamTimeOffset = transcodeRequest?.offset ?? 0
        // A progressive transcode has no stable byte ranges. AudioStreaming probes/retries
        // those ranges and can reopen a truncated AAC response after successive scrubs.
        // Native playback owns offset responses and fences callbacks per new item.
        let useAVPlayer = useSystemPlayer || opensPaused || (!continuousPCM && (currentSource?.supportsTranscodeOffset == true
            || currentSource?.isUnpositionableJellyfinStream == true))

        Logger.player.debug("[VISUALIZER] playback_engine=\(useAVPlayer ? "AVPlayer" : "AudioStreaming", privacy: .public) source_type=\(self.currentSource?.visualizationSourceType ?? "unknown", privacy: .public)")
        if useAVPlayer {
            engine.stop()
            // On AirPlay the `AVQueuePlayer` object owns the external playback session. A track
            // boundary that releases it makes the receiver drop the stream and negotiate a new
            // one ("cuts out and starts again"); adopting a parked player keeps that session.
            let reuseNativePlayer = reusingSystemPlayer
                ? systemPlayback.isActive
                : (retainedNativePlayerForReuse && systemEngine.hasRetainedPlayer
                   && Self.canRetainNativePlayerForReuse())
            retainedNativePlayerForReuse = false
            if reuseNativePlayer {
                cancelGaplessBridge()
                systemPlayback.invalidateCallbacks()
                stopSystemPlayerProgressWatchdog()
                Logger.player.info("[AIRPLAY] kept the native player for the next item — external playback session preserved")
            } else {
                tearDownSystemPlayer()
            }
            systemPlayback.isActive = true
            let nativeEngine = systemEngine
            let network = serverService
            Task { @MainActor [nativeEngine] in
                let server = network.state
                PlaybackBeatMeter.shared.setNativeSourceProvider(
                    { [weak nativeEngine] in nativeEngine?.spectrumSource },
                    // The analysis decoder opens the stream a second time: not on
                    // cellular or Low Data Mode. Local files are unaffected.
                    analysisProvider: { [weak nativeEngine, weak server] in
                        let metered = MainActor.assumeIsolated { server?.usesCellularQuality == true }
                        return metered ? nil : nativeEngine?.analysisSource
                    },
                    clockProvider: { [weak nativeEngine] in nativeEngine?.analysisClock })
                PlaybackBeatMeter.shared.setEnabled(true)
            }

            // Re-assert multichannel / Spatial Audio session before AVPlayer starts decoding.
            // Lossless sources also request their native sample rate here; the route may
            // clamp it to the connected hardware, but Luma never asks for a lower rate.
            configureAudioSessionIfNeeded(preferMultichannel: true,
                                          preferredSampleRate: preferredSampleRate)

            pendingRestoreInfo = nil
            if restoreInfo != nil { isRestoringSession = false }
            if let restoreInfo, restoreInfo.seekTime > 0 {
                seekState = .settling(target: restoreInfo.seekTime, deadline: Date().addingTimeInterval(positionStartAllowance))
                lastObservedEngineProgress = restoreInfo.seekTime
            }
            systemEngine.volume = restoredVolume * nativeGainMultiplier
            systemEngine.start(url: requestURL, headers: headers, generation: systemPlayback.generation,
                               position: transcodeRequest == nil ? (restoreInfo?.seekTime ?? 0) : 0,
                               paused: restoreInfo?.pause ?? false, reusingPlayer: reuseNativePlayer,
                               allowsAudioAnalysis: !gaplessEnabled || currentSource?.isLiveStream == true,
                               permitsSpatialAudio: streamingSettings.permitsSpatialAudio,
                               promptStartupBuffer: currentSource?.isLocal == false && currentSource?.isLiveStream == false
                                   && currentSource?.url.pathExtension.lowercased() != "m3u8"
                                   ? PlaybackBufferPolicy.startupBuffer(isLimited: isLimitedNetwork,
                                       route: Self.currentStartupRoute()) : nil)
            logSpatialRouteStatus()
        } else {
            tearDownSystemPlayer()
            retainedNativePlayerForReuse = false
            systemPlayback.isActive = false
            configureAudioSessionIfNeeded(preferMultichannel: false,
                                          preferredSampleRate: preferredSampleRate)
            engine.volume = restoredVolume
            if transcodeRequest != nil {
                pendingRestoreInfo = restoreInfo?.pause == true ? (seekTime: 0, pause: true) : nil
            }
            let streamingEngine = engine as? AudioStreamingPlayerEngine
            if let streamingEngine {
                let capture = crossfadeConfig.mode == .autoMix && currentSource?.isLiveStream == false
                    && AutoMixAnalysisStore.analysisAllowed
                streamingEngine.play(url: requestURL, headers: headers, capturesTransitionAnalysis: capture)
            } else {
                engine.play(url: requestURL, headers: headers)
            }
            if restoreInfo?.pause == true, transcodeRequest != nil { engine.pause() }
            Task { @MainActor [streamingEngine] in
                PlaybackBeatMeter.shared.setNativeSourceProvider(nil,
                    clockProvider: { [weak streamingEngine] in streamingEngine?.analysisClock })
                PlaybackBeatMeter.shared.setEnabled(true)
            }
        }
        recordPlaybackDiagnostic(event: "engine_installed", source: "startEnginePlayback")
        engineInstalledAt = Date()
        startPlaybackTrace(reason: "engine_installed_native=\(useAVPlayer)")
    }

    func tearDownSystemPlayer() {
        cancelGaplessBridge()
        systemPlayback.invalidateCallbacks()
        systemEngine.stop()
    }

    func startSystemPlayerProgressWatchdog(generation: UInt64) {
        guard currentSource?.isLiveStream != true else { return }
        systemEngine.startWatchdog(generation: generation)
    }
    func stopSystemPlayerProgressWatchdog() { systemEngine.stopWatchdog() }

    func shouldUseSystemPlayer(for song: DisplayableSong, source: MediaSource) -> Bool {
        if crossfadeConfig.mode.overlapsTracks, engine is AudioStreamingPlayerEngine {
            return !engineCapabilities.routeAllowsPCMMixing || !Self.supportsPCMTransition(source: source, song: song)
        }
        // Cached MP4 may have moov at the end; native local playback does not require
        // the streaming parser's faststart layout and can probe the actual container.
        if case .cached = source { return true }
        if source.supportsTranscodeOffset || source.isUnpositionableJellyfinStream { return true }
        if source.url.pathExtension.lowercased() == "m3u8" { return true }
        if !source.isLocal, AudioQualityClassifier.isLossyTranscodeStream(source) { return true }
        // Route according to delivered bytes. The original FLAC's unknown channel layout
        // does not turn an AAC/MP3 stereo transcode into spatial audio.
        if !AudioQualityClassifier.isLossyTranscodeStream(source),
           AudioQualityClassifier.requiresSystemPlayer(source.playbackSong ?? song) { return true }
        return PlayerService.isWirelessSystemRouteActive()
    }

    nonisolated static func supportsPCMTransition(source: MediaSource, song: DisplayableSong) -> Bool {
        guard !source.isLiveStream, source.jellyfinPlaybackContext?.route != .hls else { return false }
        let delivered = source.playbackSong ?? song
        if source.supportsTranscodeOffset || source.isUnpositionableJellyfinStream {
            return source.isProgressivePCMTranscode && !AudioQualityClassifier.shouldSkipTranscoding(delivered)
        }
        let format = source.url.pathExtension.lowercased()
        if source.isLocal {
            // Offline files can be AAC copies of a FLAC master. The local file supplies the
            // delivered codec and layout when the catalogue omits them.
            guard !AudioQualityClassifier.isSpatialOrMultichannel(delivered),
                  !AudioQualityClassifier.isDolbyAudio(delivered) else { return false }
            return PCMTransitionFile.supportsMixing(at: source.url,
                maximumSampleRate: delivered.conversionSource == nil ? 48_000 : 192_000)
        }
        let knownStereo = [1, 2].contains(delivered.channelCount ?? 0)
        let verifiedStereoResampling = knownStereo && (delivered.samplingRate ?? 0) <= 48_000
            && ["flac", "wav", "caf", "aif", "aiff", "alac"].contains(delivered.audioFormat?.lowercased() ?? "")
            && AudioQualityClassifier.requiresNativeSampleRate(delivered)
            && !AudioQualityClassifier.isSpatialOrMultichannel(delivered)
        guard !AudioQualityClassifier.requiresSystemPlayer(delivered) || verifiedStereoResampling else { return false }
        return format != "m3u8" && format != "mpd"
    }

    func stopEngine(preservingNativePlayer: Bool = false) {
        seekCommitTask?.cancel()
        seekCommitTask = nil
        seekSettlementTask?.cancel()
        seekSettlementTask = nil
        seekDownloadTask?.cancel()
        seekDownloadTask = nil
        seekRecoveryRequest = nil
        seekRecoveryInFlight = nil
        if systemPlayback.isActive {
            if preservingNativePlayer, Self.canRetainNativePlayerForReuse() {
                // Park the player: silent, but still holding the AirPlay session.
                systemEngine.suspendForReuse()
                retainedNativePlayerForReuse = true
            } else {
                tearDownSystemPlayer()
                retainedNativePlayerForReuse = false
            }
            systemPlayback.isActive = false
        } else if retainedNativePlayerForReuse, !preservingNativePlayer {
            // The parked player belongs to the boundary it was kept for; a pause, failure or
            // end of queue releases it instead of leaving a silent player behind.
            tearDownSystemPlayer()
            retainedNativePlayerForReuse = false
        }
        engine.stop()
        if let url = seekBufferURL { try? FileManager.default.removeItem(at: url) }
        seekBufferURL = nil
        streamTimeOffset = 0
        Task { @MainActor in PlaybackBeatMeter.shared.setEnabled(false) }
    }

    var activeEngine: any PlaybackEngine { systemPlayback.isActive ? systemEngine : engine }

    /// AirPlay wins over Bluetooth when both are listed: its receiver owns the extra buffer.
    nonisolated static func startupRoute(portTypes: [AVAudioSession.Port]) -> PlaybackBufferPolicy.StartupRoute {
        if portTypes.contains(.airPlay) { return .airPlay }
        let bluetooth: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
        return portTypes.contains(where: bluetooth.contains) ? .bluetooth : .device
    }

    nonisolated static func currentStartupRoute() -> PlaybackBufferPolicy.StartupRoute {
        startupRoute(portTypes: AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType))
    }

    /// AirPlay renders the audio on a remote device, and the external playback session is owned
    /// by the `AVQueuePlayer` object. Only an AirPlay output is worth parking between tracks;
    /// Bluetooth and wired routes keep the existing teardown so their behaviour is unchanged.
    nonisolated static func canRetainNativePlayerForReuse() -> Bool {
        return isAirPlayRouteActive()
    }

    func pauseEngine() {
        activeEngine.pause()
        Task { @MainActor in PlaybackBeatMeter.shared.setEnabled(false) }
    }
    /// How long a position start may take. A transcode or a byte-range request
    /// through a reverse proxy can need more than a local file's few seconds, and
    /// giving up restarts it from nothing.
    var positionStartAllowance: TimeInterval { currentSource?.isLocal == true ? 12 : 30 }

    /// `source`, or a stand-in that can start at `position` when it cannot. Keeps
    /// `source` when no stand-in can be resolved (offline).
    func positionable(_ source: MediaSource, at position: TimeInterval) async -> MediaSource {
        guard position > 0, source.isUnpositionableJellyfinStream else { return source }
        let song = await MainActor.run { (state.currentTrack?.id, serverService.state.activeServer?.id) }
        guard let songID = source.playbackSong?.id ?? song.0, let serverID = song.1,
              let replacement = try? await mediaResolver.positionableSource(
                replacing: source, songID: songID, serverID: serverID) else { return source }
        positionableSourceURL = replacement.url
        Logger.player.notice("[SEEK] route cannot start at a position; using \(replacement.supportsTranscodeOffset ? "time offset" : "original file", privacy: .public)")
        return replacement
    }

    func seekEngine(to position: TimeInterval) { activeEngine.seek(to: max(0, position - streamTimeOffset)) }
    func engineProgress() -> Double { streamTimeOffset + activeEngine.progress }
    func engineDuration() -> Double {
        let duration = activeEngine.duration
        return duration > 0 ? streamTimeOffset + duration : 0
    }
    func engineIsSeekable() -> Bool {
        currentSource.map { !$0.isLocal && !$0.isLiveStream } == true || activeEngine.isSeekable
    }
    func engineVolume() -> Float {
        systemPlayback.isActive ? systemEngine.volume / nativeGainMultiplier : engine.volume
    }
    func setEngineVolume(_ volume: Float) {
        activeEngine.volume = max(0, min(1, volume)) * (systemPlayback.isActive ? nativeGainMultiplier : 1)
    }

    func engineIsMixingTracks() -> Bool {
        !systemPlayback.isActive && (engine as? AudioStreamingPlayerEngine)?.isMixingTransition == true
    }

    var engineCapabilities: EngineCapabilities {
        let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        return EngineCapabilities(native: systemPlayback.isActive, wirelessRoute: Self.isWirelessSystemRoute(portTypes: ports),
                                  stereoBluetoothOutput: !ports.isEmpty && ports.allSatisfy { $0 == .bluetoothA2DP })
    }

    func applyReplayGain(track: DisplayableSong?, config: ReplayGainConfig, context: PlaybackContext) async {
        guard context == playbackContext else { return }
        let baseVolume = engineVolume()
        playbackGain = ReplayGainService.gainState(track: track, config: config)
        nativeGainMultiplier = EngineCapabilities(native: true, wirelessRoute: false)
            .nativeGainMultiplier(requested: playbackGain.requestedDB)
        if systemPlayback.isActive { setEngineVolume(baseVolume) }
        if let streaming = engine as? AudioStreamingPlayerEngine {
            streaming.setTrackGain(pow(10, playbackGain.requestedDB / 20), updateCurrent: !systemPlayback.isActive)
        } else {
            await replayGainService?.apply(gainDB: playbackGain.requestedDB, authority: authority, context: context)
        }
    }

    func logSpatialRouteStatus() {
        let session = AVAudioSession.sharedInstance()
        let spatialEnabled = session.currentRoute.outputs.contains(where: \.isSpatialAudioEnabled)
        let channels = session.maximumOutputNumberOfChannels
        Logger.player.info(
            "[SPATIAL] route spatialEnabled=\(spatialEnabled, privacy: .public) maxChannels=\(channels, privacy: .public) supportsMultichannel=\(session.supportsMultichannelContent, privacy: .public)"
        )
    }
}
