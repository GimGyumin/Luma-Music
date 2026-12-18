import XCTest
@testable import AudioStreaming

final class PCMOverlapTests: XCTestCase {
    private let sampleRate = 48_000.0

    func testEqualPowerPreservesUncorrelatedHeadroom() {
        let ring: [Float] = [0.9, 0, 0.9, 0, 0.9, 0, 0, 0.9, 0, 0.9, 0, 0.9]
        let output = render(ring, outgoing: 0, incoming: 3, frames: 3)
        XCTAssertEqual(output[0], 0.9, accuracy: 0.00001)
        XCTAssertEqual(output[2], 0.9 / sqrt(2), accuracy: 0.00001)
        XCTAssertEqual(output[3], 0.9 / sqrt(2), accuracy: 0.00001)
        XCTAssertEqual(output[5], 0.9, accuracy: 0.00001)
    }

    func testWrappedStereoRingKeepsFrameIndexAndTrackGains() {
        let ring: [Float] = [0.1, 0.1, 0.4, 0.4, 0.7, 0.7, 0.2, 0.2]
        let output = render(ring, outgoing: 3, incoming: 1, frames: 2, gains: (0.5, 0.75))
        XCTAssertEqual(output[0], 0.1, accuracy: 0.00001)
        XCTAssertEqual(output[2], 0.525, accuracy: 0.00001)
    }

    func testSmoothEnvelopePreservesToneBetterThanPerSampleClamping() {
        let frames = 48_000
        let tone = (0..<frames).map { i in
            Float(0.9 * sin(Double(i) * 2 * .pi * 750 / sampleRate))
        }
        let stereo = tone.flatMap { [$0, $0 * 0.7] }
        let output = render(stereo + stereo, outgoing: 0, incoming: frames, frames: frames)
        let lhs = stride(from: 0, to: output.count, by: 2).map { output[$0] }
        let legacy = tone.enumerated().map { i, value in
            let phase = Double(i) * .pi / (2 * Double(frames - 1))
            let raw = value * Float(cos(phase) + sin(phase))
            return min(Float(1), max(-1, raw))
        }
        let middle = (frames / 2 - 2_400)..<(frames / 2 + 2_400)
        let originalTHD = distortion(legacy[middle], frequency: 750)
        let replacementTHD = distortion(lhs[middle], frequency: 750)
        XCTAssertEqual(lhs.map(abs).max() ?? 0, 0.985, accuracy: 0.003)
        XCTAssertLessThanOrEqual(lhs.map(abs).max() ?? 0, 1)
        XCTAssertGreaterThan(originalTHD, 0.05)
        XCTAssertLessThan(replacementTHD, originalTHD * 0.1)
        XCTAssertEqual(lhs[16], tone[16] * Float(cos(16 * .pi / (2 * Double(frames - 1)))
            + sin(16 * .pi / (2 * Double(frames - 1)))), accuracy: 0.000_01)
        for index in stride(from: 0, to: output.count, by: 142) {
            XCTAssertEqual(output[index + 1], output[index] * 0.7, accuracy: 0.000_01)
        }
        print("Correlated 750 Hz THD (legacy → smooth): \(originalTHD) → \(replacementTHD)")
    }

    func testQuarterRateSignalRetainsIntersampleHeadroom() {
        let frames = 4_800
        // pi/4 at one-quarter sample rate places the peaks halfway between samples.
        let amplitude = Float(0.9 / sqrt(2))
        let track = (0..<frames).flatMap { frame -> [Float] in
            let value = frame % 4 < 2 ? amplitude : -amplitude
            return [value, value]
        }
        let output = render(track + track, outgoing: 0, incoming: frames, frames: frames)
        let midpoint = abs(output[frames])
        XCTAssertGreaterThan(midpoint * sqrt(2), 0.96)
        XCTAssertLessThan(midpoint * sqrt(2), 1)
    }

