//
//  Created by Dimitrios Chatzieleftheriou on 18/06/2020.
//  Copyright © 2020 Decimal. All rights reserved.
//
//  Inspired by Thong Nguyen's StreamingKit. All rights reserved.
//

import AVFoundation
import OSLog

final class AudioPlayerRenderProcessor: NSObject {
    /// The AVAudioEngine's `AVAudioEngineManualRenderingBlock` render block from manual rendering
    var renderBlock: AVAudioEngineManualRenderingBlock?

    /// A block that notifies if the audio entry has finished playing
    var audioFinishedPlaying: ((_ entry: AudioEntry?) -> Void)?
    var firstBufferedEntry: (() -> AudioEntry?)?

    private let playerContext: AudioPlayerContext
    private let rendererContext: AudioRendererContext
    private let outputAudioFormat: AudioStreamBasicDescription

    init(playerContext: AudioPlayerContext,
         rendererContext: AudioRendererContext,
         outputAudioFormat: AudioStreamBasicDescription)
    {
        self.playerContext = playerContext
        self.rendererContext = rendererContext
        self.outputAudioFormat = outputAudioFormat
    }

    func attachCallback(on player: AVAudioUnit, audioFormat: AVAudioFormat) {
        if player.auAudioUnit.inputBusses.count > 0 {
            do {
                try player.auAudioUnit.inputBusses[0].setFormat(audioFormat)
            } catch {
                Logger.error("Player auAudioUnit inputbus failure %@",
                             category: .audioRendering,
                             args: error.localizedDescription)
            }
        }
        // set the max frames to render
        player.auAudioUnit.maximumFramesToRender = maxFramesPerSlice

        // sets the render provider callback
        player.auAudioUnit.outputProvider = renderProvider
    }

