// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AVFoundation
import AudioStreaming
import QuartzCore

/// `PlaybackEngine` backed by the AudioStreaming `AudioPlayer`.
///
/// Owns buffer tuning and the dependency's lifetime. A stopped instance is retired before
/// the next explicit play so asynchronous cleanup cannot erase a new track's queue.
nonisolated final class AudioStreamingPlayerEngine: AudioStreamingPlaybackEngine, AudioGraphHosting, @unchecked Sendable {

    /// Start with two seconds of decoded audio, then continue filling the 30-second reservoir.
    /// A real underrun requires five seconds before resuming, keeping fast startup separate
    /// from recovery hysteresis. These are decoded durations, not wall-clock latency promises.
    /// A 0.75s experiment did not lower first-audio latency on device (4.4–10.2s, network
    /// dominated) and was reverted rather than kept unverified.
    nonisolated static let defaultConfiguration = AudioPlayerConfiguration(
        flushQueueOnSeek: true,
        bufferSizeInSeconds: 30,
        secondsRequiredToStartPlaying: 2,
        gracePeriodAfterSeekInSeconds: 1,
        secondsRequiredToStartPlayingAfterBufferUnderrun: 5,
        enableLogs: false
    )

    private let playerLock = NSRecursiveLock()
    private var storedPlayer: AudioPlayer?
    private let configuration: AudioPlayerConfiguration
    private weak var callbackDelegate: AudioPlayerDelegate?
    private var needsReplacement = false
    /// A stopped player kept for a moment so its queued cleanup can run and so the next
    /// player is never allocated at the same address (`playerIdentity` must change).
    private var retiredPlayer: AudioPlayer?
    private var filters: [String: FilterCallback] = [:]
    private var pendingNodes: [AVAudioNode] = []
    private var storedVolume: Float = 1
    private var trackGain: Float = 1
    private var visualizationRevision: UInt64 = 0
    /// The beat meter's mixer tap is the only frame filter; it is installed only while a
    /// visible view listens (`PlaybackBeatMeter.analysisActivityChanged`).
    private var beatMeterTapEnabled = false

    var analysisClock: PlaybackAnalysisClock? {
        playerLock.withLock {
            guard let player = storedPlayer else { return nil }
            return PlaybackAnalysisClock(position: player.progress, hostTime: CACurrentMediaTime(),
                itemID: ObjectIdentifier(player), generation: visualizationRevision, seekSequence: 0,
                playing: player.state == .playing)
        }
    }

    var playerIdentity: ObjectIdentifier? { playerLock.withLock { storedPlayer.map(ObjectIdentifier.init) } }
    var isMixingTransition: Bool { playerLock.withLock { storedPlayer?.isMixingTransition == true } }
    var inputBitrateKbps: Int? {
        guard let (_, bits) = playerLock.withLock({ storedPlayer?.playingInputFormat }) else { return nil }
        return AVPlayerPlaybackEngine.kbps(bits)
    }

    var actualDeliveryFormat: AudioDeliveryFormat? {
        guard let (format, bits) = playerLock.withLock({ storedPlayer?.playingInputFormat }) else { return nil }
        return AudioDeliveryFormat(format: format, bitRateKbps: AVPlayerPlaybackEngine.kbps(bits))
    }

    init(configuration: AudioPlayerConfiguration = AudioStreamingPlayerEngine.defaultConfiguration) {
        self.configuration = configuration
    }

    /// Native playback and idle browsing must not allocate the fallback engine's PCM
    /// reservoir, audio graph and networking client. Configuration is retained until play.
    private func playerForPlaybackLocked() -> AudioPlayer {
        if let storedPlayer { return storedPlayer }
        let player = AudioPlayer(configuration: configuration)
        player.volume = storedVolume
        installBeatMeterFilterLocked(on: player)
        for (name, filter) in filters { player.frameFiltering.add(entry: name, filter: filter) }
        if !pendingNodes.isEmpty { player.attach(nodes: pendingNodes) }
        pendingNodes.removeAll()
        player.delegate = callbackDelegate
        storedPlayer = player
        retiredPlayer = nil
        needsReplacement = false
        return player
    }

    private func installBeatMeterFilterLocked(on player: AudioPlayer) {
        guard beatMeterTapEnabled else { return }
        player.frameFiltering.add(entry: PlaybackBeatMeter.filterName) { [weak mixer = player.mainMixerNode] buffer, when in
            PlaybackBeatMeter.enqueue(buffer: buffer, when: when, outputLatency: mixer?.outputPresentationLatency ?? 0)
        }
    }

    /// Adds or removes the beat meter's mixer tap on the live player.
    func setBeatMeterTapEnabled(_ enabled: Bool) {
        playerLock.withLock {
            guard enabled != beatMeterTapEnabled else { return }
            beatMeterTapEnabled = enabled
            guard let player = storedPlayer else { return }
            player.frameFiltering.remove(entry: PlaybackBeatMeter.filterName)
            installBeatMeterFilterLocked(on: player)
        }
    }

    /// Engine callbacks (state changes, EOF, errors). Owned here, wired by `PlayerService`.
    var delegate: AudioPlayerDelegate? {
        get { playerLock.withLock { callbackDelegate } }
        set { playerLock.withLock {
            callbackDelegate = newValue
            if !needsReplacement { storedPlayer?.delegate = newValue }
        } }
    }

    func ownsCallbacks(from player: AudioPlayer) -> Bool {
        playerLock.withLock { !needsReplacement && storedPlayer === player }
    }

    func resetAfterMediaServicesReset() {
        playerLock.withLock {
            pendingNodes.removeAll()
            if storedPlayer != nil { replacePlayer(preserveNodes: false) }
        }
    }

    /// AudioPlayer.stop() schedules source cleanup asynchronously. Reusing that instance
    /// immediately lets its old cleanup erase the new entry, leaving every retry at zero.
    /// A stopped/failed instance is retired; queued gapless entries keep the current one.
    private func replacePlayer(preserveNodes: Bool) {
        guard let old = storedPlayer else { return }
        old.delegate = nil
        let volume = old.volume
        old.stop()
        let nodes = preserveNodes ? old.customAttachedNodes : []
        for node in nodes { old.detach(node: node) }
        old.frameFiltering.remove(entry: PlaybackBeatMeter.filterName)
        let replacement = AudioPlayer(configuration: configuration)
        replacement.volume = volume
        installBeatMeterFilterLocked(on: replacement)
        for (name, filter) in filters { replacement.frameFiltering.add(entry: name, filter: filter) }
        if !nodes.isEmpty { replacement.attach(nodes: nodes) }
        replacement.delegate = callbackDelegate
        storedPlayer = replacement
        needsReplacement = false
    }

    // MARK: - PlaybackEngine

    var state: AudioPlayerState { playerLock.withLock { storedPlayer?.state ?? (needsReplacement ? .stopped : .ready) } }
    var progress: Double { playerLock.withLock { storedPlayer?.progress ?? 0 } }
    var duration: Double { playerLock.withLock { storedPlayer?.duration ?? 0 } }
    var isSeekable: Bool { playerLock.withLock { storedPlayer?.isSeekable ?? false } }

    var volume: Float {
        get { playerLock.withLock { storedPlayer?.volume ?? storedVolume } }
        set { playerLock.withLock { storedVolume = newValue; storedPlayer?.volume = newValue } }
    }

    func play(url: URL, headers: [String: String]) {
        play(url: url, headers: headers, capturesTransitionAnalysis: false)
    }

    func play(url: URL, headers: [String: String], capturesTransitionAnalysis: Bool) {
        playerLock.withLock {
            visualizationRevision &+= 1
            if needsReplacement || storedPlayer?.state == .error { replacePlayer(preserveNodes: true) }
            playerForPlaybackLocked().play(url: url, headers: headers, playbackGain: trackGain,
                                           capturesTransitionAnalysis: capturesTransitionAnalysis)
        }
    }

    func queue(url: URL, headers: [String: String]) {
        playerLock.withLock { playerForPlaybackLocked().queue(url: url, headers: headers) }
    }

    func queue(url: URL, headers: [String: String], transition: PCMTransition?, gain: Float,
               capturesTransitionAnalysis: Bool = false) {
        playerLock.withLock {
            playerForPlaybackLocked().queue(url: url, headers: headers, transition: transition, playbackGain: gain,
                                            capturesTransitionAnalysis: capturesTransitionAnalysis)
        }
    }

    func overlappedHeadDuration(for url: URL) -> TimeInterval {
        playerLock.withLock { storedPlayer?.overlappedHeadDuration(for: url) ?? 0 }
    }

    func setTransitionAnalysisEnabled(_ enabled: Bool, expectedURL: URL) {
        playerLock.withLock { storedPlayer?.setPlayingTransitionAnalysisEnabled(enabled, expectedURL: expectedURL) }
    }

    func transitionAnalysis(outgoingURL: URL, incomingURL: URL) -> PCMTransitionAnalysis? {
        playerLock.withLock {
            storedPlayer?.transitionAnalysis(outgoingURL: outgoingURL, incomingURL: incomingURL)
        }
    }

    func applyAnalyzedTransition(_ transition: PCMTransition, outgoingID: AudioEntryId, incomingID: AudioEntryId) -> Bool {
        playerLock.withLock {
            storedPlayer?.applyAnalyzedTransition(transition, outgoingID: outgoingID, incomingID: incomingID) ?? false
        }
    }

    func setTrackGain(_ gain: Float, updateCurrent: Bool) {
        playerLock.withLock {
            trackGain = gain
            if updateCurrent { storedPlayer?.updatePlayingGain(gain) }
        }
    }

    func removeFromQueue(url: URL) {
        playerLock.withLock { storedPlayer?.removeFromQueue(url: url) }
    }

    /// Retires the stopped player at once instead of at the next streaming `play`. Otherwise,
    /// after one streamed track, the 30 s PCM ring (~10 MB), the AVAudioEngine graph and the
    /// networking session stayed alive through native playback, idle time and browsing.
    /// `play` / `queue` build a fresh player (with these nodes, filters and volume) on demand.
    func stop() {
        playerLock.withLock {
            guard !needsReplacement else { return }
            needsReplacement = true
            guard let old = storedPlayer else { return }
            old.delegate = nil
            old.stop()
            let nodes = old.customAttachedNodes
            for node in nodes { old.detach(node: node) }
            pendingNodes = nodes + pendingNodes.filter { pending in !nodes.contains { $0 === pending } }
            old.frameFiltering.remove(entry: PlaybackBeatMeter.filterName)
            storedVolume = old.volume
            storedPlayer = nil
            retiredPlayer = old
            let retiredID = ObjectIdentifier(old)
            old.sourceQueue.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.releaseRetiredPlayer(retiredID)
            }
        }
    }
    private func releaseRetiredPlayer(_ id: ObjectIdentifier) {
        // Take it out under the lock, but let its deinit (which stops the output unit) run
        // after the lock is released.
        let released: AudioPlayer? = playerLock.withLock {
            guard let retired = retiredPlayer, ObjectIdentifier(retired) == id else { return nil }
            retiredPlayer = nil
            return retired
        }
        withExtendedLifetime(released) {}
    }

    func pause() { playerLock.withLock { visualizationRevision &+= 1; storedPlayer?.pause() } }
    func resume() { playerLock.withLock { storedPlayer?.resume() } }
    func seek(to time: Double) { playerLock.withLock { visualizationRevision &+= 1; storedPlayer?.seek(to: time) } }

    func recoverQueuedTransitionIfNeeded() {
        playerLock.withLock {
            guard let player = storedPlayer else { return }
            switch player.state {
            case .paused:
                player.resume()
            case .bufferring:
                // `AudioPlayer.resume()` is deliberately a no-op unless its private state is
                // `.paused`. Wake a queued hand-off without replacing its buffered entry.
                player.pause()
                player.resume()
            default:
                break
            }
        }
    }

    // MARK: - AudioGraphHosting

    func attach(node: AVAudioNode) {
        playerLock.withLock {
            if let storedPlayer { storedPlayer.attach(node: node) }
            else if !pendingNodes.contains(where: { $0 === node }) { pendingNodes.append(node) }
        }
    }

    func addFrameFilter(named name: String, filter: @escaping FilterCallback) {
        // Replacing an existing entry keeps the "install once" behaviour the beat meter relies on.
        playerLock.withLock {
            filters[name] = filter
            storedPlayer?.frameFiltering.remove(entry: name)
            storedPlayer?.frameFiltering.add(entry: name, filter: filter)
        }
    }

    func removeFrameFilter(named name: String) {
        playerLock.withLock {
            filters[name] = nil
            storedPlayer?.frameFiltering.remove(entry: name)
        }
    }
}