    func testIntersampleGuardChecksAHotTransientWithModestSamplePeak() {
        let frames = 4_800
        // Construct the strongest sign pattern for one fractional FIR phase.
        let pattern: [Float] = [-1, 1, -1, 1, -1, 1, 1, -1, 1, -1, 1, -1]
        var track = [Float](repeating: 0, count: frames * 2)
        for (index, sign) in pattern.enumerated() {
            track[(frames / 2 + index) * 2] = sign * 0.36
        }
        let output = render(track + track, outgoing: 0, incoming: frames, frames: frames)
        let unattenuated = Float(0.36 * sqrt(2))
        XCTAssertLessThan(output.map(abs).max() ?? 0, unattenuated * 0.98)
    }

    func testPredictedTransientDoesNotDependOnCallbackSize() {
        let frames = 4_800
        let track = (0..<frames).flatMap { frame -> [Float] in
            let amplitude: Float = (1_920...1_935).contains(frame) ? 1 : 0.05
            return [amplitude, -amplitude * 0.25]
        }
        let ring = track + track
        let fixed = render(ring, outgoing: 0, incoming: frames, frames: frames, blockSize: 2_048)
        let partitioned = render(ring, outgoing: 0, incoming: frames, frames: frames, blockSize: 173)
        XCTAssertLessThanOrEqual(fixed.map(abs).max() ?? 0, 1)
        XCTAssertEqual(partitioned.count, fixed.count)
        for (left, right) in zip(partitioned, fixed) {
            XCTAssertEqual(left, right, accuracy: 0.000_002)
        }
        let attackPhase = Double(1_700) * .pi / (2 * Double(frames - 1))
        let dryAttackSample = 0.05 * Float(cos(attackPhase) + sin(attackPhase))
        XCTAssertLessThan(fixed[1_700 * 2], dryAttackSample * 0.98, "Gain must change before the transient")
        var lastGain: Float = 1
        for frame in 0..<frames {
            let angle = Double(frame) * .pi / (2 * Double(frames - 1))
            let drySample = track[frame * 2] * Float(cos(angle) + sin(angle))
            let gain = fixed[frame * 2] / drySample
            XCTAssertLessThan(abs(gain - lastGain), 0.002)
            lastGain = gain
        }
        XCTAssertEqual(fixed[0], 0.05, accuracy: 0.000_01)
    }

    private func distortion(_ samples: ArraySlice<Float>, frequency: Double) -> Double {
        func magnitudeSquared(harmonic: Int) -> Double {
            let step = Double(harmonic) * frequency * 2 * .pi / sampleRate
            var real = 0.0
            var imaginary = 0.0
            for (index, sample) in samples.enumerated() {
                real += Double(sample) * cos(Double(index) * step)
                imaginary += Double(sample) * sin(Double(index) * step)
            }
            return real * real + imaginary * imaginary
        }
        let higherHarmonics = (2...8).reduce(0.0) { $0 + magnitudeSquared(harmonic: $1) }
        return sqrt(higherHarmonics / magnitudeSquared(harmonic: 1))
    }

    private func render(_ ring: [Float], outgoing: Int, incoming: Int, frames: Int,
                        gains: (Float, Float) = (1, 1), blockSize: Int = 256, bassHandover: Bool = false,
                        sweep: Bool = false) -> [Float] {
        var overlap = PCMOverlap(outgoing: AudioEntryId(id: "outgoing"), incoming: AudioEntryId(id: "incoming"),
                                 frames: frames, incomingOffset: 0, sampleRate: sampleRate, bassHandover: bassHandover,
                                 outgoingSweep: sweep)
        let capacity = ring.count / 2
        var output = [Float](repeating: 0, count: frames * 2)
        ring.withUnsafeBufferPointer { samples in
            output.withUnsafeMutableBufferPointer { pcm in
                while overlap.consumed < frames {
                    let phase = overlap.consumed
                    let length = min(blockSize, frames - phase)
                    overlap.mix(into: pcm.baseAddress! + phase * 2, ring: samples.baseAddress!,
                                capacity: capacity, outgoingStart: (outgoing + phase) % capacity,
                                incomingStart: (incoming + phase) % capacity, count: length,
                                outgoingGain: gains.0, incomingGain: gains.1)
                    overlap.consumed += length
                }
            }
        }
        return output
    }

    // MARK: - Luma bass handover