    /// Provides data to the audio engine
    ///
    /// - parameter inNumberFrames: An `AVAudioFrameCount` provided by the `AudioEngine` instance
    /// - returns An optional `UnsafePointer` of `AudioBufferList`
    func inRender(inNumberFrames: AVAudioFrameCount) -> UnsafePointer<AudioBufferList>? {
        playerContext.entriesLock.lock()
        let playingEntry = playerContext.audioPlayingEntry
        let readingEntry = playerContext.audioReadingEntry
        playerContext.entriesLock.unlock()
        let isMuted = playerContext.muted.value
        let state = playerContext.internalState
        let nextEntry = firstBufferedEntry?()
        let outgoingGain = playingEntry?.playbackGain.value ?? 1
        let incomingGain = nextEntry?.playbackGain.value ?? 1

        let framesState: (queued: Int, lastFrameQueued: Int, played: Int)?
        if let playingEntry {
            playingEntry.lock.lock()
            framesState = (playingEntry.framesState.queued, playingEntry.framesState.lastFrameQueued, playingEntry.framesState.played)
            playingEntry.lock.unlock()
        } else {
            framesState = nil
        }
        let nextTransition = (framesState?.lastFrameQueued ?? -1) >= 0 ? nextEntry?.currentTransition : nil

        var bufferList = rendererContext.inOutAudioBufferList[0]
        let bufferContext = rendererContext.bufferContext
        let frameSizeInBytes = bufferContext.sizeInBytes
        let bytesRequested = frameSizeInBytes * inNumberFrames
        guard bufferList.mBuffers.mDataByteSize >= bytesRequested,
              let destination = bufferList.mBuffers.mData,
              let audioBuffer = rendererContext.audioBuffer.mData else { return nil }

        rendererContext.lock.lock()
        let used = bufferContext.frameUsedCount
        let start = bufferContext.frameStartIndex
        var waitForBuffer = false
        if let framesState {
            if state == .waitingForData {
                var requiredFrames = rendererContext.framesRequiredToStartPlaying
                if framesState.lastFrameQueued >= 0 {
                    requiredFrames = min(requiredFrames, Double(framesState.lastFrameQueued))
                }
                waitForBuffer = readingEntry === playingEntry && framesState.queued < Int(requiredFrames)
            } else if state == .rebuffering {
                var requiredFrames = rendererContext.framesRequiredAfterRebuffering
                if framesState.lastFrameQueued >= 0 {
                    requiredFrames = min(requiredFrames, Double(framesState.lastFrameQueued - framesState.queued))
                }
                waitForBuffer = used < Int(requiredFrames)
            } else if state == .waitingForDataAfterSeek {
                var requiredFrames = 1024
                if framesState.lastFrameQueued >= 0 {
                    requiredFrames = min(requiredFrames, framesState.lastFrameQueued - framesState.queued)
                }
                waitForBuffer = used < requiredFrames
            }
        }

        var totalFramesCopied: UInt32 = 0
        var consumedHeadFrames = 0
        var overlappedHeadFrames = 0
        var trimmedTailFrames = 0
        let cancellingNext = nextEntry?.cancelled.value == true
        if used > 0, !waitForBuffer, let playingEntry, state.contains(.running), state != .paused {
            let capacity = Int(bufferContext.totalFrameCount)
            let boundary = framesState.flatMap { value in
                value.lastFrameQueued >= 0 ? max(0, value.lastFrameQueued - value.played) : nil
            }
            let available = Int(used)
            let requested = Int(inNumberFrames)
            var currentFrames = min(requested, available, boundary ?? available)
            var overlap = rendererContext.overlap
            if cancellingNext || overlap?.outgoing != playingEntry.id || overlap?.incoming != nextEntry?.id {
                overlap = nil
            }
            if overlap == nil, !cancellingNext, let nextEntry, let spec = nextTransition, let boundary {
                let desired = Int((spec.duration * outputAudioFormat.mSampleRate).rounded())
                let offset = Int((spec.incomingOffset * outputAudioFormat.mSampleRate).rounded())
                // The fixed fade may enter late if a complete shorter head is
                // ready. Keep the original beat-aligned start for an AutoMix plan.
                var frames = desired
                // Luma: the outgoing track ends `trim` frames before its last one.
                let trim = min(Int((spec.outgoingTrim * outputAudioFormat.mSampleRate).rounded()), boundary)
                let audible = boundary - trim
                if spec.allowsShorterOverlap, audible < desired,
                   audible >= Int(outputAudioFormat.mSampleRate.rounded(.up)) {
                    frames = audible
                }
                // A stretched head reads further ahead in the incoming track.
                let headNeeded = spec.incomingRate == 1 ? frames
                    : TempoStretch.requiredSourceFrames(outputFrames: frames, rate: spec.incomingRate)
                if frames > 1, audible >= frames, audible - frames < currentFrames,
                   available - boundary >= offset + headNeeded {
                    overlap = PCMOverlap(outgoing: playingEntry.id, incoming: nextEntry.id,
                                         frames: frames, incomingOffset: offset, sampleRate: outputAudioFormat.mSampleRate,
                                         bassHandover: spec.bassHandover, incomingRate: spec.incomingRate,
                                         incomingBase: (Int(start) + boundary + offset) % capacity, capacity: capacity,
                                         outgoingTrim: trim, outgoingSweep: spec.outgoingSweep)
                }
            }
            let ringStart = Int(start)
            // Where the outgoing track is heard to end: its last frame, less the trimmed tail.
            let audibleEnd = overlap.flatMap { active in boundary.map { max(0, $0 - active.outgoingTrim) } }
            if let audibleEnd { currentFrames = min(currentFrames, audibleEnd) }
            let mixStart = overlap.flatMap { active in audibleEnd.map { max(0, $0 - active.frames) } } ?? currentFrames
            if !isMuted {
                copyFrames(destination, from: audioBuffer, start: ringStart, count: min(mixStart, currentFrames),
                           capacity: capacity, gain: outgoingGain)
            }
            if var active = overlap, let boundary {
                let count = min(currentFrames - mixStart, active.frames - active.consumed)
                if count > 0 {
                    if !isMuted {
                        active.mix(into: destination.assumingMemoryBound(to: Float.self) + mixStart * 2,
                            ring: audioBuffer.assumingMemoryBound(to: Float.self), capacity: capacity,
                            outgoingStart: (ringStart + mixStart) % capacity,
                            incomingStart: (ringStart + boundary + active.incomingOffset + active.consumed) % capacity,
                            count: count, outgoingGain: outgoingGain, incomingGain: incomingGain)
                    }
                    active.consumed += count
                }
                let tailStart = mixStart + max(0, count)
                if !isMuted, tailStart < currentFrames {
                    copyFrames(destination + tailStart * Int(frameSizeInBytes), from: audioBuffer,
                               start: (ringStart + tailStart) % capacity, count: currentFrames - tailStart,
                               capacity: capacity, gain: outgoingGain)
                }
                if currentFrames == audibleEnd {
                    trimmedTailFrames = boundary - currentFrames
                    overlappedHeadFrames = active.consumed
                    consumedHeadFrames = active.incomingOffset + active.sourceConsumed
                    overlap = nil
                } else {
                    overlap = active
                }
            }
            rendererContext.overlap = overlap
            let skippedFrames = trimmedTailFrames + consumedHeadFrames
            let nextFrames = cancellingNext ? 0 : min(requested - currentFrames,
                                                        available - currentFrames - skippedFrames)
            if nextFrames > 0, !isMuted {
                copyFrames(destination + currentFrames * Int(frameSizeInBytes), from: audioBuffer,
                           start: (ringStart + currentFrames + skippedFrames) % capacity,
                           count: nextFrames, capacity: capacity, gain: incomingGain)
            }
            totalFramesCopied = UInt32(currentFrames + nextFrames)
            let released = totalFramesCopied + UInt32(skippedFrames)
            bufferContext.frameStartIndex = (start + released) % bufferContext.totalFrameCount
            bufferContext.frameUsedCount -= released
        }
        // Normally the decoder refills at half capacity. Once the playing track
        // is fully read and its successor will blend in (or is being analysed
        // for a blend), keep the ring topped up instead: the successor's head
        // then arrives while a long blend still fits, not seconds before the end.
        let feedsBlend = (framesState?.lastFrameQueued ?? -1) >= 0 && !cancellingNext
            && (nextEntry?.currentTransition != nil || nextEntry?.analysisCapture != nil)
        let refillBelow = feedsBlend
            ? bufferContext.totalFrameCount - min(bufferContext.totalFrameCount / 2,
                                                   UInt32(outputAudioFormat.mSampleRate / 4))
            : bufferContext.totalFrameCount / 2
        let belowRefillThreshold = bufferContext.frameUsedCount < refillBelow
        rendererContext.lock.unlock()
        let signal = belowRefillThreshold && rendererContext.waiting.value

        if totalFramesCopied > 0, playerContext.internalState != .playing {
            playerContext.setInternalState(to: .playing) { state in
                state.contains(.running) && state != .paused
            }
        }

        bufferList.mBuffers.mDataByteSize = bytesRequested
        if isMuted {
            memset(destination, 0, Int(bytesRequested))
        } else if totalFramesCopied < inNumberFrames {
            let delta = inNumberFrames - totalFramesCopied
            memset(destination + Int(totalFramesCopied * frameSizeInBytes), 0, Int(delta * frameSizeInBytes))
        }

        if totalFramesCopied < inNumberFrames {
            if !(playingEntry == nil || state == .waitingForDataAfterSeek || state == .waitingForData || state == .rebuffering) {
                if playerContext.internalState != .rebuffering {
                    playerContext.setInternalState(to: .rebuffering, when: { state -> Bool in
                        state.contains(.running) && state != .paused
                    })
                }
            } else if state == .waitingForDataAfterSeek {
                if totalFramesCopied == 0 {
                    rendererContext.waitingForDataAfterSeekFrameCount.write { $0 += Int32(inNumberFrames - totalFramesCopied) }
                    if rendererContext.waitingForDataAfterSeekFrameCount.value > Int(rendererContext.framesRequiredForDataAfterSeekPlaying) {
                        if playerContext.internalState != .playing {
                            playerContext.setInternalState(to: .playing) { state -> Bool in
                                state.contains(.running) && state != .playing
                            }
                        }
                    }
                } else {
                    rendererContext.waitingForDataAfterSeekFrameCount.write { $0 = 0 }
                }
            }
        }

        guard let currentPlayingEntry = playingEntry else {
            return nil
        }
        currentPlayingEntry.lock.lock()

        var extraFramesPlayedNotAssigned = 0
        // A trimmed tail counts as played, so the entry finishes exactly as it would
        // have at its last frame.
        let accountedFrames = Int(totalFramesCopied) + trimmedTailFrames
        var framesPlayedForCurrent = accountedFrames

        if currentPlayingEntry.framesState.lastFrameQueued >= 0 {
            let playedFrames = currentPlayingEntry.framesState.lastFrameQueued - currentPlayingEntry.framesState.played
            framesPlayedForCurrent = min(playedFrames, framesPlayedForCurrent)
        }

        currentPlayingEntry.framesState.played += Int(framesPlayedForCurrent)
        extraFramesPlayedNotAssigned = accountedFrames - framesPlayedForCurrent + consumedHeadFrames

        let lastFramePlayed = !cancellingNext
            && currentPlayingEntry.framesState.played == currentPlayingEntry.framesState.lastFrameQueued

        currentPlayingEntry.lock.unlock()
        if signal || lastFramePlayed {
            playerContext.entriesLock.lock()
            let entry = playerContext.audioPlayingEntry
            playerContext.entriesLock.unlock()
            if lastFramePlayed, playingEntry === entry {
                audioFinishedPlaying?(playingEntry)

                while extraFramesPlayedNotAssigned > 0 {
                    playerContext.entriesLock.lock()
                    let newEntry = playerContext.audioPlayingEntry
                    playerContext.entriesLock.unlock()
                    if let newEntry = newEntry {
                        var framesPlayedForCurrent = extraFramesPlayedNotAssigned

                        newEntry.lock.lock()
                        let framesState = newEntry.framesState
                        if newEntry.framesState.lastFrameQueued > 0 {
                            framesPlayedForCurrent = min(framesState.lastFrameQueued - framesState.played, framesPlayedForCurrent)
                        }

                        // Cancellation can leave the finished entry installed until the source
                        // queue catches up. Spinning here would block the audio callback.
                        guard framesPlayedForCurrent > 0 else {
                            newEntry.lock.unlock()
                            break
                        }
                        if newEntry === nextEntry, overlappedHeadFrames > 0 {
                            newEntry.framesState.overlappedHead = overlappedHeadFrames
                            overlappedHeadFrames = 0
                        }
                        newEntry.framesState.played += framesPlayedForCurrent

                        if framesState.played == framesState.lastFrameQueued {
                            newEntry.lock.unlock()
                            audioFinishedPlaying?(newEntry)
                        } else {
                            newEntry.lock.unlock()
                        }

                        extraFramesPlayedNotAssigned -= framesPlayedForCurrent

                    } else {
                        break
                    }
                }
            }
            if rendererContext.waiting.value {
                rendererContext.packetsSemaphore.signal()
            }
        }

        rendererContext.inOutAudioBufferList[0].mBuffers.mData = bufferList.mBuffers.mData
        rendererContext.inOutAudioBufferList[0].mBuffers.mDataByteSize = bufferList.mBuffers.mDataByteSize
        rendererContext.inOutAudioBufferList[0].mBuffers.mNumberChannels = outputAudioFormat.mChannelsPerFrame

        return UnsafePointer(rendererContext.inOutAudioBufferList)
    }

