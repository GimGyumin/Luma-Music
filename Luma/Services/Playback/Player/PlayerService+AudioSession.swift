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

// MARK: - iOS Audio Session

extension PlayerService {
    func configureAudioSessionIfNeeded(
        preferMultichannel: Bool = true,
        preferredSampleRate: Double? = nil
    ) {
        let epoch = playbackEpoch
        let command = transportCommandID
        audioRoute.activate(
            preferMultichannel: preferMultichannel,
            preferredSampleRate: preferredSampleRate,
            usesAirPlay: PlayerService.isAirPlayRouteActive()
        ) { [weak self] in
            await self?.retryAudioSessionActivation(epoch: epoch, command: command)
        }
        audioRoute.observe { [weak self] event in
            guard let self else { return }
            Task { await self.handleAudioSessionEvent(event) }
        }
    }

    private func retryAudioSessionActivation(epoch: UInt64, command: UInt64) {
        guard !Task.isCancelled, epoch == playbackEpoch, command == transportCommandID,
              transport.intent == .play, !transport.interrupted, stopBarrierCount == 0 else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// Re-activates the shared session. When that fails, the full configuration runs again.
    private func reactivateAudioSession(reconfigureMultichannel: Bool, logsFailure: Bool = false) {
        guard !audioRoute.reactivate(logsFailure: logsFailure) else { return }
        configureAudioSessionIfNeeded(preferMultichannel: reconfigureMultichannel)
    }

    private func handleAudioSessionEvent(_ event: AudioSessionEvent) async {
        switch event {
        case let .interruption(type, reason, options):
            await handleAudioSessionInterruption(type: type, reason: reason, options: options)
        case .screenshot:
            noteScreenshotTaken()
        case let .routeChange(reason, previousOutputs):
            await handleRouteChange(reason, previousOutputs: previousOutputs)
        case .spatialCapabilitiesChanged:
            logSpatialRouteStatus()
        case .mediaServicesReset:
            await handleMediaServicesReset()
        }
    }

    func handleAppBecameActiveiOS() async {
        guard !audioRoute.interruption.isActive else { return }
        // Foregrounding is not evidence that the audio session needs reactivation.
        audioRoute.interruption.dropScreenshotResume()

        let playingNow = await MainActor.run { state.playbackState == .playing }
        guard playingNow else {
            mayNeedPlaybackHealthCheck = false
            return
        }
        // Re-sync Lock Screen / Control Center after background. Re-publish full metadata
        // because auto-advance can happen while the app is suspended.
        await reassertCurrentNowPlayingSnapshot(rate: 1.0)
        if mayNeedPlaybackHealthCheck {
            mayNeedPlaybackHealthCheck = false
            await verifyPlaybackHealthyOrRebuild()
        }
    }

    /// Reactivate the shared session and resume the engine without fighting mid-interruption.
    /// Avoids aggressive rebuilds (those left longFormAudio wedged → silent system audio).
    private func resumeAfterSystemInterruption() async {
        guard transport.permitsAudio else { return }
        let context = playbackContext
        audioRoute.interruption.releasePlayback()
        let shouldHealthCheck = mayNeedPlaybackHealthCheck
        mayNeedPlaybackHealthCheck = false

        reactivateAudioSession(reconfigureMultichannel: systemPlayback.isActive, logsFailure: true)

        if currentSource?.isLiveStream != true {
            // A stopped/failed engine needs the same source refresh and retained seek as a
            // manual resume. Calling engine.resume() alone can leave it permanently silent.
            await resume()
            if shouldHealthCheck { await verifyPlaybackHealthyOrRebuild() }
            return
        }

        guard await commitPresentation(context, { state in
            state.playbackState = state.playbackState.resuming(reopensSource: false, position: state.position)
            return true
        }) else { return }

        if systemPlayback.isActive {
            if systemEngine.state != .playing {
                systemEngine.resume()
                Task { @MainActor in PlaybackBeatMeter.shared.setEnabled(true) }
                Logger.player.info("[INTERRUPTION] AVPlayer resumed")
            }
            startProgressTimer()
            await pushPositionSnapshot(rate: 1.0)
            return
        }

        let engineState = engine.state
        switch engineState {
        case .paused, .ready, .stopped:
            engine.resume()
            Logger.player.info("[INTERRUPTION] AudioStreaming resumed (state was \(String(describing: engineState), privacy: .public))")
            startProgressTimer()
        case .playing where shouldHealthCheck:
            await verifyPlaybackHealthyOrRebuild()
        case .playing:
            startProgressTimer()
        default:
            // Bufferring / unknown — nudge resume once.
            engine.resume()
            startProgressTimer()
            Logger.player.info("[INTERRUPTION] AudioStreaming nudged resume from \(String(describing: engineState), privacy: .public)")
        }
        await pushPositionSnapshot(rate: 1.0)
    }

    /// If AudioStreaming claims to play but the scrubber doesn't advance, rebuild once.
    /// Always resume at the pre-suspend position — never at a reset engine progress (~0.2s).
    private func verifyPlaybackHealthyOrRebuild() async {
        // The inactive AudioStreaming engine reports zero progress while AVPlayer
        // is playing. Resuming/rebuilding it here starts a second audible engine.
        guard !systemPlayback.isActive, transport.permitsAudio else { return }
        let checkedEpoch = playbackEpoch
        let checkedSeek = seekRequestGeneration
        let checkedCommand = transportCommandID
        // Ignore while a restore seek is still pending — progress is expected to stall briefly.
        if pendingRestoreInfo != nil { return }

        let (uiPos, songId) = await MainActor.run { (state.position, state.currentTrack?.id) }
        guard !systemPlayback.isActive, checkedEpoch == playbackEpoch, checkedCommand == transportCommandID,
              checkedSeek == seekRequestGeneration, transport.permitsAudio, !Task.isCancelled else { return }
        // Only reuse the background checkpoint for the same song — auto-skip in background
        // leaves a stale high anchor that looks like "engine reset".
        let bgAnchor = (songId != nil && songId == lastForegroundProgressSongId)
            ? lastForegroundProgress : 0
        let anchored = max(engineProgress(), uiPos, bgAnchor)

        // Soft nudge when the engine woke paused/stopped/buffering after suspend.
        let wakeState = engine.state
        if wakeState != .playing {
            reactivateAudioSession(reconfigureMultichannel: false)
            engine.resume()
            startProgressTimer()
            try? await Task.sleep(for: .milliseconds(700))
        }

        guard !systemPlayback.isActive, checkedEpoch == playbackEpoch, checkedCommand == transportCommandID,
              checkedSeek == seekRequestGeneration, transport.permitsAudio, !Task.isCancelled else { return }

        let sampleA = engineProgress()
        try? await Task.sleep(for: .milliseconds(1000))
        let stillPlaying = await MainActor.run { state.playbackState == .playing }
        guard stillPlaying, !systemPlayback.isActive, checkedEpoch == playbackEpoch,
              checkedSeek == seekRequestGeneration, checkedCommand == transportCommandID,
              pendingRestoreInfo == nil, seekState == .idle, !Task.isCancelled else { return }
        let sampleB = engineProgress()
        let engineState = engine.state

        // Engine progress collapsed under us after suspend (classic HTTP stream drop).
        let resetUnderUs = anchored > 2 && sampleB + 1.0 < anchored
        // True .playing but scrubber not advancing. Never rebuild on .bufferring alone.
        let notAdvancing = engineState == .playing && sampleB <= sampleA + 0.05

        if resetUnderUs || notAdvancing {
            Logger.player.warning(
                "[ACTIVE] playback stuck at \(anchored, format: .fixed(precision: 1))s after background — rebuilding (engine=\(sampleB, format: .fixed(precision: 1))s)"
            )
            await rebuildAudioStreaming(at: anchored)
        }
    }

    /// Tear down and restart AudioStreaming at a known-good scrub position.
    /// Uses the in-memory source only — never awaits network — so rapid app switching cannot
    /// stall the entire PlayerService actor.
    private func rebuildAudioStreaming(at position: TimeInterval) async {
        let context = playbackContext
        guard !systemPlayback.isActive, transport.permitsAudio, !Task.isCancelled else { return }
        guard !isRebuildingEngine else {
            Logger.player.debug("[ACTIVE] rebuild skipped — already in progress")
            return
        }
        guard let source = currentSource else { return }

        let now = Date()
        if now.timeIntervalSince(lastEngineRebuildAt) < 2.5 {
            Logger.player.debug("[ACTIVE] rebuild skipped — debounced")
            return
        }

        isRebuildingEngine = true
        lastEngineRebuildAt = now
        defer { isRebuildingEngine = false }

        let seekTo = max(0, position)
        Logger.player.info(
            "[ACTIVE] rebuilding AudioStreaming from \(seekTo, format: .fixed(precision: 1))s after suspend"
        )
        guard await publishEngineRecovery(), contextIsCurrent(context), transport.permitsAudio, !systemPlayback.isActive else { return }
        pendingRestoreInfo = (seekTime: seekTo, pause: false)
        reactivateAudioSession(reconfigureMultichannel: false)
        engine.stop()
        let reopened = await positionable(source, at: seekTo)
        guard contextIsCurrent(context), transport.permitsAudio, currentSource?.url == source.url else { return }
        if reopened.url != source.url { await replaceCurrentSource(reopened) }
        startEnginePlayback(url: reopened.url, headers: reopened.customHeaders, useSystemPlayer: seekTo > 0)
        Task { @MainActor in PlaybackBeatMeter.shared.setEnabled(true) }
    }

    private func handleMediaServicesReset() async {
        audioRoute.forgetConfiguration()
        audioRoute.resetInterruption()
        audioRoute.cancelActivationRetry()
        // Session/category activation is performed by the next explicit play/resume request.
        await resetAudioObjectsAfterMediaServicesReset()
    }

    /// Never rebuilds from here: a mid-interruption rebuild wedged longFormAudio.
    private func noteScreenshotTaken() {
        guard audioRoute.interruption.noteScreenshot() else { return }
        audioRoute.cancelScheduledPause()
        Logger.player.info("[INTERRUPTION] screenshot noted — soft path (skip/cancel engine pause)")
    }

    /// Runs when the grace period is over. Checked on the actor, so an `.ended`, a play or a pause
    /// that got here first wins.
    private func pauseAfterInterruptionGrace() async {
        guard !Task.isCancelled, !audioRoute.interruption.awaitsScreenshotResume else { return }
        await applyHardInterruptionPause()
    }

    /// Hard pause used for real interruptions (call / Siri / other apps). Screenshots cancel
    /// the deferred task that would call this.
    func applyHardInterruptionPause() async {
        let context = playbackContext
        let routeLost = audioRoute.interruption.isRouteLoss
        audioRoute.markPaused()
        pausedAt = Date()
        listeningSession.endSegment()
        pauseEngine()
        stopProgressTimer()
        await saveCurrentPosition()
        // Reflect the external stop in the app UI immediately — the player is no longer
        // playing. The interruption keeps holding playback so `.ended` can decide whether to resume.
        guard await commitPresentation(context, { $0.playbackState = .paused; return true }) else { return }
        await pushPositionSnapshot(rate: 0.0)
        // Another app may take over for a long time; persist the whole session.
        await saveSession()
        await publishWidgetStatus()
        Logger.player.info(
            "[INTERRUPTION] began — engine paused (routeDisconnect=\(routeLost, privacy: .public); UI set to paused)"
        )
    }

    private func handleAudioSessionInterruption(type rawType: UInt, reason: UInt?, options: UInt) async {
        guard let kind = AVAudioSession.InterruptionType(rawValue: rawType) else { return }

        switch kind {
        case .began:
            let context = beginSystemInterruption()
            // Record a lost route (AirPods in case) before any early return.
            audioRoute.interruption.begin(
                routeLost: reason.flatMap(AVAudioSession.InterruptionReason.init(rawValue:)) == .routeDisconnected
            )
            let wasPlaying = await MainActor.run { state.playbackState.hasPlaybackIntent }
            guard context == playbackContext, wasPlaying || audioRoute.interruption.holdsPlayback else { return }

            switch audioRoute.interruption.hold() {
            case .keepRunning:
                audioRoute.cancelScheduledPause()
                Logger.player.info("[INTERRUPTION] began — soft (screenshot); leaving engine running")
            case .pauseAfterGrace:
                audioRoute.schedulePause { [weak self] in await self?.pauseAfterInterruptionGrace() }
            }

        case .ended:
            let context = playbackContext
            let interruption = audioRoute.interruption
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            guard let ending = audioRoute.interruption.end(shouldResume: shouldResume) else { return }
            transport.interrupted = false
            audioRoute.cancelScheduledPause()
            Logger.player.info(
                "[INTERRUPTION] ended — shouldResume=\(shouldResume, privacy: .public) wasPlayingBefore=\(interruption.holdsPlayback, privacy: .public) routeDisconnect=\(interruption.isRouteLoss, privacy: .public) screenshotPending=\(interruption.awaitsScreenshotResume, privacy: .public) soft=\(!interruption.isPaused, privacy: .public)"
            )

            switch ending {
            case .resume:
                await resumeAfterSystemInterruption()
            case let .stayPaused(pausesNow, routeLost):
                if pausesNow { await applyHardInterruptionPause() }
                audioRoute.interruption.releasePlayback()
                guard await commitPresentation(context, { $0.playbackState = .paused; return true }) else { return }
                await pushPositionSnapshot(rate: 0.0)
                Logger.player.info("[INTERRUPTION] ended — staying paused (routeDisconnect=\(routeLost, privacy: .public))")
            }

        @unknown default:
            break
        }
    }

    // internal: accessible from tests via @testable import
    func handleRouteChange(
        _ reason: AVAudioSession.RouteChangeReason,
        previousOutputs: [AVAudioSession.Port] = []
    ) async {
        let routeSummary = AVAudioSession.sharedInstance().currentRoute.outputs
            .map { port in port.portType.rawValue }
            .joined(separator: ",")
        Logger.player.info("[ROUTE] routeChange reason=\(reason.logDescription, privacy: .public) outputs=[\(routeSummary, privacy: .public)]")
        if reason == .newDeviceAvailable || reason == .oldDeviceUnavailable {
            systemEngine.invalidateQualityHandoffForOutputChange()
            if crossfadeConfig.mode.overlapsTracks { cancelGaplessBridge() }
        }
        audioRoute.routeChanged(reason)

        switch reason {
        case .oldDeviceUnavailable:
            // Personal listening device went away (AirPods in case, headphones unplugged).
            // Require a known previous personal route — empty previousOutputs must NOT pause
            // (app-switch / routeConfiguration noise previously stopped playback).
            guard !previousOutputs.isEmpty,
                  PlayerService.isPersonalAudioRoute(portTypes: previousOutputs) else { break }
            // An AirPlay receiver that reconnects (standby, network hand-off, stereo-pair
            // re-election) posts the same reason while the new route is still a wireless
            // output. Pausing there stopped the music for no listener-visible reason.
            if PlayerService.isWirelessSystemRouteActive() {
                Logger.player.info("[ROUTE] previous output replaced by another wireless route — keeping playback")
                await migrateToSystemPlayerIfWirelessRoute()
                await reassertPlaybackAfterRouteChange()
                break
            }
            let hasActiveTrack = await MainActor.run {
                state.currentTrack != nil && state.playbackState != .idle
            }
            if hasActiveTrack { await pause() }

        case .newDeviceAvailable:
            // Only re-activate when we are not mid-interruption.
            guard !audioRoute.interruption.holdsPlayback else { break }
            // Avoid fighting route picker / Translation — a light delay lets the route settle.
            try? await Task.sleep(for: .milliseconds(150))
            guard !audioRoute.interruption.holdsPlayback else { break }
            try? AVAudioSession.sharedInstance().setActive(true)
            // Stereo tracks were on AudioStreaming — migrate to AVPlayer for wireless route stability.
            await migrateToSystemPlayerIfWirelessRoute()
            await reassertPlaybackAfterRouteChange()

        case .routeConfigurationChange, .override, .categoryChange:
            // The picker can switch to an existing receiver without announcing a new device.
            guard !audioRoute.interruption.holdsPlayback else { break }
            if Self.isAirPlayRouteActive() {
                await migrateToSystemPlayerIfWirelessRoute()
            }
            await reassertPlaybackAfterRouteChange()

        default:
            break
        }
    }

    /// Re-assert the current track after the output route changed.
    ///
    /// An AirPlay receiver draws title, duration and progress from the Now Playing dictionary it
    /// was handed when the route was established; after a reconfiguration it can keep showing
    /// whatever it received, or a stale rate. Playback itself is never started from here — that
    /// stays with the transport — and the work is throttled because route-configuration
    /// notifications can arrive in bursts.
    private func reassertPlaybackAfterRouteChange() async {
        guard !audioRoute.interruption.holdsPlayback else { return }
        let context = playbackContext
        let playingNow = await MainActor.run { state.playbackState == .playing }
        guard contextIsCurrent(context), playingNow, transport.permitsAudio else { return }
        if systemPlayback.isActive, systemEngine.state == .paused, !systemEngine.isSeeking {
            // The route change paused the native player without touching the transport.
            systemEngine.resume()
            Task { @MainActor in PlaybackBeatMeter.shared.setEnabled(true) }
        }
        guard audioRoute.claimMetadataRefresh() else { return }
        await reassertCurrentNowPlayingSnapshot(rate: 1.0)
        guard contextIsCurrent(context), transport.permitsAudio else { return }
        await pushPositionSnapshot(rate: 1.0)
    }

    /// When a wireless system route becomes active mid-track, rebuild on AVPlayer at the current position.
    private func migrateToSystemPlayerIfWirelessRoute() async {
        let context = playbackContext
        let route = engineCapabilities
        guard route.wirelessRoute, !crossfadeConfig.mode.overlapsTracks || !route.routeAllowsPCMMixing else { return }
        guard !systemPlayback.isActive else { return }
        let (isPlaying, track, uiPosition) = await MainActor.run {
            (state.playbackState.hasPlaybackIntent, state.currentTrack, state.position)
        }
        guard contextIsCurrent(context), transport.permitsAudio, isPlaying, let track, let source = currentSource else { return }

        // Route callbacks can arrive while AudioStreaming momentarily reports zero. Keep the
        // last UI checkpoint as a second anchor so migration never restarts the song at 0:00.
        guard !systemPlayback.isActive else { return }
        let position = max(0, engineProgress(), uiPosition)
        Logger.player.info(
            "[ROUTE] migrating AudioStreaming → AVPlayer at \(position, format: .fixed(precision: 1))s"
        )
        guard await publishEngineRecovery(), contextIsCurrent(context), transport.permitsAudio, !systemPlayback.isActive else { return }
        let reopened = await positionable(source, at: position)
        guard contextIsCurrent(context), transport.permitsAudio, !systemPlayback.isActive,
              currentSource?.url == source.url else { return }
        if reopened.url != source.url { await replaceCurrentSource(reopened) }
        pendingRestoreInfo = (seekTime: position, pause: false)
        startEnginePlayback(
            url: reopened.url,
            headers: reopened.customHeaders,
            useSystemPlayer: true,
            preferredSampleRate: AudioQualityClassifier.nativePlaybackSampleRate(
                for: track,
                source: reopened
            )
        )
        startProgressTimer()
        await pushPositionSnapshot(rate: 1.0)
    }
}

// MARK: - iOS logging helpers (file-private)

private extension AVAudioSession.RouteChangeReason {
    /// Stable, case-named label for route logs (the SDK's own description is not).
    nonisolated var logDescription: String {
        switch self {
        case .unknown: "unknown"
        case .newDeviceAvailable: "newDeviceAvailable"
        case .oldDeviceUnavailable: "oldDeviceUnavailable"
        case .categoryChange: "categoryChange"
        case .override: "override"
        case .wakeFromSleep: "wakeFromSleep"
        case .noSuitableRouteForCategory: "noSuitableRouteForCategory"
        case .routeConfigurationChange: "routeConfigurationChange"
        @unknown default: "unknown(\(rawValue))"
        }
    }
}
