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

nonisolated extension AVPlayerPlaybackEngine {
    /// Prepare a second, silent decoder while the current stream continues. The returned token
    /// carries no authority to publish state: PlayerService revalidates the network and command.
    func prepareLosslessReplacement(url: URL, headers: [String: String], timelineOffset: Double,
                                    permitsSpatialAudio: Bool = true) async -> UUID? {
        let replacement: QualityReplacement? = lock.withLock {
            cancelQualityReplacementLocked()
            guard intendsToPlay, !isSeeking, queuedItem == nil, timelineOffset.isFinite,
                  let player, let item = player.currentItem,
                  player.timeControlStatus == .playing, !Self.outputsToAirPlay() else { return nil }
            let nextItem = Self.makeItem(url: url, headers: headers, permitsSpatialAudio: permitsSpatialAudio)
            nextItem.preferredForwardBufferDuration = 5
            let next = AVQueuePlayer(playerItem: nextItem)
            next.volume = 0
            next.allowsExternalPlayback = false
            next.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
            let prepared = QualityReplacement(player: next, item: nextItem, url: url, headers: headers,
                                               outgoing: handoffAnchorLocked(for: item), offset: timelineOffset)
            qualityReplacement = prepared
            qualityPreparationStage = "loading"
            return prepared
        }
        guard let replacement else { return nil }
        let id = replacement.id
        return await withTaskCancellationHandler {
            var retained = false
            defer { if !retained { cancelQualityReplacement(id: id) } }
            let deadline = ContinuousClock.now.advanced(by: .seconds(12))
            do {
                // Poll only this bounded preparation, not the normal playback loop.
                while !lock.withLock({ replacement.player.status == .readyToPlay && replacement.item.status == .readyToPlay }) {
                    try await waitForQualityReplacement(id, deadline: deadline)
                }
                // Install the analysis tap while this decoder is still silent. Attaching an
                // audio mix after the audible handoff can rebuild its rendering pipeline.
                await MainActor.run {
                    self.lock.withLock {
                        guard self.replacementIsCurrentLocked(id), self.allowsAudioAnalysis,
                              let meter = NativePlaybackMeterTap(trackMix: true) else { return }
                        let trackID: CMPersistentTrackID
                        if #available(iOS 27, macOS 27, *) {
                            trackID = AVAudioMixInputParametersTrackID.mixID.rawValue
                        } else if let track = replacement.item.tracks.first?.assetTrack {
                            trackID = track.trackID
                        } else { return }
                        meter.setActive(false)
                        meter.attach(to: replacement.item, trackID: trackID)
                        replacement.meter = meter
                    }
                }
                let started = lock.withLock { () -> Bool in
                    guard replacementIsCurrentLocked(id), let outgoing = player?.currentItem else { return false }
                    let target = outgoing.currentTime().seconds + replacement.offset
                    guard target.isFinite, target >= 0 else { return false }
                    qualityPreparationStage = "seeking"
                    replacement.player.seek(to: CMTime(seconds: target, preferredTimescale: 44_100),
                                            toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                        self?.lock.withLock {
                            guard self?.qualityReplacement?.id == id else { return }
                            replacement.seekFinished = finished
                            self?.qualityPreparationStage = finished ? "seek_ready" : "seek_failed"
                        }
                    }
                    return true
                }
                guard started else { return nil }
                while lock.withLock({ replacement.seekFinished == nil }) {
                    try await waitForQualityReplacement(id, deadline: deadline)
                }
                guard lock.withLock({ replacement.seekFinished == true && replacementIsCurrentLocked(id) }) else { return nil }
                lock.withLock {
                    guard replacementIsCurrentLocked(id), replacement.player.status == .readyToPlay else { return }
                    replacement.player.preroll(atRate: 1) { [weak self] finished in
                        self?.lock.withLock {
                            guard self?.qualityReplacement?.id == id else { return }
                            replacement.prerollFinished = finished
                            self?.qualityPreparationStage = finished ? "preroll_ready" : "preroll_failed"
                        }
                    }
                    replacement.inspectionTask = Task { [weak self] in
                        let asset = await MainActor.run { replacement.item.asset }
                        let tracks = try? await asset.loadTracks(withMediaType: .audio)
                        let descriptions = try? await tracks?.first?.load(.formatDescriptions)
                        let bits = (try? await tracks?.first?.load(.estimatedDataRate)).map(Double.init) ?? 0
                        var delivery: AudioDeliveryFormat?
                        let codec = descriptions?.first.flatMap { description -> String? in
                            guard let format = CMAudioFormatDescriptionGetStreamBasicDescription(description) else { return nil }
                            delivery = AudioDeliveryFormat(format: format.pointee, bitRateKbps: Self.kbps(bits))
                            return delivery?.codec
                        }
                        self?.lock.withLock {
                            guard self?.qualityReplacement?.id == id else { return }
                            replacement.losslessCodec = codec.flatMap { ["FLAC", "ALAC", "PCM"].contains($0) ? $0 : nil }
                            replacement.deliveryFormat = delivery
                            replacement.inspectionFinished = true
                        }
                    }
                }
                while lock.withLock({ replacement.prerollFinished == nil || !replacement.inspectionFinished }) {
                    try await waitForQualityReplacement(id, deadline: deadline)
                }
                let warmed = lock.withLock { () -> Bool in
                    guard replacementIsCurrentLocked(id), replacement.prerollFinished == true,
                          replacement.losslessCodec != nil else { return false }
                    // Preroll alone can stop filling while paused. Let the silent decoder run
                    // until it has buffered the outgoing stream's *current* position as well.
                    qualityPreparationStage = "buffering"
                    replacement.player.play()
                    return true
                }
                guard warmed else { return nil }
                while !lock.withLock({
                    guard let outgoing = player?.currentItem else { return false }
                    return replacement.player.timeControlStatus == .playing
                        && bufferedAhead(replacement.item, at: outgoing.currentTime().seconds + replacement.offset) >= 2
                }) {
                    try await waitForQualityReplacement(id, deadline: deadline)
                }
                let synchronized = lock.withLock { () -> Bool in
                    qualityPreparationStage = "preroll=\(String(describing: replacement.prerollFinished)) codec=\(replacement.losslessCodec ?? "unavailable")"
                    guard replacementIsCurrentLocked(id), replacement.prerollFinished == true,
                          replacement.losslessCodec != nil, let outgoing = player?.currentItem else { return false }
                    let position = outgoing.currentTime().seconds + replacement.offset
                    qualityPreparationStage += " buffer_s=\(bufferedAhead(replacement.item, at: position))"
                    guard bufferedAhead(replacement.item, at: position) >= 2 else { return false }
                    // Apple's synchronized-rate API requires automatic waiting to be disabled.
                    // Preroll and the loaded-range check above supply the data before the clock moves.
                    replacement.player.automaticallyWaitsToMinimizeStalling = false
                    replacement.player.setRate(1, time: CMTime(seconds: position, preferredTimescale: 44_100),
                                               atHostTime: CMClockGetTime(CMClockGetHostTimeClock()))
                    qualityPreparationStage = "synchronizing"
                    return true
                }
                guard synchronized else { return nil }
                var stableSamples = 0
                while stableSamples < 4 {
                    try await waitForQualityReplacement(id, deadline: deadline)
                    stableSamples = lock.withLock {
                        replacementIsAlignedLocked(id) ? stableSamples + 1 : 0
                    }
                }
                retained = true
                lock.withLock { qualityPreparationStage = "ready" }
                return id
            } catch { return nil }
        } onCancel: { [weak self] in self?.cancelQualityReplacement(id: id) }
    }

    private func waitForQualityReplacement(_ id: UUID, deadline: ContinuousClock.Instant) async throws {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline, lock.withLock({ replacementIsCurrentLocked(id) }) else {
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(30))
    }

    private func replacementIsCurrentLocked(_ id: UUID) -> Bool {
        guard let replacement = qualityReplacement, replacement.id == id,
              let item = player?.currentItem else { return false }
        return handoffAnchorLocked(for: item) == replacement.outgoing && intendsToPlay && !isSeeking && queuedItem == nil
            && player?.timeControlStatus == .playing && !Self.outputsToAirPlay()
            && replacement.item.status != .failed
    }

    private func handoffAnchorLocked(for item: AVPlayerItem) -> PlaybackHandoffAnchor {
        PlaybackHandoffAnchor(item: ObjectIdentifier(item), generation: generation, seekSequence: seekSequence)
    }

    func bufferedAhead(_ item: AVPlayerItem, at position: Double) -> Double {
        PlaybackBufferPolicy.bufferedAhead(position: position, ranges: item.loadedTimeRanges.map {
            ($0.timeRangeValue.start.seconds, $0.timeRangeValue.duration.seconds)
        })
    }

    private func replacementIsAlignedLocked(_ id: UUID) -> Bool {
        guard replacementIsCurrentLocked(id), let replacement = qualityReplacement,
              let outgoing = player?.currentItem, replacement.player.timeControlStatus == .playing else { return false }
        let target = outgoing.currentTime().seconds + replacement.offset
        return abs(replacement.item.currentTime().seconds - target) <= 0.025
            && bufferedAhead(replacement.item, at: target) >= 1.5
    }

    /// Synchronous adoption lets PlayerService change the source and absolute-clock offset in
    /// the same actor turn. Both decoders are already moving; an 80 ms linear blend avoids a click.
    func commitLosslessReplacement(_ id: UUID) -> Bool {
        lock.withLock {
            guard replacementIsAlignedLocked(id), let replacement = qualityReplacement,
                  let outgoing = player else { return false }
            let retainedGeneration = generation
            let analysis = allowsAudioAnalysis
            let retainedForwardBuffer = forwardBuffer
            qualityReplacement = nil
            player = nil // Detach without stopping the audible outgoing decoder.
            stopLocked()
            generation = retainedGeneration
            forwardBuffer = retainedForwardBuffer
            player = replacement.player
            currentURL = replacement.url
            currentHeaders = replacement.headers
            intendsToPlay = true
            allowsAudioAnalysis = analysis
            // Keep the cushion PlayerService set for this stream. A hand-off is not a new
            // playback decision: resetting it to 5 s here was never followed by another
            // `.playing` event, so a lossless upgrade on a slow route stayed shallow.
            if retainedForwardBuffer > 0 {
                replacement.item.preferredForwardBufferDuration = retainedForwardBuffer
            }
            replacement.player.automaticallyWaitsToMinimizeStalling = true
            replacement.player.allowsExternalPlayback = Self.allowsVideoExternalPlayback
            if let meter = replacement.meter { meters[ObjectIdentifier(replacement.item)] = meter }
            observeItem(replacement.item, generation: generation)
            observePlayerLocked(replacement.player, generation: generation)
            decodedCodec = replacement.losslessCodec
            decodedKbps = replacement.deliveryFormat?.estimatedBitRateKbps
            decodedFormat = replacement.deliveryFormat
            outgoingQualityPlayer = outgoing
            qualityFadeProgress = 0
            qualityFadeTask = Task { [weak self] in
                let start = ContinuousClock.now
                while !Task.isCancelled {
                    guard let self else { return }
                    let done = self.lock.withLock {
                        guard self.outgoingQualityPlayer === outgoing else { return true }
                        let elapsed = RuntimeDiagnostics.milliseconds(start.duration(to: .now))
                        let fraction = min(1, Float(elapsed) / 80)
                        self.qualityFadeProgress = fraction
                        self.applyQualityFadeGainsLocked()
                        if fraction >= 1 { self.finishQualityFadeLocked(); return true }
                        return false
                    }
                    if done { return }
                    do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
                }
            }
            return true
        }
    }

    func cancelQualityReplacement(id: UUID? = nil) {
        lock.withLock {
            guard id == nil || qualityReplacement?.id == id else { return }
            cancelQualityReplacementLocked()
        }
    }

    func invalidateQualityHandoffForOutputChange() {
        lock.withLock {
            cancelQualityReplacementLocked()
            if outgoingQualityPlayer != nil { finishQualityFadeLocked() }
        }
    }

    func applyQualityFadeGainsLocked() {
        let gains = CrossfadeGains.aligned(progress: qualityFadeProgress, volume: storedVolume)
        player?.volume = gains.incoming
        outgoingQualityPlayer?.volume = gains.outgoing
    }

    func cancelQualityReplacementLocked() {
        guard let replacement = qualityReplacement else { return }
        qualityReplacement = nil
        replacement.meter?.setActive(false)
        replacement.inspectionTask?.cancel()
        replacement.player.cancelPendingPrerolls()
        replacement.item.cancelPendingSeeks()
        replacement.player.pause()
        replacement.player.removeAllItems()
        Task { @MainActor in replacement.item.asset.cancelLoading() }
    }

    func finishQualityFadeLocked() {
        qualityFadeTask?.cancel(); qualityFadeTask = nil
        outgoingQualityPlayer?.pause()
        let removedItems = outgoingQualityPlayer?.items() ?? []
        outgoingQualityPlayer?.removeAllItems()
        outgoingQualityPlayer = nil
        if !removedItems.isEmpty {
            Task { @MainActor in
                for item in removedItems { item.asset.cancelLoading() }
            }
        }
        qualityFadeProgress = 1
        player?.volume = storedVolume
    }
}
