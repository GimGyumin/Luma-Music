// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AVFAudio
import Foundation
import OSLog
import UIKit

/// A system audio event in values that can cross to the player actor.
nonisolated enum AudioSessionEvent: Sendable {
    case interruption(type: UInt, reason: UInt?, options: UInt)
    case screenshot
    case routeChange(AVAudioSession.RouteChangeReason, previousOutputs: [AVAudioSession.Port])
    case spatialCapabilitiesChanged
    case mediaServicesReset
}

/// Owns the shared `AVAudioSession`'s configuration, its observers and the interruption state.
///
/// `PlayerService` decides what playback does about an event. This type is deliberately not an actor:
/// `PlayerService` owns the only reference, and cancelling a pause or an activation retry has to take
/// effect in the same step as the transport command that caused it.
nonisolated final class AudioRouteCoordinator {
    var interruption = AudioInterruptionState()

    private var isConfigured = false
    /// Last rate requested from the hardware. Repeating it would renegotiate the route for nothing.
    private(set) var requestedSampleRate: Double?
    private var lastMetadataRefresh = Date.distantPast
    private var activationRetry: Task<Void, Never>?
    private var delayedPause: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    deinit {
        activationRetry?.cancel()
        delayedPause?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: - Session

    /// Configures the category once, then requests a rate and channel count and activates the session.
    /// `retry` runs after a short delay when another app still holds it.
    func activate(
        preferMultichannel: Bool,
        preferredSampleRate: Double?,
        usesAirPlay: Bool,
        retry: @escaping @Sendable () async -> Void
    ) {
        cancelActivationRetry()
        let session = AVAudioSession.sharedInstance()
        do {
            // Re-applying setCategory while audio is running causes audible glitches during
            // app switches. Only configure category/multichannel once; afterwards just
            // re-activate the session (iOS may have deactivated it after an interruption).
            if !isConfigured || session.category != .playback {
                try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
                try session.setSupportsMultichannelContent(true)
                isConfigured = true
                Logger.player.info("[SPATIAL] AVAudioSession configured — longFormAudio + multichannel")
            }
            if let rate = Self.sampleRateToRequest(preferredSampleRate, lastRequested: requestedSampleRate) {
                requestSampleRate(rate, on: session, usesAirPlay: usesAirPlay)
            }
            if !usesAirPlay { requestChannels(preferMultichannel: preferMultichannel, on: session) }
            try session.setActive(true)
        } catch let error as NSError {
            if error.code == -50 {
                // Another app holds the session.
                Logger.player.warning("AVAudioSession setActive Code=-50, retrying in 0.5s")
                activationRetry = Task {
                    do { try await Task.sleep(for: .seconds(0.5)) } catch { return }
                    await retry()
                }
            } else {
                // Category may need a hard reset after media-services reset.
                forgetConfiguration()
                Logger.player.error("Failed to configure AVAudioSession: \(error.logSummary, privacy: .public)")
            }
        }
    }

    /// Re-activates the session as it is. Returns false when that failed and it must be configured again.
    func reactivate(logsFailure: Bool) -> Bool {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            return true
        } catch {
            if logsFailure {
                Logger.player.warning(
                    "[INTERRUPTION] setActive(true) failed: \(error.logSummary, privacy: .public) — resetting category"
                )
            }
            forgetConfiguration()
            return false
        }
    }

    func cancelActivationRetry() {
        activationRetry?.cancel()
        activationRetry = nil
    }

    func forgetConfiguration() {
        isConfigured = false
        requestedSampleRate = nil
    }

    /// Lossless playback requests the master's native rate instead of silently inheriting the previous
    /// track's. The final rate still depends on the route (speaker and AirPods usually cap at 48 kHz).
    static func sampleRateToRequest(_ preferred: Double?, lastRequested: Double?) -> Double? {
        guard let preferred, preferred.isFinite, preferred >= 8_000, preferred != lastRequested else { return nil }
        return preferred
    }

    private func requestSampleRate(_ rate: Double, on session: AVAudioSession, usesAirPlay: Bool) {
        // AirPlay transports the audio at the receiver's negotiated rate (44.1 or 48 kHz),
        // so a hi-res request there can never be honoured: it only makes the session
        // renegotiate the route, which the receiver hears as the music dropping out. The
        // AVPlayer pipeline already carries the source's own rate, so skipping it loses nothing.
        if usesAirPlay {
            Logger.player.info(
                "[SAMPLE-RATE] request skipped on AirPlay route requested=\(Int(rate), privacy: .public)Hz actual=\(Int(session.sampleRate), privacy: .public)Hz"
            )
            return
        }
        do {
            try session.setPreferredSampleRate(rate)
            requestedSampleRate = rate
            Logger.player.info(
                "[SAMPLE-RATE] requested=\(Int(rate), privacy: .public)Hz actual=\(Int(session.sampleRate), privacy: .public)Hz"
            )
        } catch {
            Logger.player.warning(
                "[SAMPLE-RATE] request failed requested=\(Int(rate), privacy: .public)Hz — \(error.logSummary, privacy: .public)"
            )
        }
    }

    private func requestChannels(preferMultichannel: Bool, on session: AVAudioSession) {
        // AirPods report 2 but still render Atmos via Spatial Audio when
        // supportsMultichannelContent is true.
        guard session.maximumOutputNumberOfChannels > 2 else { return }
        // Speakers / HDMI / receiver: request the full bed, or clear a sticky surround
        // preference so stereo tracks don't keep a wide bus.
        let channels = preferMultichannel ? min(session.maximumOutputNumberOfChannels, 8) : 2
        try? session.setPreferredOutputNumberOfChannels(channels)
    }

    // MARK: - Route

    /// Forgets the requested rate when `reason` can change the hardware's native one.
    ///
    /// `.routeConfigurationChange` is posted for ordinary churn, including the sample-rate request
    /// itself; clearing on it made every following track re-request a rate on an unchanged route.
    func routeChanged(_ reason: AVAudioSession.RouteChangeReason) {
        if [.newDeviceAvailable, .oldDeviceUnavailable, .categoryChange, .wakeFromSleep].contains(reason) {
            requestedSampleRate = nil
        }
    }

    /// Route notifications arrive in bursts; metadata is restated at most every three seconds.
    func claimMetadataRefresh(now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(lastMetadataRefresh) >= 3 else { return false }
        lastMetadataRefresh = now
        return true
    }

    // MARK: - Interruption

    func schedulePause(_ pause: @escaping @Sendable () async -> Void) {
        delayedPause?.cancel()
        delayedPause = Task {
            do { try await Task.sleep(for: AudioInterruptionState.pauseGrace) } catch { return }
            await pause()
        }
    }

    func cancelScheduledPause() {
        delayedPause?.cancel()
        delayedPause = nil
    }

    /// The pause is happening now. The scheduled task may be the one running it, so it is not cancelled.
    func markPaused() {
        interruption.markPaused()
        delayedPause = nil
    }

    func listenerPaused() {
        interruption.listenerPaused()
        cancelScheduledPause()
    }

    func resetInterruption() {
        interruption.reset()
        cancelScheduledPause()
    }

    // MARK: - Observers

    /// Starts reporting system audio events. Only the first call has an effect.
    func observe(_ handler: @escaping @Sendable (AudioSessionEvent) -> Void) {
        guard observers.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        add(AVAudioSession.interruptionNotification, object: session) { note in
            guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            handler(.interruption(
                type: type,
                reason: note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt,
                options: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            ))
        }
        add(UIApplication.userDidTakeScreenshotNotification) { _ in handler(.screenshot) }
        add(AVAudioSession.routeChangeNotification, object: session) { note in
            guard let rawReason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
            // AVAudioSessionRouteDescription is not Sendable; take the port types out here.
            let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            handler(.routeChange(reason, previousOutputs: previous?.outputs.map(\.portType) ?? []))
        }
        add(AVAudioSession.spatialPlaybackCapabilitiesChangedNotification) { note in
            let enabled = note.userInfo?[AVAudioSessionSpatialAudioEnabledKey] as? Bool ?? false
            Logger.player.info("[SPATIAL] capabilities changed — enabled=\(enabled, privacy: .public)")
            handler(.spatialCapabilitiesChanged)
        }
        add(AVAudioSession.mediaServicesWereResetNotification) { _ in
            Logger.player.warning("[AUDIO] media services were reset — will reconfigure session")
            handler(.mediaServicesReset)
        }
    }

    private func add(_ name: Notification.Name, object: Any? = nil,
                     _ body: @escaping @Sendable (Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main, using: body))
    }
}
