// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Accelerate
import Foundation

/// Independent onset, tempo and beat tracking for AutoMix. The fixed-hop
/// envelope is shared across blocks. The musical grid may change phase as
/// the actual beat locations move through it.
nonisolated enum AutoMixRhythm {
    struct Result {
        let tempo: TempoEstimate
        let beats: [Double]
        let phaseStability: Double
    }

    static func track(onsets: [Float], hop: Double) throws -> Result? {
        guard hop > 0, onsets.count > Int(4 / hop),
              let peak = onsets.max(), peak.isFinite, peak > 0 else { return nil }
        let window = max(1, Int(0.02 / hop))
        let raw = onsets.map { Double($0 / peak).squareRoot() }
        let threshold = 0.14
        guard let start = raw.firstIndex(where: { $0 > threshold }),
              let end = raw.lastIndex(where: { $0 > threshold }), end - start > Int(3 / hop) else { return nil }
        // Separate the spectral-rise peaks from the low-amplitude floor.
        let signal = raw.map { max(0, $0 - threshold) }
        let active = Array(signal[start...end])
        let mean = active.reduce(0, +) / Double(active.count)
        let centered = active.map { $0 - mean }
        let minimum = Int(60 / (210 * hop))
        let maximum = Int(60 / (55 * hop))
        guard minimum >= 2, maximum * 2 < centered.count else { return nil }
        var correlations = [Double](repeating: 0, count: min(3 * maximum + 2, centered.count - 1))
        var squaredSums = [Double](repeating: 0, count: centered.count + 1)
        for index in centered.indices {
            squaredSums[index + 1] = squaredSums[index] + centered[index] * centered[index]
        }
        try centered.withUnsafeBufferPointer { buffer in
            let samples = buffer.baseAddress!
            let total = squaredSums[buffer.count]
            for lag in 1..<correlations.count {
                if lag.isMultiple(of: 32) { try Task.checkCancellation() }
                let left = total - squaredSums[lag]
                let right = squaredSums[buffer.count - lag]
                var dot = 0.0
                vDSP_dotprD(samples.advanced(by: lag), 1, samples, 1, &dot, vDSP_Length(buffer.count - lag))
                correlations[lag] = left > 0 && right > 0 ? dot / (left * right).squareRoot() : 0
            }
        }
        // Related autocorrelation peaks support the pulse family, then a
        // broad tempo prior breaks otherwise ambiguous octave ties.
        func correlation(near lag: Int, radius: Int) -> Double {
            let lower = max(1, lag - radius)
            let upper = min(correlations.count - 1, lag + radius)
            guard lower <= upper else { return 0 }
            return correlations[lower...upper].max() ?? 0
        }
        let candidates = (minimum...maximum).filter {
            correlations[$0] >= correlations[$0 - 1] && correlations[$0] > correlations[$0 + 1]
        }.map { lag in
            let primary = correlations[lag]
            let multiples = 0.27 * correlation(near: 2 * lag, radius: 2)
                          + 0.11 * correlation(near: 3 * lag, radius: 3)
            let prior = 0.31 * pow(log2((60 / (Double(lag) * hop)) / 113), 2)
            return (lag: lag, score: primary + multiples - prior)
        }
        guard let best = candidates.max(by: { $0.score < $1.score }), best.score > 0.06 else { return nil }
        let lag = best.lag
        let alternative = candidates.filter { abs($0.lag - lag) > 4 }.map(\.score).max() ?? 0
        let rivalIsClose = best.score - alternative < 0.035
        let left = correlations[lag - 1], right = correlations[lag + 1], center = correlations[lag]
        let curvature = left + right - 2 * center
        let period = Double(lag) + (curvature < -1e-9 ? min(0.5, max(-0.5, (left - right) / (2 * curvature))) : 0)

        // Give each time bin a small neighbourhood so attacks can lead the
        // accent by one or two frames. The Viterbi path trades local evidence
        // against a penalty for implausible changes in spacing.
        let shortest = Int((period * 0.82).rounded(.up))
        let longest = Int((period * 1.18).rounded(.down))
        let costs = (shortest...longest).map { 14 * pow(log(Double($0) / period), 2) }
        var path = [Int](repeating: -1, count: end + 1)
        var scores = [Double](repeating: -.infinity, count: end + 1)
        for index in start...end {
            if index.isMultiple(of: 4096) { try Task.checkCancellation() }
            let lower = max(0, index - window), upper = min(signal.count - 1, index + window)
            let evidence = signal[lower...upper].enumerated().reduce(0.0) { score, sample in
                let offset = abs(lower + sample.offset - index)
                return max(score, sample.element * (1 - 0.24 * Double(offset) / Double(window)))
            }
            var bestScore = index - start < longest ? 0.0 : -Double.infinity
            for delta in shortest...longest where index - delta >= start {
                let prior = index - delta
                let score = scores[prior] - costs[delta - shortest]
                if score > bestScore {
                    bestScore = score
                    path[index] = prior
                }
            }
            scores[index] = bestScore + evidence
        }
        guard var cursor = (max(start, end - lag + 1)...end).max(by: { scores[$0] < scores[$1] }) else { return nil }
        var frames: [Int] = []
        while cursor >= start {
            frames.append(cursor)
            cursor = path[cursor]
        }
        frames.reverse()
        guard frames.count >= 6 else { return nil }
        let intervals = zip(frames, frames.dropFirst()).map { Double($1 - $0) }.sorted()
        let median = intervals[intervals.count / 2]
        let expected = min(period + 0.5, max(period - 0.5, median))
        let phaseStability = Double(intervals.count(where: { abs($0 - expected) / expected < 0.09 })) / Double(intervals.count)
        let support = Double(frames.count(where: { signal[$0] > 0.10 })) / Double(frames.count)
        let pairedAccents = zip(frames, frames.dropFirst()).reduce(into: (beat: 0.0, subdivision: 0.0)) { sum, pair in
            let (beat, next) = pair
            let midpoint = (beat + next) / 2
            let peak = signal[max(0, midpoint - window)...min(signal.count - 1, midpoint + window)].max() ?? 0
            sum.beat += signal[beat]
            sum.subdivision += peak
        }
        let phaseContrast = max(0, 1 - pairedAccents.subdivision / max(0.001, pairedAccents.beat))
        var confidence = min(1, best.score * 2.1) * (0.5 + 0.5 * support) * phaseStability
        confidence *= 0.6 + 0.4 * phaseContrast
        if rivalIsClose { confidence *= 0.63 }
        let beats = frames.map { Double($0) * hop }
        let bpm = 60 / (expected * hop)
        return Result(tempo: TempoEstimate(bpm: bpm, confidence: confidence, beatPhaseSeconds: beats[0]),
                      beats: beats, phaseStability: phaseStability)
    }
}

