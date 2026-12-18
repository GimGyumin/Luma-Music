#if os(macOS)
import AVFoundation
import XCTest
@testable import AudioStreaming

final class RenderedCrossfadeTests: XCTestCase {
    private func fixture(rate: Double, hz: Double, channels: AVAudioChannelCount, silentTail: Double = 0) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let length = AVAudioFrameCount(rate * (3 + silentTail))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length))
        pcm.frameLength = length
        let samples = try XCTUnwrap(pcm.floatChannelData)
        for frame in 0..<Int(length) {
            let value = Double(frame) < rate * 3 ? Float(0.0003 * sin(2 * .pi * hz * Double(frame) / rate)) : 0
            for channel in 0..<Int(channels) { samples[channel][frame] = value }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: pcm)
        return url
    }

    func testQueueRendersBothTracksAndConsumesTheIncomingHeadOnce() async throws {
        let first = try fixture(rate: 44_100, hz: 400, channels: 2)
        let second = try fixture(rate: 48_000, hz: 800, channels: 1)
        defer { for url in [first, second] { try? FileManager.default.removeItem(at: url) } }
        let player = AudioPlayer()
        let lock = NSLock()
        var capture: [Float] = []
        capture.reserveCapacity(400_000)
        var sampleRate = 44_100.0
        player.frameFiltering.add(entry: "mix-test") { pcm, _ in
            guard let samples = pcm.floatChannelData?[0] else { return }
            lock.withLock {
                guard capture.count + Int(pcm.frameLength) <= 400_000 else { return }
                sampleRate = pcm.format.sampleRate
                capture.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(pcm.frameLength)))
            }
        }
        defer { player.stop(); player.frameFiltering.remove(entry: "mix-test") }
        player.play(url: first)
        let ready = ContinuousClock.now.advanced(by: .seconds(5))
        while player.progress < 0.1 && ContinuousClock.now < ready {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertGreaterThanOrEqual(player.progress, 0.1)
        player.queue(url: second, headers: [:], transition: PCMTransition(duration: 1, incomingOffset: 0.25),
                     playbackGain: 0.8)
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        var observedOverlap = false
        while ContinuousClock.now < deadline {
            observedOverlap = observedOverlap || player.isMixingTransition
            if player.state == .stopped { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(observedOverlap)
        let (pcm, rate) = lock.withLock { (capture, sampleRate) }
        let start = try XCTUnwrap(pcm.firstIndex { abs($0) > 0.000015 })
        let end = try XCTUnwrap(pcm.lastIndex { abs($0) > 0.000015 })
        // The device tap may omit the last partial hardware quantum at stop.
        XCTAssertEqual(Double(end - start) / rate, 4.75, accuracy: Double(maxFramesPerSlice) / rate + 0.02)
        func amplitude(_ hz: Double, at time: Double) -> Double {
            let count = Int(rate * 0.1)
            let offset = start + Int(rate * time)
            guard offset + count < pcm.count else { return 0 }
            var cosine = 0.0, sine = 0.0
            for sample in 0..<count {
                let angle = 2 * Double.pi * hz * Double(sample) / rate
                let value = Double(pcm[offset + sample])
                cosine += value * cos(angle)
                sine += value * sin(angle)
            }
            return hypot(cosine, sine) * 2 / Double(count)
        }
        let before = (amplitude(400, at: 1), amplitude(800, at: 1))
        let mixed = (amplitude(400, at: 2.45), amplitude(800, at: 2.45))
        let after = (amplitude(400, at: 3.5), amplitude(800, at: 3.5))
        XCTAssertGreaterThan(mixed.0, before.0 * 0.50)
        XCTAssertGreaterThan(mixed.1, after.1 * 0.50)
        XCTAssertLessThan(before.1, after.1 * 0.05)
        XCTAssertLessThan(after.0, before.0 * 0.05)
        print("Overlap at \(rate) Hz: duration \(Double(end - start) / rate) s, amplitudes before=\(before), mix=\(mixed), after=\(after)")
    }

    /// A silent tail is not played: the blend ends where the music does, the next track
    /// follows at once, and its head is consumed exactly once.
    func testTrimmedOutgoingTailIsNeverHeard() async throws {
        let first = try fixture(rate: 44_100, hz: 400, channels: 2, silentTail: 1.5)
        let second = try fixture(rate: 44_100, hz: 800, channels: 2)
        defer { for url in [first, second] { try? FileManager.default.removeItem(at: url) } }
        let player = AudioPlayer()
        let lock = NSLock()
        var capture: [Float] = []
        capture.reserveCapacity(500_000)
        var sampleRate = 44_100.0
        player.frameFiltering.add(entry: "trim-test") { pcm, _ in
            guard let samples = pcm.floatChannelData?[0] else { return }
            lock.withLock {
                guard capture.count + Int(pcm.frameLength) <= 500_000 else { return }
                sampleRate = pcm.format.sampleRate
                capture.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(pcm.frameLength)))
            }
        }
        defer { player.stop(); player.frameFiltering.remove(entry: "trim-test") }
        player.play(url: first)
        let ready = ContinuousClock.now.advanced(by: .seconds(5))
        while player.progress < 0.1 && ContinuousClock.now < ready {
            try await Task.sleep(for: .milliseconds(10))
        }
        player.queue(url: second, headers: [:], transition: PCMTransition(duration: 1, outgoingTrim: 1.5))
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        while ContinuousClock.now < deadline, player.state != .stopped {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(player.state, .stopped)
        let (pcm, rate) = lock.withLock { (capture, sampleRate) }
        let start = try XCTUnwrap(pcm.firstIndex { abs($0) > 0.000015 })
        let end = try XCTUnwrap(pcm.lastIndex { abs($0) > 0.000015 })
        // 3 s of music, then 3 s of the next song, overlapping by 1 s. Without the trim: 6.5 s.
        XCTAssertEqual(Double(end - start) / rate, 5, accuracy: Double(maxFramesPerSlice) / rate + 0.02)
        // No gap anywhere: every 20 ms between the two ends carries signal.
        let step = Int(rate * 0.02)
        for from in stride(from: start, to: end - step, by: step) {
            XCTAssertGreaterThan(pcm[from..<(from + step)].map(abs).max() ?? 0, 0.000015,
                                 "silence at \(Double(from - start) / rate) s")
        }
    }

    func testRemovingBufferedSuccessorWhileOverlappingDoesNotPromoteIt() async throws {
        let first = try fixture(rate: 44_100, hz: 400, channels: 2)
        let second = try fixture(rate: 44_100, hz: 800, channels: 2)
        defer { for url in [first, second] { try? FileManager.default.removeItem(at: url) } }
        let player = AudioPlayer()
        defer { player.stop() }
        player.play(url: first)
        let ready = ContinuousClock.now.advanced(by: .seconds(5))
        while player.progress < 0.1 && ContinuousClock.now < ready {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertGreaterThanOrEqual(player.progress, 0.1)
        player.queue(url: second, headers: [:], transition: PCMTransition(duration: 1))
        let onset = ContinuousClock.now.advanced(by: .seconds(5))
        while !player.isMixingTransition && ContinuousClock.now < onset {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(player.isMixingTransition)
        player.removeFromQueue(url: second)
        let end = ContinuousClock.now.advanced(by: .seconds(5))
        var progressRewound = false
        while player.state != .stopped && ContinuousClock.now < end {
            if player.state == .playing && player.progress < 1 { progressRewound = true }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(progressRewound)
        XCTAssertEqual(player.state, .stopped)
        XCTAssertNil(player.entriesQueue.firstBuffered())
        XCTAssertFalse(player.isMixingTransition)
    }
}
#endif
