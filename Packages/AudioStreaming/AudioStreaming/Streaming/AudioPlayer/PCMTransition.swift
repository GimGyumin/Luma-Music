import Foundation

/// The decoder starts at frame zero. The mixer can advance into a prepared head
/// without byte-seeking the compressed stream or sharing a decoder's state.
public struct PCMTransition: Sendable {
    public let duration: Double
    public let incomingOffset: Double
    public let allowsShorterOverlap: Bool
    /// Luma: hand the low band from the outgoing to the incoming track around the
    /// overlap's midpoint, so two kick drums and bass lines never sound together.
    public let bassHandover: Bool
    /// Luma: playback rate of the incoming track during the overlap (pitch
    /// preserved, see `TempoStretch`). 1 = untouched. Clamped to 0.9…1.1.
    public let incomingRate: Double
    /// Luma: seconds at the end of the outgoing track that are never heard. The overlap
    /// ends that much earlier, so a silent or faded-out tail does not hold the mix back.
    public let outgoingTrim: Double
    /// Luma: thin the outgoing track from the bottom up (a rising high-pass) while it
    /// fades. Replaces the bass handover for this overlap.
    public let outgoingSweep: Bool

    /// Longest tail that can be dropped: it has to fit in the reservoir with the blend.
    public static let maximumOutgoingTrim: Double = 8

    public init(duration: Double, incomingOffset: Double = 0, allowsShorterOverlap: Bool = false,
                bassHandover: Bool = false, incomingRate: Double = 1, outgoingTrim: Double = 0,
                outgoingSweep: Bool = false) {
        self.outgoingTrim = outgoingTrim.isFinite ? min(Self.maximumOutgoingTrim, max(0, outgoingTrim)) : 0
        self.outgoingSweep = outgoingSweep
        self.allowsShorterOverlap = allowsShorterOverlap
        self.bassHandover = bassHandover
        let rate = incomingRate.isFinite ? incomingRate : 1
        self.incomingRate = abs(rate - 1) < 0.002 ? 1
            : min(TempoStretch.supportedRange.upperBound, max(TempoStretch.supportedRange.lowerBound, rate))
        self.duration = duration.isFinite ? min(12, max(0, duration)) : 0
        self.incomingOffset = incomingOffset.isFinite ? min(6, max(0, incomingOffset)) : 0
    }
}

/// A frame-addressed overlap inside AudioStreaming's stereo Float32 reservoir.
/// The render callback owns the cursor under the existing reservoir lock.
struct PCMOverlap {
    private static let ceiling: Float = 1 - 8 * Float.ulpOfOne
    private static let interSampleCeiling: Float = 0.985

    let outgoing: AudioEntryId
    let incoming: AudioEntryId
    let frames: Int
    let incomingOffset: Int
    /// Outgoing frames after the overlap that are discarded instead of played.
    let outgoingTrim: Int
    private let segmentFrames: Int
    private let releaseFrames: Float
    var consumed = 0
    private var segmentStart = 0
    private var segmentEnd = 0
    private var startGain: Float = 1
    private var endGain: Float = 1
    private var nextTarget: Float?
    private var trackGains = SIMD2<Float>(repeating: 1)
    /// Bass handover (Luma): one-pole low-band followers, persisted across
    /// render callbacks so the filter never restarts mid-overlap.
    private let bassHandover: Bool
    private let bassCoefficient: Float
    /// Final one-pole coefficient of the outgoing high-pass sweep; 0 = no sweep.
    private let sweepCoefficient: Float
    private var lowOut = SIMD2<Float>.zero
    private var lowIn = SIMD2<Float>.zero
    /// Pitch-preserving stretch of the incoming head (nil = rate 1, bit-exact path).
    private var stretch: TempoStretch?

    /// Incoming source frames consumed (after the offset). Equals `consumed` without a stretch.
    var sourceConsumed: Int { stretch?.sourcePosition ?? consumed }

    init(outgoing: AudioEntryId, incoming: AudioEntryId, frames: Int, incomingOffset: Int, sampleRate: Double,
         bassHandover: Bool = false, incomingRate: Double = 1, incomingBase: Int = 0, capacity: Int = 1,
         outgoingTrim: Int = 0, outgoingSweep: Bool = false) {
        if incomingRate != 1 {
            stretch = TempoStretch(base: incomingBase, capacity: capacity, total: frames, targetRate: incomingRate)
        }
        self.outgoing = outgoing
        self.incoming = incoming
        self.frames = frames
        self.incomingOffset = incomingOffset
        self.outgoingTrim = max(0, outgoingTrim)
        self.bassHandover = bassHandover && !outgoingSweep
        // The sweep ends at 1.2 kHz: thin, but the track's attacks and voice stay
        // recognisable. A falling low-pass would give the muffled "underwater" sound.
        sweepCoefficient = outgoingSweep ? Float(1 - exp(-2 * Double.pi * 1_200 / max(1, sampleRate))) : 0
        // One-pole corner at 180 Hz (6 dB/oct): removes ~80–90 % of the power of
        // kick fundamentals and bass lines (50–90 Hz) while costing the low mids
        // under 2 dB at 250 Hz. A steeper crossover is a documented follow-up.
        bassCoefficient = Float(1 - exp(-2 * Double.pi * 180 / max(1, sampleRate)))
        segmentFrames = max(1, min(512, Int((sampleRate * 0.010).rounded())))
        releaseFrames = Float(max(1, sampleRate * 0.060))
    }

