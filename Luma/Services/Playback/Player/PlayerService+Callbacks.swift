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
    // MARK: - Delegate callbacks

    /// Diagnostic only. A transient underrun cannot change delivery policy.
    func handleBufferUnderrun(expectedContext: PlaybackContext? = nil) async {
        guard expectedContext == nil || expectedContext == playbackContext else { return }
        guard !systemPlayback.isActive, !isTrackTransitionPending,
              seekState == .idle, Date() >= systemPlayback.seekSettleDeadline else { return }
        underrunCountForCurrentTrack += 1
        telemetry.noteUnderrun()
    }

    func handleAudioStateChanged(_ newState: AudioPlayerState, expectedContext: PlaybackContext? = nil) async {
        if Self.playbackTraceEnabled {
            let snapshot = await MainActor.run { (state.playbackState, state.position) }
            print("[PB-TRACE] audio callback new=\(newState) ui=\(snapshot.0) uiPos=\(String(format: "%.2f", snapshot.1)) engine=\(engine.progress)")
        }
        guard expectedContext == nil || expectedContext == playbackContext else { return }
        // AudioStreaming can deliver queued callbacks after a switch to AVPlayer.
        // Those callbacks must never consume the system player's pending restore.
        guard !systemPlayback.isActive, !isTrackTransitionPending, engine.state == newState else { return }
        let epoch = playbackEpoch
        let context = playbackContext
        switch newState {
        case .bufferring:
            // The stream is underrunning. Release optional full-file transfers so they
            // cannot keep competing with the request that must refill the reservoir.
            cancelPendingCacheDownload()
            await publishEngineWaiting()
        case .playing:
            if let requested = systemPlayback.transitionRequestedAt {
                systemPlayback.transitionRequestedAt = nil
                Logger.player.info("[TRANSITION-TIMING] AudioStreaming playback began \(Int(Date().timeIntervalSince(requested) * 1000), privacy: .public)ms after request")
            }
            let parsedDuration = engineDuration()
            let knownDuration = await MainActor.run { state.duration }
            let seekable = engineIsSeekable() || (parsedDuration <= 0 && knownDuration > 0)
            await MainActor.run { state.isSeekable = seekable }
            // The engine produced its first sample: this is AudioStreaming's half of the
            // "audio is really flowing" confirmation. A fresh play is published as `.loading`,
            // and this is what ends it — never the pause/stop control, because nothing was
            // playable before this point.
            await publishEnginePlaybackConfirmation()
            guard epoch == playbackEpoch, !systemPlayback.isActive,
                  !isTrackTransitionPending, engine.state == .playing else { return }
            guard let info = pendingRestoreInfo else { break }
            // Some remote streams produce samples before AudioStreaming can seek.
            // Dropping the restore at that point silently replays the song from zero.
            // Let AVPlayer open and seek the same source with the restore still armed.
            if info.seekTime > 1, !engineIsSeekable(), let original = currentSource {
                let source = await positionable(original, at: info.seekTime)
                guard epoch == playbackEpoch, currentSource?.url == original.url else { return }
                if source.url != original.url { await replaceCurrentSource(source) }
                seekState = .settling(target: info.seekTime, deadline: Date().addingTimeInterval(positionStartAllowance))
                lastObservedEngineProgress = info.seekTime
                startEnginePlayback(
                    url: source.url,
                    headers: source.customHeaders,
                    useSystemPlayer: true
                )
                return
            }
            pendingRestoreInfo = nil
            if engineIsSeekable() && info.seekTime > 1 {
                seekEngine(to: info.seekTime)
            }
            guard info.pause else {
                isRestoringSession = false
                break
            }
            restorePauseTask = Task {
                try? await Task.sleep(for: .milliseconds(150))
                guard contextIsCurrent(context) else { return }
                restorePauseTask = nil
                pauseEngine()
                setEngineVolume(restoredVolume)
                isMutedForRestore = false
                guard await commitPresentation(context, { state in state.playbackState = .paused; return true }) else { return }
                stopProgressTimer()
                isRestoringSession = false
                Logger.player.info("[RESTORE] seek landed — paused")
            }
        case .error:
            // The dependency queues a status callback before its typed error callback.
            // Coalesce them without replacing the real cause with a fabricated timeout.
            engineFailureTask?.cancel()
            engineFailureTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                await self?.handleAudioError(.other, expectedContext: context)
            }
        default:
            break
        }
    }

    func handleAudioError(_ error: AudioPlayerError, expectedContext: PlaybackContext? = nil) async {
        let context = expectedContext ?? playbackContext
        guard contextIsCurrent(context), !systemPlayback.isActive,
              !isTrackTransitionPending, engine.state == .error else { return }
        // A status-only fallback may itself own engineFailureTask. Commit before cancelling it.
        let pending = engineFailureTask
        engineFailureTask = nil
        // A real typed error owns recovery now. Otherwise the delayed generic
        // callback can mark the same command terminal while re-resolution awaits.
        if error != .other { pending?.cancel() }
        let failure = PlaybackFailure.classify(error)
        recordPlaybackDiagnostic(event: "error", source: "AudioStreaming", error: failure)
        guard failure.kind != .cancelled else { pending?.cancel(); return }
        switch failure.kind {
        case .decoding: DiagnosticsCenter.shared.report(.audioBuffer)
        case .session: DiagnosticsCenter.shared.report(.audioState)
        case .unsupported: DiagnosticsCenter.shared.report(.audioRenderer)
        default: break
        }
        let liveStation = await MainActor.run { state.isLiveStream ? state.currentRadio?.name : nil }
        guard context == playbackContext else { pending?.cancel(); return }
        if let liveStation {
            await handleLiveStreamFailure(stationName: liveStation, error: failure)
        } else if !(await recoverFailedCachedPlayback(context: context)),
                  !(await recoverRemoteAudioFailure(failure, context: context)) {
            await finishPlaybackFailure(.playbackFailed(failure), context: context)
        }
        pending?.cancel()
    }
}