/// Spectrum sampled around the centre of each hop. Positive log magnitudes
/// are pooled across perceptual bands so changes within a sustained note can
/// contribute even when broadband energy stays constant.
nonisolated final class AutoMixSpectralFlux {
    private let size: Int
    private let logSize: vDSP_Length
    private let hop: Int
    private let decimation: Int
    private let setup: FFTSetup
    private let binBands: [Int]
    private var window: [Float]
    private var time: [Float]
    private var real: [Float]
    private var imaginary: [Float]
    private var previous: [Float]
    private var pending: [Float]
    private var skipped = 0
    private var currentSum: Float = 0
    var onsets: [Float] = []

    init?(sampleRate: Double) {
        decimation = max(1, Int((sampleRate / 11_025).rounded()))
        let rate = sampleRate / Double(decimation)
        hop = MixAnalysis.hopFrames(sampleRate: rate)
        logSize = 9
        size = 1 << Int(logSize)
        guard let setup = vDSP_create_fftsetup(logSize, FFTRadix(kFFTRadix2)) else { return nil }
        self.setup = setup
        let bands = [130.0, 300, 650, 1_300, 2_600, 5_600]
        binBands = (0..<(size / 2)).map { bin in
            let hz = Double(bin) * rate / 512
            return bands.firstIndex(where: { hz < $0 }) ?? (bands.count - 1)
        }
        window = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        time = [Float](repeating: 0, count: size)
        real = [Float](repeating: 0, count: size / 2)
        imaginary = real
        previous = real
        pending = [Float](repeating: 0, count: size / 2)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func append(_ samples: ArraySlice<Float>) {
        for value in samples {
            currentSum += value.isFinite ? value : 0
            skipped += 1
            if skipped == decimation {
                pending.append(currentSum / Float(decimation))
                currentSum = 0
                skipped = 0
            }
        }
        var start = 0
        while start + size <= pending.count {
            pending.withUnsafeBufferPointer {
                vDSP_vmul($0.baseAddress!.advanced(by: start), 1, window, 1, &time, 1, vDSP_Length(size))
            }
            real.withUnsafeMutableBufferPointer { real in
                imaginary.withUnsafeMutableBufferPointer { imaginary in
                    var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                    time.withUnsafeBytes { raw in
                        vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(size / 2))
                    }
                    vDSP_fft_zrip(setup, &split, 1, logSize, FFTDirection(FFT_FORWARD))
                }
            }
            var flux = SIMD8<Float>.zero
            var bins = SIMD8<Float>.zero
            for bin in 1..<(size / 2) {
                let magnitude = (real[bin] * real[bin] + imaginary[bin] * imaginary[bin]).squareRoot()
                let value = log1pf(magnitude * 4)
                let band = binBands[bin]
                flux[band] += max(0, value - previous[bin])
                bins[band] += 1
                previous[bin] = value
            }
            let weights = SIMD8<Float>(1.2, 1.2, 1, 1, 0.8, 0.7, 0, 0)
            onsets.append(((flux / bins.replacing(with: 1, where: bins .== 0)) * weights).sum())
            start += hop
        }
        if start > 0 { pending.removeFirst(start) }
    }

    func hopSeconds(sampleRate: Double) -> Double { Double(hop * decimation) / sampleRate }
}
