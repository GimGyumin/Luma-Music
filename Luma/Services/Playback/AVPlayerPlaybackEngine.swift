// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import AVFoundation
import AudioStreaming
import QuartzCore
import OSLog

/// Owns the native queue, observations, buffering and transport. PlayerService owns queue metadata.
/// AVFoundation callbacks emit immutable events; only PlayerService decides a track/quality transition.
nonisolated final class AVPlayerPlaybackEngine: PlaybackEngine, @unchecked Sendable {
    enum Event: Sendable {
        case itemChanged(UInt64)
        case ended(UInt64, ObjectIdentifier, itemTime: Double? = nil)
        case failed(UInt64, ObjectIdentifier, PlaybackFailure)
        case timeControl(UInt64, Int)
        case stalled(UInt64)
        case seekFailed(UInt64, ObjectIdentifier, UInt64)
        case codec(UInt64, ObjectIdentifier, String)
    }
    let lock = NSRecursiveLock()
    // Never issue a transport command synchronously from an AVFoundation KVO stack.
    let observationQueue = DispatchQueue(label: "app.luma.player-observations")
    var player: AVQueuePlayer?
    var queuedItem: AVPlayerItem?
    private var queuedURL: URL?
    var currentHeaders: [String: String] = [:]
    private var queuedHeaders: [String: String] = [:]
    private var spectrumFileURL: URL?
    var currentURL: URL? {
        didSet {
            if oldValue.map(Self.spectrumIdentity) != currentURL.map(Self.spectrumIdentity) {
                spectrumFileURL = nil
            }
        }
    }
    var observedItem: AVPlayerItem?
    var generation: UInt64 = 0
    var statusObservation: NSKeyValueObservation?
    var bufferObservation: NSKeyValueObservation?
    private var timeObservation: NSKeyValueObservation?
    private var currentObservation: NSKeyValueObservation?
    var endObserver: NSObjectProtocol?
    var watchdog: Task<Void, Never>?
    var watchdogID: UInt64 = 0
    var seekDeadline = Date.distantPast
    var handler: (@Sendable (Event) -> Void)?
    var storedVolume: Float = 1
    var intendsToPlay = false
    var seekSequence: UInt64 = 0
    var forwardBuffer: Double = 0
    var pendingSeek: (target: Double, sequence: UInt64)?
    var executingSeek: UInt64?
    private var failedSeek = false
    var formatInspectionTask: Task<Void, Never>?
    var decodedCodec: String?
    var decodedKbps: Int?
    /// Sample rate, depth and channels the decoder reports for the playing item. Cleared whenever
    /// the item changes so a previous track's format can never describe this one.
    var decodedFormat: AudioDeliveryFormat?
    var actualBitrateKbps: Int? { lock.withLock { decodedKbps } }
    var meters: [ObjectIdentifier: NativePlaybackMeterTap] = [:]
    var allowsAudioAnalysis = false
    var promptStartupBuffer: TimeInterval?
    var promptGate = PromptPlaybackGate()
    var qualityReplacement: QualityReplacement?
    var outgoingQualityPlayer: AVQueuePlayer?
    var qualityFadeTask: Task<Void, Never>?
    var qualityFadeProgress: Float = 1
    var qualityPreparationStage = "idle"
    var qualityPreparationDiagnostic: String { lock.withLock { qualityPreparationStage } }

    /// Accessed only under the engine lock; callbacks never invoke transport recursively.
    final class QualityReplacement: @unchecked Sendable {
        let id = UUID()
        let player: AVQueuePlayer
        let item: AVPlayerItem
        let url: URL
        let headers: [String: String]
        let outgoing: PlaybackHandoffAnchor
        let offset: Double
        var seekFinished: Bool?
        var prerollFinished: Bool?
        var losslessCodec: String?
        /// Format description of the replacement item, published once it takes over so the
        /// delivered format follows the quality change instead of describing the old stream.
        var deliveryFormat: AudioDeliveryFormat?
        var inspectionFinished = false
        var inspectionTask: Task<Void, Never>?
        var meter: NativePlaybackMeterTap?
        init(player: AVQueuePlayer, item: AVPlayerItem, url: URL, headers: [String: String], outgoing: PlaybackHandoffAnchor, offset: Double) {
            self.player = player; self.item = item; self.url = url; self.headers = headers
            self.outgoing = outgoing; self.offset = offset
        }
    }

    /// Snapshot for independent analysis of local/cached audio, without installing an audio mix.
    /// Reuse the completed cache file for analysis at the native item's clock.
    /// Never attach a second mixer tap to a gapless item.
    func provideSpectrumFile(_ file: URL, forStream stream: URL) {
        lock.withLock {
            guard file.isFileURL, !stream.isFileURL, let currentURL,
                  Self.spectrumIdentity(currentURL) == Self.spectrumIdentity(stream) else { return }
            spectrumFileURL = file
        }
    }

    /// OpenSubsonic offset requests are slices of the same song. Authentication,
    /// song id, server and format remain part of the identity.
    private static func spectrumIdentity(_ url: URL) -> URL {
        guard !url.isFileURL, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let query = parts.queryItems?.filter { $0.name.lowercased() != "timeoffset" }
        parts.queryItems = query?.isEmpty == true ? nil : query
        return parts.url ?? url
    }

    private static func spectrumOffset(_ url: URL) -> Double {
        guard !url.isFileURL else { return 0 }
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name.lowercased() == "timeoffset" }?.value.flatMap(Double.init) ?? 0
        return value.isFinite ? max(0, value) : 0
    }

    var analysisClock: PlaybackAnalysisClock? {
        lock.withLock {
            guard let player, let item = player.currentItem else { return nil }
            let position = item.currentTime().seconds
            guard position.isFinite else { return nil }
            return PlaybackAnalysisClock(position: position, hostTime: CACurrentMediaTime(),
                itemID: ObjectIdentifier(item), generation: generation, seekSequence: seekSequence,
                playing: intendsToPlay && player.timeControlStatus == .playing && pendingSeek == nil && executingSeek == nil)
        }
    }

    var analysisSource: NativePlaybackAnalysisSource? {
        lock.withLock {
            guard !allowsAudioAnalysis, spectrumFileURL == nil,
                  currentURL?.isFileURL == false, intendsToPlay,
                  pendingSeek == nil, executingSeek == nil,
                  let player, player.timeControlStatus == .playing,
                  let item = observedItem, item === player.currentItem, let url = currentURL else { return nil }
            let position = item.currentTime().seconds
            guard position.isFinite, position >= 0 else { return nil }
            return NativePlaybackAnalysisSource(item: item, url: url, headers: currentHeaders, position: position,
                generation: generation, seekSequence: seekSequence)
        }
    }

    var spectrumSource: PlaybackSpectrumSource? {
        lock.withLock {
            guard intendsToPlay, pendingSeek == nil, executingSeek == nil,
                  let player, player.timeControlStatus == .playing,
                  let item = observedItem, item === player.currentItem,
                  let playingURL = currentURL,
                  let url = playingURL.isFileURL ? playingURL : spectrumFileURL else { return nil }
            let position = item.currentTime().seconds
            guard position.isFinite, position >= 0 else { return nil }
            return PlaybackSpectrumSource(url: url, position: position + Self.spectrumOffset(playingURL),
                itemID: ObjectIdentifier(item), generation: generation, seekSequence: seekSequence)
        }
    }

    var seekSequenceNumber: UInt64 { lock.withLock { seekSequence } }
    var isSeeking: Bool { lock.withLock { pendingSeek != nil || executingSeek != nil } }
    var lastSeekFailed: Bool { lock.withLock { failedSeek } }
    var isReadyForPlayback: Bool { lock.withLock { player?.currentItem?.status == .readyToPlay } }
    var playerIdentity: ObjectIdentifier? { lock.withLock { player.map(ObjectIdentifier.init) } }
    var actualCodec: String? { lock.withLock { decodedCodec } }

    /// What the decoder is delivering right now. `nil` until the item's format description has been
    /// read, and after the item is replaced — the request is not a measurement.
    var actualDeliveryFormat: AudioDeliveryFormat? { lock.withLock { decodedFormat } }

    /// The framework's own reading of what this item received from the network.
    ///
    /// Free to read (it is a snapshot `AVFoundation` keeps) and empty when the item has not
    /// transferred anything yet, which callers must treat as "not measured" rather than as zero
    /// throughput. Read on the main actor because the item APIs this walks are isolated there.
    @MainActor
    func streamObservation() -> MediaStreamObservation? {
        lock.withLock {
            guard let event = player?.currentItem?.accessLog()?.events.last else { return nil }
            return MediaStreamObservation(
                observedBitRateKbps: Self.kbps(event.observedBitrate),
                indicatedBitRateKbps: Self.kbps(event.indicatedBitrate),
                numberOfStalls: event.numberOfStalls,
                mediaRequests: event.numberOfMediaRequests,
                bytesTransferred: event.numberOfBytesTransferred,
                transferDuration: event.transferDuration,
                // Not exposed to Swift on this SDK — absent, not a fabricated count.
                segmentsDownloaded: nil,
                // Host only: `uri` carries the signed stream URL, which must not be published.
                serverHost: event.uri.flatMap { URL(string: $0)?.host }
            )
        }
    }

    /// Only reuse a progressive timeline when the target is already buffered. Otherwise a
    /// growing transcode needs a new server offset, rather than speculative HTTP Range probes.
    func canSeekInBufferedRange(to position: Double) -> Bool {
        lock.withLock {
            guard position.isFinite, position >= 0, let item = player?.currentItem,
                  item.status == .readyToPlay else { return false }
            return item.loadedTimeRanges.contains {
                let range = $0.timeRangeValue
                return position >= range.start.seconds && position < CMTimeRangeGetEnd(range).seconds - 0.1
            }
        }
    }

    var eventHandler: (@Sendable (Event) -> Void)? {
        get { lock.withLock { handler } }
        set { lock.withLock { handler = newValue } }
    }
    var state: AudioPlayerState {
        lock.withLock {
            guard let player else { return .stopped }
            if player.currentItem?.status == .failed { return .error }
            switch player.timeControlStatus {
            case .playing: return .playing
            case .waitingToPlayAtSpecifiedRate: return .bufferring
            case .paused: return .paused
            @unknown default: return .ready
            }
        }
    }
    // AVQueuePlayer may already expose the successor (or nil) before the service
    // commits its title and index. Keep external position reads on the acknowledged item.
    var progress: Double { lock.withLock { Self.finite(observedItem?.currentTime().seconds) } }
    var currentItemProgress: Double? {
        lock.withLock {
            guard let item = observedItem, player?.currentItem === item else { return nil }
            let position = item.currentTime().seconds
            return position.isFinite ? max(0, position) : nil
        }
    }
    var unacknowledgedEndID: ObjectIdentifier? {
        lock.withLock {
            guard let player, let observedItem, observedItem.status == .readyToPlay else { return nil }
            let current = player.currentItem
            // Queue edits can discard our prepared successor just after AVQueuePlayer
            // selects it. The acknowledged item has still ended in that case.
            guard current == nil || (current !== observedItem && queuedItem == nil) else { return nil }
            return ObjectIdentifier(observedItem)
        }
    }
    var duration: Double { lock.withLock { Self.finite(observedItem?.duration.seconds) } }
    var isSeekable: Bool { lock.withLock { player?.currentItem?.duration.isNumeric == true } }
    var volume: Float {
        get { lock.withLock { storedVolume } }
        set { lock.withLock {
            storedVolume = newValue
            applyQualityFadeGainsLocked()
        } }
    }
    var hasCurrentItem: Bool { lock.withLock { player?.currentItem != nil } }
    /// True while an AirPlay receiver is rendering this player's audio.
    ///
    /// The player never enters AVFoundation's external (video) playback mode, so
    /// `AVPlayer.isExternalPlaybackActive` stays false on AirPlay. The receiver is reached through
    /// the long-form audio session route instead, the same way the Music app sends audio.
    var isExternalPlaybackActive: Bool { lock.withLock { player != nil && Self.outputsToAirPlay() } }

    /// Audio-only AirPlay. With `allowsExternalPlayback` true, AVPlayer hands the stream URL to the
    /// receiver as a video session: a Mac receiver then opens its full-screen AirPlay player and
    /// the Mac cannot be used while the song plays. Keeping it false sends decoded audio over the
    /// session's AirPlay 2 route, so a Mac, HomePod or Apple TV only plays the sound.
    static let allowsVideoExternalPlayback = false

    static func outputsToAirPlay() -> Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }
    /// A player parked by `suspendForReuse()` is still alive and healthy, so the next item can
    /// adopt it. A failed item is never adopted: it already belongs to an error path.
    var hasRetainedPlayer: Bool {
        lock.withLock { player != nil && player?.currentItem?.status != .failed }
    }
    var hasSelectedQueuedItem: Bool { lock.withLock { queuedItem != nil && player?.currentItem === queuedItem } }
    var hasQueuedItem: Bool { lock.withLock { queuedItem != nil } }
    var observedItemID: ObjectIdentifier? { lock.withLock { observedItem.map(ObjectIdentifier.init) } }
    var timeControlStatus: AVPlayer.TimeControlStatus { lock.withLock { player?.timeControlStatus ?? .paused } }
    var bufferedDuration: Double {
        lock.withLock {
            guard let item = player?.currentItem else { return 0 }
            return PlaybackBufferPolicy.bufferedAhead(
                position: item.currentTime().seconds,
                ranges: item.loadedTimeRanges.map {
                    ($0.timeRangeValue.start.seconds, $0.timeRangeValue.duration.seconds)
                }
            )
        }
    }
    var isLikelyToKeepUp: Bool { lock.withLock { player?.currentItem?.isPlaybackLikelyToKeepUp ?? false } }
    var isWaitingForMedia: Bool {
        lock.withLock {
            guard intendsToPlay, let player, let item = observedItem, player.currentItem === item,
                  pendingSeek == nil, executingSeek == nil, item.status == .readyToPlay,
                  player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
                  player.reasonForWaitingToPlay != .noItemToPlay else { return false }
            return item.isPlaybackBufferEmpty || !item.isPlaybackLikelyToKeepUp
        }
    }

    func play(url: URL, headers: [String: String]) {
        start(url: url, headers: headers, generation: lock.withLock { generation &+ 1 })
    }

    func start(url: URL, headers: [String: String], generation: UInt64, position: Double = 0,
               paused: Bool = false, reusingPlayer: Bool = false, allowsAudioAnalysis: Bool = false,
               permitsSpatialAudio: Bool = true,
               promptStartupBuffer: TimeInterval? = nil) {
        lock.withLock {
            let retainedPlayer = reusingPlayer ? player : nil
            stopLocked()
            self.generation = generation
            // Per-item audioMix taps force AVQueuePlayer through a separate rendering path
            // at every boundary (measured ~0.2–0.4s with continuous PCM fixtures). Keep the
            // native gapless path unmodified. Analysis remains available outside gapless mode.
            self.allowsAudioAnalysis = allowsAudioAnalysis
            self.promptStartupBuffer = promptStartupBuffer
            intendsToPlay = !paused
            let item = makeMeteredItem(url: url, headers: headers, permitsSpatialAudio: permitsSpatialAudio)
            if let promptStartupBuffer { item.preferredForwardBufferDuration = promptStartupBuffer }
            let player = retainedPlayer ?? AVQueuePlayer()
            player.insert(item, after: nil)
            player.allowsExternalPlayback = Self.allowsVideoExternalPlayback
            player.automaticallyWaitsToMinimizeStalling = true
            player.volume = storedVolume
            player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
            self.player = player
            currentURL = url
            currentHeaders = headers
            observeItem(item, generation: generation)
            observePlayerLocked(player, generation: generation)
            if position > 0 {
                seek(to: position)
            } else if !paused { player.play() }
        }
    }

    func observePlayerLocked(_ player: AVQueuePlayer, generation: UInt64) {
        let emit = handler
        currentObservation = player.observe(\.currentItem, options: [.new]) { _, _ in emit?(.itemChanged(generation)) }
        timeObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            self?.observationQueue.async { [weak self] in
                guard let self else { return }
                let isCurrent = self.lock.withLock {
                    guard self.generation == generation, self.player === player else { return false }
                    if status == .playing {
                        self.promptGate.didStartPlaying()
                        self.bufferObservation?.invalidate()
                        self.bufferObservation = nil
                    }
                    self.attemptPromptStartupLocked()
                    return true
                }
                if isCurrent { emit?(.timeControl(generation, status.rawValue)) }
            }
        }
    }

    @discardableResult func prepareNext(url: URL, headers: [String: String],
                                        permitsSpatialAudio: Bool = true,
                                        forwardBuffer: Double = PreparedNextBufferPolicy.localForwardBufferSeconds) -> Bool {
        lock.withLock {
            guard let player, let current = player.currentItem, current === observedItem else { return false }
            cancelQueuedItemLocked()
            // Preparing a next item opts into continuous playback, including when gapless
            // was enabled during an already-playing item. Never add an analysis mix here.
            let item = Self.makeItem(url: url, headers: headers, permitsSpatialAudio: permitsSpatialAudio)
            // A wireless route has a second buffer outside this process, so the successor is
            // buffered deeper than a local hand-over needs.
            item.preferredForwardBufferDuration = max(0, forwardBuffer)
            guard player.canInsert(item, after: current) else { return false }
            cancelQualityReplacementLocked()
            queuedItem = item
            queuedURL = url
            queuedHeaders = headers
            player.insert(item, after: current)
            return true
        }
    }
    func queue(url: URL, headers: [String: String]) { prepareNext(url: url, headers: headers) }
    func removeFromQueue(url: URL) { lock.withLock { if queuedURL == url { cancelQueuedItemLocked() } } }
    func cancelQueuedItem() { lock.withLock { cancelQueuedItemLocked() } }
    private func cancelQueuedItemLocked() {
        if let item = queuedItem, player?.currentItem !== item {
            meters.removeValue(forKey: ObjectIdentifier(item))?.setActive(false)
            player?.remove(item)
        }
        queuedItem = nil
        queuedURL = nil
        queuedHeaders = [:]
    }

    /// Acknowledge exactly one native handover without restarting the new item.
    func consumeQueuedTransition() -> Bool {
        lock.withLock {
            guard let item = queuedItem, player?.currentItem === item else { return false }
            currentURL = queuedURL
            currentHeaders = queuedHeaders
            queuedHeaders = [:]
            queuedItem = nil; queuedURL = nil
            allowsAudioAnalysis = false
            observeItem(item, generation: generation)
            return true
        }
    }

    /// Manual next uses the already buffered item, just like a natural handover.
    /// A stale URL must not consume a different queued track.
    func advanceToPreparedNext(expectedURL: URL) -> Bool {
        lock.withLock {
            guard let player, let item = queuedItem, queuedURL == expectedURL,
                  item.status != .failed else { return false }
            if player.currentItem !== item {
                guard player.items().contains(where: { $0 === item }) else { return false }
                player.advanceToNextItem()
            }
            guard player.currentItem === item else { return false }
            seekSequence &+= 1
            failedSeek = false
            pendingSeek = nil
            executingSeek = nil
            seekDeadline = .distantPast
            intendsToPlay = true
            player.play()
            return true
        }
    }
    func setForwardBuffer(_ seconds: Double) {
        lock.withLock {
            forwardBuffer = seconds
            player?.currentItem?.preferredForwardBufferDuration = seconds
        }
    }

    /// The forward-buffer target currently applied to the playing item. Exposed for the
    /// lossless-handoff test: adopting the replacement must not reset the network cushion.
    var preferredForwardBufferSeconds: Double { lock.withLock { forwardBuffer } }
    func pause() { lock.withLock { cancelQualityReplacementLocked(); finishQualityFadeLocked(); intendsToPlay = false; stopWatchdogLocked(); player?.pause() } }

    /// Park the player between tracks on a wireless route.
    ///
    /// `stop()` releases the `AVQueuePlayer`. On AirPlay that object owns the external playback
    /// session, so releasing it at every track boundary makes the receiver drop the stream and
    /// negotiate a new one — heard as "the music cuts out and starts again". Parking keeps the
    /// object (and its session) alive but silent; the next `start(reusingPlayer: true)` replaces
    /// its items in place. Nothing here publishes state: PlayerService still owns transport.
    func suspendForReuse() {
        lock.withLock {
            guard player != nil else { return }
            cancelQualityReplacementLocked()
            finishQualityFadeLocked()
            stopWatchdogLocked()
            intendsToPlay = false
            promptGate.reset(armed: false)
            bufferObservation?.invalidate(); bufferObservation = nil
            seekDeadline = .distantPast
            player?.pause()
        }
    }
    func resume() { lock.withLock { intendsToPlay = true; if pendingSeek == nil && executingSeek == nil { player?.play() } } }
    func seek(to time: Double) {
        lock.withLock {
            guard time.isFinite, let player, let item = player.currentItem else { return }
            cancelQualityReplacementLocked()
            finishQualityFadeLocked()
            seekSequence &+= 1
            failedSeek = false
            executingSeek = nil
            // A cold range seek is a fresh buffer acquisition. Re-arm the same bounded
            // startup gate used for the first play, while keeping automatic stall waiting.
            pendingSeek = (max(0, time), seekSequence)
            promptGate.reset(armed: supportsPromptPlayback)
            seekDeadline = Date().addingTimeInterval(currentURL?.isFileURL == true ? 12 : 30)
            player.pause()
            armPromptPlaybackLocked(item, generation: generation)
            item.cancelPendingSeeks()
            issuePendingSeekLocked()
        }
    }

    func issuePendingSeekLocked() {
        guard let pending = pendingSeek, let player, let item = player.currentItem,
              item.status == .readyToPlay else { return }
        pendingSeek = nil
        executingSeek = pending.sequence
        let generation = generation
        item.preferredForwardBufferDuration = 0
        let local = currentURL?.isFileURL == true
        let tolerance = local ? CMTime.zero : CMTime(seconds: 1, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: pending.target, preferredTimescale: 600),
                    toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self, weak player, weak item] finished in
            guard let self, let player, let item else { return }
            self.lock.withLock {
                guard self.generation == generation, self.seekSequence == pending.sequence,
                      self.player === player, player.currentItem === item else { return }
                self.executingSeek = nil
                self.seekDeadline = .distantPast
                item.preferredForwardBufferDuration = self.forwardBuffer
                let landed = item.currentTime().seconds
                guard finished, landed.isFinite, abs(landed - pending.target) <= (local ? 0.15 : 1.1) else {
                    // A failed range seek must not resume the old position or replay from zero.
                    player.pause()
                    self.failedSeek = true
                    self.handler?(.seekFailed(generation, ObjectIdentifier(item), pending.sequence))
                    return
                }
                if self.intendsToPlay {
                    player.play()
                    self.attemptPromptStartupLocked()
                } else { player.pause() }
            }
        }
    }
    func stop() { lock.withLock { stopLocked() } }

    func stopLocked() {
        cancelQualityReplacementLocked()
        finishQualityFadeLocked()
        stopWatchdogLocked()
        generation &+= 1
        seekSequence &+= 1
        failedSeek = false
        pendingSeek = nil
        executingSeek = nil
        forwardBuffer = 0
        intendsToPlay = false
        allowsAudioAnalysis = false
        promptStartupBuffer = nil
        promptGate.reset(armed: false)
        currentObservation?.invalidate(); currentObservation = nil
        timeObservation?.invalidate(); timeObservation = nil
        statusObservation?.invalidate(); statusObservation = nil
        bufferObservation?.invalidate(); bufferObservation = nil
        formatInspectionTask?.cancel(); formatInspectionTask = nil
        decodedCodec = nil
        decodedKbps = nil
        decodedFormat = nil
        for meter in meters.values { meter.setActive(false) }
        meters.removeAll()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil; observedItem = nil
        player?.pause()
        let removedItems = player?.items() ?? []
        for item in removedItems { item.cancelPendingSeeks() }
        if !removedItems.isEmpty {
            // `asset` is MainActor-isolated in the current SDK. Stop transport now,
            // then cancel loading only on these removed items, never a replacement.
            Task { @MainActor in
                for item in removedItems { item.asset.cancelLoading() }
            }
        }
        player?.removeAllItems(); player = nil
        queuedItem = nil; queuedURL = nil; currentURL = nil
        currentHeaders = [:]; queuedHeaders = [:]
        seekDeadline = .distantPast
    }

    deinit { stopLocked() }
}