    private func copyFrames(_ destination: UnsafeMutableRawPointer, from ring: UnsafeRawPointer,
                            start: Int, count: Int, capacity: Int, gain: Float) {
        guard count > 0 else { return }
        let frameBytes = Int(outputAudioFormat.mBytesPerFrame)
        let first = min(count, capacity - start)
        memcpy(destination, ring + start * frameBytes, first * frameBytes)
        if count > first {
            memcpy(destination + first * frameBytes, ring, (count - first) * frameBytes)
        }
        if gain != 1 {
            let samples = destination.assumingMemoryBound(to: Float.self)
            for index in 0..<(count * 2) { samples[index] *= gain }
        }
    }

    func render(
        inNumberFrames: UInt32,
        ioData: UnsafeMutablePointer<AudioBufferList>,
        flags _: UnsafeMutablePointer<AudioUnitRenderActionFlags>
    ) -> OSStatus {
        var status = noErr

        rendererContext.inOutAudioBufferList[0].mBuffers.mData = ioData.pointee.mBuffers.mData
        rendererContext.inOutAudioBufferList[0].mBuffers.mDataByteSize = ioData.pointee.mBuffers.mDataByteSize
        rendererContext.inOutAudioBufferList[0].mBuffers.mNumberChannels = outputAudioFormat.mChannelsPerFrame

        let renderStatus = renderBlock?(inNumberFrames, rendererContext.inOutAudioBufferList, &status)

        // Regardless of the returned status code, the output buffer's
        // `mDataByteSize` field will indicate the amount of PCM data bytes
        // rendered by the engine
        let bytesTotal = rendererContext.inOutAudioBufferList[0].mBuffers.mDataByteSize

        if bytesTotal == 0 {
            guard let renderStatus = renderStatus else { return noErr }
            switch renderStatus {
            case .success:
                return noErr
            case .insufficientDataFromInputNode:
                return noErr
            case .cannotDoInCurrentContext:
                Logger.error("cannotDoInCurrentContext", category: .audioRendering)
                return 0
            case .error:
                Logger.error("generic error", category: .audioRendering)
                return 0
            @unknown default:
                Logger.error("unknown error", category: .audioRendering)
                return 0
            }
        }
        return status
    }

    func renderProvider(
        flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        timeStamp _: UnsafePointer<AudioTimeStamp>,
        inNumberFrames: AUAudioFrameCount,
        inputBusNumber: Int,
        inputData: UnsafeMutablePointer<AudioBufferList>
    ) -> AUAudioUnitStatus {
        guard inputBusNumber == 0 else { return noErr }
        return render(
            inNumberFrames: inNumberFrames,
            ioData: inputData,
            flags: flags
        )
    }
}
