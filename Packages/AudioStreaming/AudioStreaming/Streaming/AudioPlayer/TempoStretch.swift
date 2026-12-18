import Foundation

/// Luma: pitch-preserving tempo change for the incoming track during an
/// AutoMix overlap (WSOLA — waveform-similarity overlap-add).
///
/// Why here: `AVAudioUnitTimePitch` sits after the mix and would stretch both
/// tracks. This reads the incoming head straight from the reservoir, so only the
/// incoming track is stretched. State is fixed-size scalars: no allocation, lock
/// or system call on the render thread.
///
/// Output grain k starts at output frame k·H and reads source frames from aₖ.
/// Hann windows of length 2H overlap by half, so the two active grains' weights
/// sin² and cos² sum to 1. aₖ is the nominal position νₖ (νₖ = νₖ₋₁ + H·rₖ)
/// moved by up to ±D frames to the offset whose waveform best continues
/// grain k−1 (normalised cross-correlation on the L+R mix), which keeps pitch
/// and avoids phasing. The rate holds `targetRate` for 70 % of the overlap,
/// eases to 1 by 90 %, then the grains lock to exact continuity, so the hand-over
/// to normal playback is sample-continuous at the original tempo.
struct TempoStretch {
    static let hop = 1024
    static let grain = hop * 2
    /// ±7 ms at 44.1 kHz: enough to find a matching cycle for fundamentals ≥ 70 Hz.
    static let searchRadius = 320
    static let correlationLength = 256
    static let coarseStep = 4
    /// Rates outside this range are refused (artefacts and drift grow quickly).
    static let supportedRange = 0.9...1.1

    let base: Int
    let capacity: Int
    let total: Int
    let targetRate: Double
    private(set) var output = 0
    private var grainIndex = 0
    private var current = 0
    private var previous = -hop
    private var nominal = 0.0

    /// `base` is the reservoir index of the incoming frame at the overlap's first
    /// sample (incoming frame 0 plus the planned head offset).
    init(base: Int, capacity: Int, total: Int, targetRate: Double) {
        self.base = base
        self.capacity = capacity
        self.total = max(1, total)
        self.targetRate = min(Self.supportedRange.upperBound, max(Self.supportedRange.lowerBound, targetRate))
    }

    /// Reservoir frames that must be buffered after the incoming offset.
    static func requiredSourceFrames(outputFrames: Int, rate: Double) -> Int {
        Int((Double(outputFrames) * max(1, rate)).rounded(.up)) + 2 * hop + searchRadius + correlationLength
    }

    /// Source frames (after the offset) consumed so far: where normal playback resumes.
    var sourcePosition: Int { current + (output - grainIndex * Self.hop) }

    func rate(atGrain k: Int) -> Double {
        let phase = Double(k * Self.hop) / Double(total)
        let x = min(1, max(0, (phase - 0.70) / 0.20))
        return targetRate + (1 - targetRate) * (x * x * (3 - 2 * x))
    }

    mutating func next(ring: UnsafePointer<Float>) -> SIMD2<Float> {
        let local = output - grainIndex * Self.hop
        let s = sin(Float.pi * Float(local) / Float(Self.grain))
        let weight = s * s
        let fresh = frame(ring, current + local)
        let fading = frame(ring, previous + Self.hop + local)
        output += 1
        if local + 1 == Self.hop { startNextGrain(ring: ring) }
        return fresh * weight + fading * (1 - weight)
    }

    /// Advances without producing samples (used by the peak look-ahead copy).
    mutating func skip(_ frames: Int, ring: UnsafePointer<Float>) {
        var remaining = frames
        while remaining > 0 {
            let toBoundary = Self.hop - (output - grainIndex * Self.hop)
            let step = min(remaining, toBoundary)
            output += step
            remaining -= step
            if step == toBoundary { startNextGrain(ring: ring) }
        }
    }

    private mutating func startNextGrain(ring: UnsafePointer<Float>) {
        grainIndex += 1
        previous = current
        let rate = rate(atGrain: grainIndex)
        let continuation = previous + Self.hop
        if abs(rate - 1) < 1e-9, abs(self.rate(atGrain: grainIndex - 1) - 1) < 1e-9 {
            current = continuation
            nominal = Double(current)
            return
        }
        nominal += Double(Self.hop) * rate
        let center = Int(nominal.rounded())
        var best = 0, bestScore = -Float.infinity
        var offset = -Self.searchRadius
        while offset <= Self.searchRadius {
            let score = similarity(ring, continuation, center + offset, stride: 2)
            if score > bestScore { bestScore = score; best = offset }
            offset += Self.coarseStep
        }
        let coarse = best
        for refine in (coarse - Self.coarseStep + 1)...(coarse + Self.coarseStep - 1) where refine != coarse {
            let score = similarity(ring, continuation, center + refine, stride: 1)
            if score > bestScore { bestScore = score; best = refine }
        }
        current = max(0, center + best)
    }

    /// Normalised cross-correlation of the mono mix at two source positions.
    private func similarity(_ ring: UnsafePointer<Float>, _ reference: Int, _ candidate: Int, stride: Int) -> Float {
        var dot: Float = 0, energy: Float = 1e-9
        var j = 0
        while j < Self.correlationLength {
            let a = mono(ring, reference + j)
            let b = mono(ring, candidate + j)
            dot += a * b
            energy += b * b
            j += stride
        }
        return dot / energy.squareRoot()
    }

    @inline(__always) private func index(_ position: Int) -> Int {
        ((base + max(0, position)) % capacity + capacity) % capacity
    }

    @inline(__always) private func frame(_ ring: UnsafePointer<Float>, _ position: Int) -> SIMD2<Float> {
        let i = index(position)
        return SIMD2(ring[i * 2], ring[i * 2 + 1])
    }

    @inline(__always) private func mono(_ ring: UnsafePointer<Float>, _ position: Int) -> Float {
        let i = index(position)
        return ring[i * 2] + ring[i * 2 + 1]
    }
}
