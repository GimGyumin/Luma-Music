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
    func observeItem(_ item: AVPlayerItem, generation: UInt64) {
        formatInspectionTask?.cancel(); formatInspectionTask = nil
        decodedCodec = nil
        decodedKbps = nil
        decodedFormat = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        statusObservation?.invalidate()
        bufferObservation?.invalidate(); bufferObservation = nil
        promptGate.reset(armed: supportsPromptPlayback && player?.timeControlStatus != .playing)
        let id = ObjectIdentifier(item)
        for (key, meter) in meters { meter.setActive(key == id) }
        // Release the completed item's tap while retaining the prebuffered next item.
        meters = meters.filter { $0.key == id || $0.key == queuedItem.map(ObjectIdentifier.init) }
        observedItem = item
        let emit = handler
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: nil) { note in
            // The queue may already have advanced or drained by the next progress tick.
            let time = (note.object as? AVPlayerItem)?.currentTime().seconds
            emit?(.ended(generation, id, itemTime: time))
        }
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            self?.observationQueue.async { [weak self] in
                guard let self else { return }
                self.lock.withLock {
                    guard self.generation == generation, self.player?.currentItem === item else { return }
                    if item.status == .readyToPlay {
                        self.issuePendingSeekLocked()
                        self.inspectCodecLocked(item, generation: generation)
                        self.attemptPromptStartupLocked()
                    }
                    if item.status == .failed { emit?(.failed(generation, id, .classify(item.error, httpStatus: item.errorLog()?.events.last?.errorStatusCode))) }
                }
            }
        }
        if promptGate.isArmed {
            armPromptPlaybackLocked(item, generation: generation)
        }
    }

    var supportsPromptPlayback: Bool {
        promptStartupBuffer != nil && currentURL?.isFileURL == false
            && currentURL?.pathExtension.lowercased() != "m3u8"
    }

    func armPromptPlaybackLocked(_ item: AVPlayerItem, generation: UInt64) {
        guard supportsPromptPlayback, promptGate.isArmed else { return }
        if bufferObservation == nil {
            bufferObservation = item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] item, _ in
                self?.observationQueue.async { [weak self] in
                    guard let self else { return }
                    self.lock.withLock {
                        guard self.generation == generation, self.player?.currentItem === item else { return }
                        self.attemptPromptStartupLocked()
                    }
                }
            }
        }
        attemptPromptStartupLocked()
    }

    func attemptPromptStartupLocked() {
        guard promptGate.isArmed, let player else { return }
        if player.timeControlStatus == .playing {
            promptGate.didStartPlaying()
            bufferObservation?.invalidate(); bufferObservation = nil
            return
        }
        guard intendsToPlay, pendingSeek == nil, executingSeek == nil,
              let url = currentURL, !url.isFileURL, url.pathExtension.lowercased() != "m3u8",
              let item = player.currentItem, item.status == .readyToPlay,
              player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
              player.reasonForWaitingToPlay == .toMinimizeStalls,
              let startup = promptStartupBuffer else { return }
        // A prompt is only for opening a new item or an explicit seek. Forcing
        // playImmediately after each underrun bypasses AVFoundation's throughput
        // estimate and produces repeated short bursts on an unsustainable link.
        let cushion = startup
        let remaining = item.duration.seconds - item.currentTime().seconds
        let minimum = remaining.isFinite && remaining > 0 ? min(cushion, remaining) : cushion
        guard PlaybackBufferPolicy.canStartPromptly(bufferedAhead: bufferedDuration, minimum: minimum) else { return }
        // Resume once playable audio returns, with a larger cushion after an underrun.
        // AVFoundation still waits automatically when the buffer really is empty.
        guard promptGate.consume(position: item.currentTime().seconds) else { return }
        bufferObservation?.invalidate(); bufferObservation = nil
        player.playImmediately(atRate: 1)
    }

    private func inspectCodecLocked(_ item: AVPlayerItem, generation: UInt64) {
        guard formatInspectionTask == nil else { return }
        formatInspectionTask = Task(priority: .utility) { [weak self, weak item] in
            guard let item else { return }
            do {
                let itemTracks = await MainActor.run { item.tracks.compactMap(\.assetTrack) }
                let tracks: [AVAssetTrack]
                if itemTracks.isEmpty {
                    let asset = await MainActor.run { item.asset }
                    tracks = try await asset.loadTracks(withMediaType: .audio)
                } else {
                    tracks = itemTracks.filter { $0.mediaType == .audio }
                }
                guard !Task.isCancelled else { return }
                guard let track = tracks.first else {
                    self?.publishCodec("", of: item, generation: generation)
                    return
                }
                if #unavailable(iOS 27, macOS 27) {
                    let owner = self
                    await MainActor.run {
                        guard let owner else { return }
                        owner.lock.withLock {
                            guard owner.allowsAudioAnalysis,
                                  owner.generation == generation, owner.player?.currentItem === item,
                                  owner.currentURL?.pathExtension.lowercased() != "m3u8",
                                  owner.meters[ObjectIdentifier(item)] == nil,
                                  let meter = NativePlaybackMeterTap() else { return }
                            meter.attach(to: item, trackID: track.trackID)
                            meter.setActive(true)
                            owner.meters[ObjectIdentifier(item)] = meter
                        }
                    }
                }
                let descriptions = try await track.load(.formatDescriptions)
                guard !Task.isCancelled, let self else { return }
                guard let description = descriptions.first,
                      let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else {
                    self.publishCodec("", of: item, generation: generation)
                    return
                }
                let bits = (try? await track.load(.estimatedDataRate)).map(Double.init) ?? 0
                let kbps = Self.kbps(bits)
                let delivery = AudioDeliveryFormat(format: format, bitRateKbps: kbps)
                guard let codec = delivery.codec else {
                    self.publishCodec("", of: item, generation: generation)
                    return
                }
                self.lock.withLock {
                    guard self.generation == generation, self.player?.currentItem === item else { return }
                    self.decodedCodec = codec
                    self.decodedKbps = kbps
                    self.decodedFormat = delivery
                    self.handler?(.codec(generation, ObjectIdentifier(item), codec))
                }
            } catch {
                // Do not infer decoded bytes from the requested URL/codec.
                Logger.player.debug("Native format inspection unavailable: \(error.localizedDescription)")
                guard !Task.isCancelled else { return }
                self?.publishCodec("", of: item, generation: generation)
            }
        }
    }

    /// An empty codec means the item gave no format description.
    private func publishCodec(_ codec: String, of item: AVPlayerItem, generation: UInt64) {
        lock.withLock {
            guard self.generation == generation, player?.currentItem === item else { return }
            handler?(.codec(generation, ObjectIdentifier(item), codec))
        }
    }

    static func kbps(_ bits: Double) -> Int? {
        guard bits.isFinite, bits >= 1000, bits < 1e10 else { return nil }
        return Int((bits / 1000).rounded())
    }

    func startWatchdog(generation: UInt64) {
        lock.withLock {
            guard watchdog == nil, generation == self.generation else { return }
            watchdogID &+= 1
            let id = watchdogID
            watchdog = Task { [weak self] in
                var monitor = PlaybackStallMonitor()
                defer { self?.finishWatchdog(id: id) }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard let self else { return }
                    let sample = self.lock.withLock { () -> (Double, Bool, Bool)? in
                        guard generation == self.generation, id == self.watchdogID,
                              let player = self.player, let item = player.currentItem,
                              player.timeControlStatus != .paused else { return nil }
                        return (item.currentTime().seconds,
                                !item.isPlaybackLikelyToKeepUp || item.isPlaybackBufferEmpty || player.reasonForWaitingToPlay != nil,
                                Date() < self.seekDeadline)
                    }
                    guard let sample else { return }
                    if monitor.observe(mediaTime: sample.0, now: ProcessInfo.processInfo.systemUptime, cannotPlay: sample.1, isSeeking: sample.2) {
                        self.eventHandler?(.stalled(generation))
                        monitor = PlaybackStallMonitor()
                    }
                }
            }
        }
    }

    func stopWatchdog() { lock.withLock { stopWatchdogLocked() } }

    func stopWatchdogLocked() { watchdogID &+= 1; watchdog?.cancel(); watchdog = nil }

    private func finishWatchdog(id: UInt64) { lock.withLock { if watchdogID == id { watchdog = nil } } }

    static func finite(_ seconds: Double?) -> Double { seconds?.isFinite == true ? max(0, seconds!) : 0 }

    func makeMeteredItem(url: URL, headers: [String: String], permitsSpatialAudio: Bool) -> AVPlayerItem {
        let item = Self.makeItem(url: url, headers: headers, permitsSpatialAudio: permitsSpatialAudio)
        if #available(iOS 27, macOS 27, *), allowsAudioAnalysis,
           let meter = NativePlaybackMeterTap(trackMix: true) {
            meters[ObjectIdentifier(item)] = meter
            Task { @MainActor [weak self, weak item] in
                guard let self, let item else { return }
                self.lock.withLock {
                    guard self.meters[ObjectIdentifier(item)] === meter,
                          self.player?.currentItem === item || self.queuedItem === item else { return }
                    meter.attach(to: item, trackID: AVAudioMixInputParametersTrackID.mixID.rawValue)
                }
            }
        }
        return item
    }

    static func makeItem(url: URL, headers: [String: String], permitsSpatialAudio: Bool) -> AVPlayerItem {
        let options: [String: Any]? = headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        item.preferredForwardBufferDuration = 0
        // AVFoundation applies this to the decoded layout, including consecutive
        // items in a gapless queue. Mono and stereo never request spatialization.
        item.allowedAudioSpatializationFormats = permitsSpatialAudio ? .multichannel : []
        return item
    }
}
