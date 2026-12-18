import Foundation
import Testing
@testable import AudioStreaming

/// Luma: pitch-preserving stretch of the incoming AutoMix head.
@Suite("Tempo stretch (WSOLA)")
struct TempoStretchTests {
    private let rate = 44_100.0

    /// Stereo ring holding `frames` of a pure tone at `frequency`.
    private func toneRing(frames: Int, frequency: Double) -> [Float] {
        var ring = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let v = Float(0.5 * sin(2 * .pi * frequency * Double(i) / rate))
            ring[i * 2] = v; ring[i * 2 + 1] = v
        }
        return ring
    }

    private func zeroCrossingFrequency(_ samples: ArraySlice<Float>) -> Double {
        var crossings = 0
        var previous = samples.first ?? 0
        for s in samples.dropFirst() {
            if (previous < 0) != (s < 0) { crossings += 1 }
            previous = s
        }
        return Double(crossings) / 2 / (Double(samples.count) / rate)
    }

    private func run(_ stretch: inout TempoStretch, ring: [Float], frames: Int) -> [Float] {
        var out = [Float](repeating: 0, count: frames)
        ring.withUnsafeBufferPointer { p in
            for i in 0..<frames { out[i] = stretch.next(ring: p.baseAddress!).x }
        }
        return out
    }

    @Test("Rate 1.06 keeps the pitch, consumes ~6 % more source, and ends continuous", arguments: [1.06, 0.94])
    func stretchPreservesPitchAndTracksTempo(_ target: Double) {
        let total = Int(rate * 4)
        let sourceFrames = TempoStretch.requiredSourceFrames(outputFrames: total, rate: target) + 4096
        let ring = toneRing(frames: sourceFrames, frequency: 220)
        var stretch = TempoStretch(base: 0, capacity: sourceFrames, total: total, targetRate: target)
        let out = run(&stretch, ring: ring, frames: total)
        // Pitch: the tone stays at 220 Hz (a resampler would give 220 × rate).
        let held = zeroCrossingFrequency(out[Int(rate * 0.5)..<Int(rate * 2.5)])
        #expect(abs(held - 220) < 3)
        // Tempo: the matched part (70 %) at `target`, the ease (20 %) halfway, the rest at 1.
        let expected = Double(total) * (0.7 * target + 0.2 * (1 + target) / 2 + 0.1)
        #expect(abs(Double(stretch.sourcePosition) - expected) < 2048)
        // Hand-over: the last output samples equal the source at `sourcePosition`.
        let end = stretch.sourcePosition
        let last = out[total - 1]
        let source = ring[(end - 1) * 2]
        #expect(abs(last - source) < 1e-4)
        #expect(out.allSatisfy { $0.isFinite && abs($0) <= 0.51 })
    }

    @Test("Rate 1 reproduces the source (within float rounding)")
    func unityIsExact() {
        let total = 20_000
        let ring = toneRing(frames: total + 8192, frequency: 330)
        var stretch = TempoStretch(base: 0, capacity: total + 8192, total: total, targetRate: 1)
        let out = run(&stretch, ring: ring, frames: total)
        let worst = (0..<total).map { abs(out[$0] - ring[$0 * 2]) }.max() ?? 0
        #expect(worst < 1e-6)
        #expect(stretch.sourcePosition == total)
    }

    @Test("PCMTransition snaps near-unity rates to 1 and clamps the range")
    func transitionRate() {
        #expect(PCMTransition(duration: 4, incomingRate: 1.001).incomingRate == 1)
        #expect(PCMTransition(duration: 4, incomingRate: 1.5).incomingRate == 1.1)
        #expect(PCMTransition(duration: 4, incomingRate: .nan).incomingRate == 1)
    }
}