    /// Stereo ring: outgoing = 55 Hz + 3 kHz, incoming = 82 Hz + 2 kHz, back to back.
    private func handoverRing(frames: Int) -> [Float] {
        var ring = [Float](repeating: 0, count: frames * 4)
        for i in 0..<frames {
            let t = Double(i) / sampleRate
            let out = Float(0.35 * sin(2 * .pi * 55 * t) + 0.15 * sin(2 * .pi * 3000 * t))
            let inc = Float(0.35 * sin(2 * .pi * 82 * t) + 0.15 * sin(2 * .pi * 2000 * t))
            ring[i * 2] = out; ring[i * 2 + 1] = out
            ring[(frames + i) * 2] = inc; ring[(frames + i) * 2 + 1] = inc
        }
        return ring
    }

    private func power(_ output: [Float], frequency: Double, from: Int, count: Int) -> Double {
        var real = 0.0, imaginary = 0.0
        for i in 0..<count {
            let sample = Double(output[(from + i) * 2])
            let phase = 2 * Double.pi * frequency * Double(from + i) / sampleRate
            real += sample * cos(phase); imaginary += sample * sin(phase)
        }
        return (real * real + imaginary * imaginary) / Double(count * count)
    }

    /// Bass handover is independent of the render block size.
    func testBassHandoverIsBlockSizeIndependent() {
        let frames = Int(sampleRate * 2)
        let ring = handoverRing(frames: frames)
        let large = render(ring, outgoing: 0, incoming: frames, frames: frames, blockSize: 512, bassHandover: true)
        let odd = render(ring, outgoing: 0, incoming: frames, frames: frames, blockSize: 97, bassHandover: true)
        let difference = zip(large, odd).map { abs($0 - $1) }.max() ?? 0
        XCTAssertLessThan(difference, 1e-4)
    }

    /// The sweep takes the outgoing bass out early, keeps its treble, and never touches the
    /// incoming track.
    func testOutgoingSweepThinsOnlyTheOutgoingTrack() {
        let frames = Int(sampleRate * 4)
        let ring = handoverRing(frames: frames)
        let plain = render(ring, outgoing: 0, incoming: frames, frames: frames)
        let swept = render(ring, outgoing: 0, incoming: frames, frames: frames, sweep: true)
        let window = Int(sampleRate * 0.5)
        func ratio(_ hz: Double, at position: Double) -> Double {
            let from = Int(Double(frames) * position)
            return power(swept, frequency: hz, from: from, count: window)
                / power(plain, frequency: hz, from: from, count: window)
        }
        XCTAssertLessThan(ratio(55, at: 0.55), 0.2)
        XCTAssertGreaterThan(ratio(3000, at: 0.55), 0.6)
        XCTAssertEqual(ratio(82, at: 0.55), 1, accuracy: 0.1)
        XCTAssertEqual(ratio(2000, at: 0.55), 1, accuracy: 0.1)
        let odd = render(ring, outgoing: 0, incoming: frames, frames: frames, blockSize: 97, sweep: true)
        XCTAssertLessThan(zip(swept, odd).map { abs($0 - $1) }.max() ?? 0, 1e-4)
    }

    /// Before the midpoint the incoming bass is held back; after it, the outgoing bass is.
    func testBassHandoverSwapsTheLowBand() {
        let frames = Int(sampleRate * 4)
        let ring = handoverRing(frames: frames)
        let plain = render(ring, outgoing: 0, incoming: frames, frames: frames)
        let swapped = render(ring, outgoing: 0, incoming: frames, frames: frames, bassHandover: true)
        let window = Int(sampleRate * 0.5)
        let early = Int(Double(frames) * 0.25), late = Int(Double(frames) * 0.70)
        // Incoming 82 Hz early, outgoing 55 Hz late: strongly reduced.
        XCTAssertLessThan(power(swapped, frequency: 82, from: early, count: window),
                          0.2 * power(plain, frequency: 82, from: early, count: window))
        XCTAssertLessThan(power(swapped, frequency: 55, from: late, count: window),
                          0.2 * power(plain, frequency: 55, from: late, count: window))
        // The treble of both tracks is untouched by the handover.
        let trebleRatio = power(swapped, frequency: 2000, from: early, count: window)
            / power(plain, frequency: 2000, from: early, count: window)
        XCTAssertTrue(trebleRatio > 0.8 && trebleRatio < 1.25, "treble ratio \(trebleRatio)")
    }
}
