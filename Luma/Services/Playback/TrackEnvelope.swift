// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import AVFoundation

/// Short-window loudness of one track's head and tail.
///
/// Apple Music plans its AutoMix from an `audio-analysis` document whose loudness curve is one
/// value every 0.5 s, each covering a one-second window. This is the same shape, computed
/// on-device from the decoded samples: a window series in dBFS, so a transition point can be
/// chosen from energy rather than from a fixed number of seconds.
nonisolated struct TrackEnvelope: Sendable, Equatable, Codable {
    /// Length of each window in seconds.
    let windowSeconds: Double
    /// dBFS RMS per window from the start of the track, in time order.
    let headDB: [Float]
    /// dBFS RMS per window ending at the track's end, in time order.
    let tailDB: [Float]
    /// Length of the analysed file in seconds (the container's own, padding included).
    let analyzedDuration: Double
    /// Tempo measured from the track's head, when it is periodic enough to trust.
    let tempo: TempoEstimate?
}

nonisolated enum TrackEnvelopeError: Error {
    case unsupportedFormat
    case emptyFile
}

/// Decodes a bounded prefix and suffix of a local file into a loudness envelope.
///
/// Only local files are analysed: a stream has no byte range to read twice, and decoding one
/// twice on a phone costs more than the fade is worth. The read is bounded to 16 s per end and
/// the whole thing runs off the playback actor, so a track never waits for it — the same reason
/// AutoMix implementations cache features per track instead of analysing inside the mixer.
nonisolated enum TrackEnvelopeAnalyzer {
    static let windowSeconds: Double = 0.5
    static let maximumSegmentSeconds: Double = 16
    static let floorDB: Float = -70

    static func analyze(url: URL) throws -> TrackEnvelope {
        guard url.isFileURL else { throw TrackEnvelopeError.unsupportedFormat }
        let file = try AVAudioFile(forReading: url)
        return try analyze(file: file)
    }

    static func analyze(file: AVAudioFile) throws -> TrackEnvelope {
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        guard sampleRate > 0, format.channelCount > 0 else { throw TrackEnvelopeError.unsupportedFormat }
        guard file.length > 0 else { throw TrackEnvelopeError.emptyFile }

        let windowFrames = AVAudioFrameCount(max(1, Int((sampleRate * windowSeconds).rounded())))
        let segmentFrames = AVAudioFramePosition(min(Double(file.length), sampleRate * maximumSegmentSeconds))
        guard segmentFrames > 0 else { throw TrackEnvelopeError.emptyFile }

        file.framePosition = 0
        let head = try levels(file: file, frames: segmentFrames, windowFrames: windowFrames,
                              collectsOnset: true)
        file.framePosition = max(0, file.length - segmentFrames)
        let tail = try levels(file: file, frames: segmentFrames, windowFrames: windowFrames)

        return TrackEnvelope(windowSeconds: windowSeconds, headDB: head.levels, tailDB: tail.levels,
                             analyzedDuration: Double(file.length) / sampleRate,
                             tempo: MixAnalysis.estimateTempo(onset: head.onset))
    }

    // MARK: - Windowing

    /// dBFS RMS per window from a mono sample block. Kept pure so the threshold rules can be
    /// checked without a decoder.
    static func levelsDB(samples: [Float], sampleRate: Double, windowSeconds: Double = windowSeconds) -> [Float] {
        guard sampleRate > 0, !samples.isEmpty else { return [] }
        let windowFrames = max(1, Int((sampleRate * windowSeconds).rounded()))
        var levels: [Float] = []
        var index = 0
        while index < samples.count {
            let end = min(samples.count, index + windowFrames)
            levels.append(levelDB(samples[index..<end]))
            index = end
        }
        return levels
    }

    static func levelDB(_ samples: some Sequence<Float>) -> Float {
        var sum: Double = 0
        var count = 0
        for sample in samples {
            let value = Double(sample)
            guard value.isFinite else { continue }
            sum += value * value
            count += 1
        }
        guard count > 0, sum > 0 else { return floorDB }
        let mean = sum / Double(count)
        return max(floorDB, Float(10 * log10(mean)))
    }

    private static func levels(file: AVAudioFile, frames: AVAudioFramePosition,
                               windowFrames: AVAudioFrameCount,
                               collectsOnset: Bool = false) throws -> (levels: [Float], onset: [Float]) {
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: windowFrames) else {
            return ([], [])
        }
        var levels: [Float] = []
        var onset: [Float] = []
        var onsetPreviousLogEnergy: Double?
        /// `AVAudioFile` may return fewer frames than requested (`read` above asks for a
        /// 0.5 s block and receives, for example, 21 504 of 22 050). Advancing a per-block
        /// hop grid from the last *read* sample would therefore drop the remainder and shift
        /// every later hop; a 174 BPM test track measured 178.93 BPM that way. Samples that
        /// do not fill a hop are carried into the next block instead.
        var onsetCarry: [Float] = []
        var remaining = frames
        while remaining > 0 {
            let request = AVAudioFrameCount(min(AVAudioFramePosition(windowFrames), remaining))
            try file.read(into: buffer, frameCount: request)
            let read = AVAudioFramePosition(buffer.frameLength)
            guard read > 0 else { break }
            levels.append(levelDB(buffer))
            if collectsOnset {
                appendOnset(buffer, into: &onset, previousLogEnergy: &onsetPreviousLogEnergy,
                            carry: &onsetCarry)
            }
            remaining -= read
        }
        // One normalisation for the whole segment. Doing it per 0.5 s block scales quiet
        // passages up to the loud ones and adds a 2 Hz pattern that is not in the music.
        return (levels, collectsOnset ? MixAnalysis.normalizedOnsets(onset) : onset)
    }

    /// Mono mixdown of one decoded block, appended raw to the onset envelope. The previous
    /// block's last hop energy is carried in so the boundary hop is a real measurement rather
    /// than a dropped sample or a fabricated onset. Sub-hop samples are carried too, so the
    /// grid continues from the decoded signal rather than from AVAudioFile's block size.
    private static func appendOnset(
        _ buffer: AVAudioPCMBuffer,
        into onset: inout [Float],
        previousLogEnergy: inout Double?,
        carry: inout [Float]
    ) {
        guard let channels = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard frames > 0, channelCount > 0 else { return }
        var mono = [Float](repeating: 0, count: frames)
        for channel in 0..<channelCount {
            let samples = channels[channel]
            for index in 0..<frames { mono[index] += samples[index] }
        }
        let scale = 1 / Float(channelCount)
        for index in mono.indices { mono[index] *= scale }

        let hop = MixAnalysis.hopFrames(sampleRate: buffer.format.sampleRate)
        let samples: [Float]
        if carry.isEmpty {
            samples = mono
        } else {
            var joined = carry
            joined.reserveCapacity(carry.count + mono.count)
            joined.append(contentsOf: mono)
            samples = joined
        }
        let usableCount = samples.count - samples.count % hop
        guard usableCount > 0 else {
            carry = samples
            return
        }
        if usableCount < samples.count {
            carry = Array(samples[usableCount...])
        } else {
            carry.removeAll(keepingCapacity: true)
        }
        onset.append(contentsOf: MixAnalysis.rawOnsetEnvelope(
            samples: Array(samples[0..<usableCount]),
            sampleRate: buffer.format.sampleRate,
            previousLogEnergy: &previousLogEnergy
        ))
    }

    private static func levelDB(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channels = buffer.floatChannelData else { return floorDB }
        let frames = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard frames > 0, channelCount > 0 else { return floorDB }
        var sum: Double = 0
        for channel in 0..<channelCount {
            let samples = channels[channel]
            for index in 0..<frames {
                let value = Double(samples[index])
                guard value.isFinite else { continue }
                sum += value * value
            }
        }
        guard sum > 0 else { return floorDB }
        return max(floorDB, Float(10 * log10(sum / Double(frames * channelCount))))
    }
}