    mutating func mix(
        into destination: UnsafeMutablePointer<Float>,
        ring: UnsafePointer<Float>, capacity: Int,
        outgoingStart: Int, incomingStart: Int, count: Int,
        outgoingGain: Float, incomingGain: Float
    ) {
        let gains = SIMD2(outgoingGain, incomingGain)
        if gains != trackGains || consumed > segmentEnd {
            // A ReplayGain update or a muted interval invalidates old predictions.
            endGain = gain(at: min(consumed, segmentEnd))
            segmentEnd = consumed
            nextTarget = nil
            trackGains = gains
        }
        var signal = Signal(ring: ring, capacity: capacity,
                            outgoing: outgoingStart, incoming: incomingStart,
                            gains: gains, phase: consumed, total: frames,
                            handover: bassHandover ? bassCoefficient : 0, sweep: sweepCoefficient,
                            lowOut: lowOut, lowIn: lowIn,
                            stretch: stretch)
        var frame = 0
        while frame < count {
            let phase = consumed + frame
            if phase == segmentEnd { prepareSegment(at: phase, signal: signal) }
            let end = min(count, segmentEnd - consumed)
            let inverseLength = 1 / Float(segmentEnd - segmentStart)
            let delta = endGain - startGain
            while frame < end {
                let t = Float(consumed + frame - segmentStart) * inverseLength
                let sample = signal.next() * (startGain + delta * t * t * (3 - 2 * t))
                destination[frame * 2] = sample.x
                destination[frame * 2 + 1] = sample.y
                frame += 1
            }
        }
        lowOut = signal.lowOut
        lowIn = signal.lowIn
        stretch = signal.stretch
    }

    private func gain(at phase: Int) -> Float {
        guard startGain != endGain else { return endGain }
        let t = Float(phase - segmentStart) / Float(max(1, segmentEnd - segmentStart))
        return startGain + (endGain - startGain) * t * t * (3 - 2 * t)
    }

    private mutating func prepareSegment(at phase: Int, signal: Signal) {
        segmentStart = phase
        segmentEnd = min(frames, phase + segmentFrames)
        let length = segmentEnd - phase
        let target = nextTarget ?? signal.gainCeiling(length: length, remaining: frames - phase)
        let futureLength = min(segmentFrames, frames - segmentEnd)
        // Read the prepared PCM one segment ahead to enter a loud segment at a safe
        // level. The interpolation is continuous, and output samples are never delayed.
        nextTarget = futureLength > 0
            ? signal.gainCeiling(skip: length, length: futureLength, remaining: frames - phase) : nil
        startGain = min(endGain, target)
        let release = Float(length) / min(releaseFrames, Float(frames - phase))
        endGain = min(target, nextTarget ?? 1, startGain + (1 - startGain) * release)
    }

    private struct Signal {
        let ring: UnsafePointer<Float>
        let capacity: Int
        let gains: SIMD2<Float>
        let step: Double
        let stepSin: Double
        let stepCos: Double
        var outgoing: Int
        var incoming: Int
        var a: Double
        var b: Double
        /// Bass handover: 0 disables it; otherwise the one-pole coefficient.
        let handover: Float
        /// Outgoing high-pass sweep: 0 disables it; otherwise its final coefficient.
        let sweep: Float
        var lowOut: SIMD2<Float>
        var lowIn: SIMD2<Float>
        var position: Int
        let inverseTotal: Float
        var stretch: TempoStretch?

        init(ring: UnsafePointer<Float>, capacity: Int, outgoing: Int, incoming: Int,
             gains: SIMD2<Float>, phase: Int, total: Int,
             handover: Float = 0, sweep: Float = 0, lowOut: SIMD2<Float> = .zero, lowIn: SIMD2<Float> = .zero,
             stretch: TempoStretch? = nil) {
            self.stretch = stretch
            self.ring = ring
            self.capacity = capacity
            self.outgoing = outgoing
            self.incoming = incoming
            self.gains = gains
            self.handover = handover
            self.sweep = sweep
            self.lowOut = lowOut
            self.lowIn = lowIn
            position = phase
            inverseTotal = 1 / Float(max(1, total))
            step = Double.pi / 2 / Double(max(1, total - 1))
            stepSin = sin(step)
            stepCos = cos(step)
            a = cos(Double(phase) * step)
            b = sin(Double(phase) * step)
        }

