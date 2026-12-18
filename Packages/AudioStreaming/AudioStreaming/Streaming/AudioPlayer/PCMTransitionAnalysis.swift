import Foundation

/// Short, decoder-side views of a prepared successor and the track it follows.
/// Positions refer to the audible PCM timeline, after codec priming and padding.
public struct PCMTransitionAnalysis: Sendable {
    public let outgoingID: AudioEntryId
    public let incomingID: AudioEntryId
    public let sampleRate: Double
    public let outgoingTail: [Float]
    public let outgoingTailStart: Double
    public let outgoingDuration: Double
    public let incomingHead: [Float]
}

/// All samples originate in the ordinary source decoder. Neither capture
/// nor extraction shares the render lock or touches the network.
final class PCMTransitionAnalysisCapture: @unchecked Sendable {
    static let sourceRate = 44_100.0
    static let decimation = 4
    static let rate = sourceRate / Double(decimation)
    private static let capacity = Int(rate * 12)
    private static let minimumCount = Int(rate * 8)

    private let lock = UnfairLock()
    private var head: [Float] = []
    private var tail = [Float](repeating: 0, count: capacity)
    private var tailWrite = 0
    private var tailCount = 0
    private var nextFrame: Int?
    private var groupSum: Float = 0
    private var groupCount = 0
    private var finishedFrame: Int?

    /// The canonical decoder emits interleaved stereo Float32. Group four
    /// samples before decimation, keeping groups aligned across decoder chunks.
    func append(stereo: UnsafePointer<Float>, startFrame: Int, count: Int) {
        guard count > 0 else { return }
        lock.withLock {
            guard finishedFrame == nil else { return }
            if nextFrame != startFrame {
                if nextFrame != nil { resetLocked() }
                groupSum = 0
            }
            for index in 0..<count {
                let frame = startFrame + index
                let phase = frame % Self.decimation
                let sum = stereo[index * 2] + stereo[index * 2 + 1]
                if phase == 0 {
                    groupSum = 0
                    groupCount = 0
                }
                groupSum += sum.isFinite ? sum : 0
                groupCount += 1
                if phase == Self.decimation - 1, groupCount == Self.decimation {
                    let sample = groupSum / Float(Self.decimation * 2)
                    if frame == (head.count + 1) * Self.decimation - 1, head.count < Self.capacity {
                        head.append(sample)
                    }
                    tail[tailWrite] = sample
                    tailWrite += 1
                    if tailWrite == Self.capacity { tailWrite = 0 }
                    tailCount = min(tailCount + 1, Self.capacity)
                }
            }
            nextFrame = startFrame + count
        }
    }

    func finish(frame: Int) {
        lock.withLock {
            if nextFrame == frame { finishedFrame = frame }
        }
    }

    func reset() {
        lock.withLock { resetLocked() }
    }

    private func resetLocked() {
        head.removeAll(keepingCapacity: true)
        tailWrite = 0
        tailCount = 0
        nextFrame = nil
        groupSum = 0
        groupCount = 0
        finishedFrame = nil
    }

    /// Wait for a full 12-second intro except for a short track the decoder
    /// has already completed. A short or truncated response below 8s is rejected.
    func intro() -> [Float]? {
        lock.withLock {
            guard head.count >= Self.minimumCount,
                  head.count == Self.capacity || finishedFrame != nil else { return nil }
            return head
        }
    }

    func outro() -> (samples: [Float], start: Double, duration: Double)? {
        lock.withLock {
            guard let finishedFrame, tailCount >= Self.minimumCount else { return nil }
            let first = (tailWrite - tailCount + Self.capacity) % Self.capacity
            let leadingCount = min(Self.capacity - first, tailCount)
            var samples = Array(tail[first..<(first + leadingCount)])
            if leadingCount < tailCount { samples.append(contentsOf: tail.prefix(tailCount - leadingCount)) }
            let endGroup = finishedFrame / Self.decimation
            return (samples, Double(endGroup - tailCount) / Self.rate, Double(finishedFrame) / Self.sourceRate)
        }
    }
}