        mutating func next() -> SIMD2<Float> {
            var out = SIMD2(ring[outgoing * 2], ring[outgoing * 2 + 1])
            var inc: SIMD2<Float>
            if stretch != nil { inc = stretch!.next(ring: ring) } else { inc = SIMD2(ring[incoming * 2], ring[incoming * 2 + 1]) }
            if handover > 0 {
                lowOut += handover * (out - lowOut)
                lowIn += handover * (inc - lowIn)
                // 0 before 42 % of the overlap, 1 after 58 %, smoothstep between.
                let x = min(1, max(0, (Float(position) * inverseTotal - 0.42) / 0.16))
                let w = x * x * (3 - 2 * x)
                out -= w * lowOut          // outgoing gives up its bass after the midpoint
                inc -= (1 - w) * lowIn     // incoming keeps its bass out until then
                position += 1
            } else if sweep > 0 {
                // The corner rises with the square of the phase, so the first bars keep
                // their weight. The coefficient depends only on the position, so the
                // result does not depend on the block size.
                let phase = Float(position) * inverseTotal
                lowOut += sweep * phase * phase * (out - lowOut)
                out -= lowOut * min(1, phase * 4)
                position += 1
            }
            let left = out.x * (Float(a) * gains.x) + inc.x * (Float(b) * gains.y)
            let right = out.y * (Float(a) * gains.x) + inc.y * (Float(b) * gains.y)
            let nextA = a * stepCos - b * stepSin
            b = b * stepCos + a * stepSin
            a = nextA
            outgoing += 1
            incoming += 1
            if outgoing == capacity { outgoing = 0 }
            if incoming == capacity { incoming = 0 }
            return SIMD2(left.isFinite ? left : 0, right.isFinite ? right : 0)
        }

        func gainCeiling(skip: Int = 0, length: Int, remaining: Int) -> Float {
            // Include FIR support on both sides of the segment divider, while keeping
            // every read inside the already buffered overlap (never freed ring slots).
            let start = max(0, skip - 6)
            let count = min(remaining, skip + length + 6) - start
            let window = advanced(by: start)
            var reader = window
            var samplePeak: Float = 0
            for _ in 0..<count { samplePeak = max(samplePeak, magnitude(reader.next())) }
            // The largest absolute coefficient sum is below 2.023. A quiet window
            // cannot reach the intersample ceiling, so it needs no oversampled scan.
            guard samplePeak > 0.48 else { return 1 }
            let interpolatedPeak = window.interpolatedPeak(count: count)
            return min(1, PCMOverlap.ceiling / samplePeak, PCMOverlap.interSampleCeiling / interpolatedPeak)
        }

        private func advanced(by frames: Int) -> Signal {
            guard frames > 0 else { return self }
            let angle = Double(frames) * step
            let sine = sin(angle), cosine = cos(angle)
            var result = self
            result.a = a * cosine - b * sine
            result.b = b * cosine + a * sine
            result.outgoing = (outgoing + frames) % capacity
            result.incoming = (incoming + frames) % capacity
            result.position = position + frames
            result.stretch?.skip(frames, ring: ring)
            return result
        }

        private func interpolatedPeak(count: Int) -> Float {
            return withUnsafeTemporaryAllocation(of: SIMD2<Float>.self, capacity: 24) { history in
                var cursor = self
                var peak: Float = 0
                var slot = 0
                for frame in 0..<count {
                    let sample = cursor.next()
                    history[slot] = sample
                    history[slot + 12] = sample
                    slot += 1
                    if slot == 12 { slot = 0 }
                    if frame >= 11 {
                        peak = max(peak, Self.polyphasePeak(history.baseAddress! + slot))
                    }
                }
                return peak
            }
        }

        // ITU-R BS.1770-5 Annex 2 example 4× interpolator. The four lanes are
        // fractional phases. It predicts peaks only and never filters output samples.
        private static func polyphasePeak(_ samples: UnsafePointer<SIMD2<Float>>) -> Float {
            let taps: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (
                SIMD4(0.001708984375, -0.0291748046875, -0.0189208984375, -0.00830078125),
                SIMD4(0.010986328125, 0.029296875, 0.0330810546875, 0.014892578125),
                SIMD4(-0.0196533203125, -0.0517578125, -0.0582275390625, -0.026611328125),
                SIMD4(0.033203125, 0.089111328125, 0.1015625, 0.047607421875),
                SIMD4(-0.0594482421875, -0.16650390625, -0.2003173828125, -0.102294921875),
                SIMD4(0.1373291015625, 0.465087890625, 0.77978515625, 0.97216796875)
            )
            var left = SIMD4<Float>.zero
            var right = SIMD4<Float>.zero
            func add(_ coefficient: SIMD4<Float>, at index: Int) {
                let earlier = samples[index]
                let later = samples[11 - index]
                let reverse = SIMD4(coefficient.w, coefficient.z, coefficient.y, coefficient.x)
                left += earlier.x * coefficient + later.x * reverse
                right += earlier.y * coefficient + later.y * reverse
            }
            add(taps.0, at: 0)
            add(taps.1, at: 1)
            add(taps.2, at: 2)
            add(taps.3, at: 3)
            add(taps.4, at: 4)
            add(taps.5, at: 5)
            return max(left.max(), -left.min(), right.max(), -right.min())
        }

        private func magnitude(_ samples: SIMD2<Float>) -> Float {
            max(abs(samples.x), abs(samples.y))
        }
    }
}
