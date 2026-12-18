#if os(macOS)
import AVFoundation
import XCTest
@testable import AudioStreaming

/// Observe the actual mixer tap, not the player clock. One second at 400 Hz
/// followed by one second at 800 Hz has a known number of rising crossings
/// on either side of the join. Output is deliberately below -66 dBFS.
final class GaplessRenderedPCMTests: XCTestCase {
    private func fixture(hz: Double, rate: Int = 44_100, channels: AVAudioChannelCount = 2) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: channels))
        let count = AVAudioFrameCount(2 * rate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        buffer.frameLength = count
        for i in 0..<Int(count) {
            // Distinct lead-in / lead-out: the output device can drop its final tap callback
            // on stop, so measure only the two complete 1 s intervals around the join.
            let marker = hz == 400 && i < rate ? 200 : (hz == 800 && i >= rate ? 1200 : hz)
            let value = Float(0.0004 * sin(2 * .pi * marker * Double(i) / Double(rate)))
            for channel in 0..<Int(channels) {
                buffer.floatChannelData![channel][i] = value
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    func testPauseBeforeSourceOpensHoldsAudioUntilExplicitResume() async throws {
        let url = try fixture(hz: 400)
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        defer { player.stop() }

        // Keep play() in pendingNext until after the pause command has returned.
        player.sourceQueue.suspend()
        player.play(url: url)
        player.pause()
        player.sourceQueue.resume()
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertFalse(player.isEngineRunning)
        XCTAssertEqual(player.state, .paused)
        XCTAssertEqual(player.progress, 0, accuracy: 0.01)

        player.resume()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while player.progress < 0.15 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertGreaterThanOrEqual(player.progress, 0.15)
        player.pause()
        let position = player.progress
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(player.isEngineRunning)
        XCTAssertEqual(player.progress, position, accuracy: 0.01)
    }

    func testStopBeforeSourceOpensKeepsOutputStopped() async throws {
        let url = try fixture(hz: 400)
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AudioPlayer()
        player.sourceQueue.suspend()
        player.play(url: url)
        player.stop()
        player.sourceQueue.resume()
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertFalse(player.isEngineRunning)
        XCTAssertEqual(player.state, .stopped)
        XCTAssertEqual(player.progress, 0, accuracy: 0.01)
    }

    func testPreparedPCMJoinHasNoExtraSilenceRepeatedCyclesOrImpulse() async throws {
        try await checkPreparedPCMJoin(incomingSampleRate: 44_100)
    }

    func testPreparedPCMJoinFrom44100To48000() async throws {
        try await checkPreparedPCMJoin(incomingSampleRate: 48_000)
    }

    func testPreparedPCMJoinWithMonoIncoming() async throws {
        try await checkPreparedPCMJoin(incomingSampleRate: 48_000, incomingChannels: 1)
    }

    private func checkPreparedPCMJoin(incomingSampleRate: Int, incomingChannels: AVAudioChannelCount = 2) async throws {
        let a = try fixture(hz: 400), b = try fixture(hz: 800, rate: incomingSampleRate, channels: incomingChannels)
        defer { for url in [a,b] { try? FileManager.default.removeItem(at: url) } }
        try await checkPreparedPCMJoin(a: a, b: b, captureLabel: "WAV 44100 stereo -> \(incomingSampleRate) with \(incomingChannels) channel(s)")
    }

    func testEncodedDecoderBoundariesUsingFixtures() async throws {
        guard let directory = ProcessInfo.processInfo.environment["LUMA_GAPLESS_FIXTURES"] else {
            throw XCTSkip("Run scripts/host-tests/run-zero-base-rendered-gapless.sh to generate encoded fixtures.")
        }
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        let supported = ["wav", "flac", "alac.m4a", "aac.m4a", "mp3", "vbr.mp3", "alac.caf"]
        let selected = ProcessInfo.processInfo.environment["LUMA_GAPLESS_CODECS"]?.split(separator: ",").map(String.init)
        let codecs = selected.map { Set($0) } ?? Set(supported)
        XCTAssertFalse(codecs.isEmpty)
        XCTAssertTrue(codecs.isSubset(of: Set(supported)))
        for suffix in supported where codecs.contains(suffix) {
            for rate in [44_100, 48_000] {
                let label = "\(suffix) 44100 -> \(rate)"
                do {
                    try await checkPreparedPCMJoin(a: root.appendingPathComponent("a-44100.\(suffix)"),
                        b: root.appendingPathComponent("b-\(rate).\(suffix)"), captureLabel: label)
                } catch {
                    XCTFail("\(label): \(error)")
                }
            }
        }
    }

    private func checkPreparedPCMJoin(a: URL, b: URL, captureLabel: String) async throws {
        let player = AudioPlayer()
        let lock = NSLock()
        var samples = [Float]()
        samples.reserveCapacity(440_000)
        var rate: Double = 0
        player.frameFiltering.add(entry: "boundary") { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            lock.withLock {
                rate = buffer.format.sampleRate
                if samples.count + Int(buffer.frameLength) <= 440_000 {
                    samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
                }
            }
        }
        defer { player.stop(); player.frameFiltering.remove(entry: "boundary") }
        player.play(url: a)
        let startup = ContinuousClock.now.advanced(by: .seconds(8))
        while player.progress < 0.1 && ContinuousClock.now < startup {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertGreaterThanOrEqual(player.progress, 0.1, captureLabel)
        player.queue(url: b)
        let deadline = ContinuousClock.now.advanced(by: .seconds(7))
        while ContinuousClock.now < deadline {
            if player.state == .stopped && lock.withLock({ !samples.isEmpty }) { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let (pcm, sampleRate) = lock.withLock { (samples, rate) }
        let start = try XCTUnwrap(pcm.firstIndex { abs($0) > 0.00002 })
        let end = try XCTUnwrap(pcm.lastIndex { abs($0) > 0.00002 })
        let crossings = ((start + 1)...end).filter { pcm[$0 - 1] <= 0 && pcm[$0] > 0 }
        let periods = zip(crossings.dropFirst(), crossings).map { Double($0 - $1) / sampleRate }
        XCTAssertEqual(periods.filter { abs($0 - 1/400.0) < 0.0001 }.count, 400, accuracy: 3, captureLabel)
        XCTAssertEqual(periods.filter { abs($0 - 1/800.0) < 0.0001 }.count, 800, accuracy: 3, captureLabel)
        let first = try XCTUnwrap(periods.firstIndex { abs($0 - 1/400.0) < 0.0001 })
        let last = try XCTUnwrap(periods.lastIndex { abs($0 - 1/800.0) < 0.0001 })
        let spanFrames = crossings[last + 1] - crossings[first]
        let maxPeriod = try XCTUnwrap(periods[first...last].max())
        XCTAssertEqual(Double(spanFrames) / sampleRate, 2, accuracy: 0.003, captureLabel)
        XCTAssertLessThan(maxPeriod, 0.003, "\(captureLabel): unexpected silent interval between cycles")
        let junction = crossings[try XCTUnwrap(periods.firstIndex { abs($0 - 1/800.0) < 0.0001 })]
        let window = Int(sampleRate * 0.02)
        func peakStep(_ range: Range<Int>) -> Float {
            range.map { abs(pcm[$0] - pcm[$0 - 1]) }.max() ?? 0
        }
        // Compare the join to the *rendered* control signal. Device/mixer gain,
        // dithering and integer sample quantization need not preserve generator amplitude.
        let reference = peakStep((junction + window)..<(junction + window * 10))
        let atJoin = peakStep((junction - window)..<(junction + window))
        print("Rendered \(captureLabel) at \(sampleRate) Hz: span \(spanFrames) frames, max period \(maxPeriod * sampleRate) frames, peak step \(atJoin), control \(reference)")
        // A lossy encoding can already contain a steeper edge than the continuous tone.
        // Compare that edge with the independently decoded and trimmed source PCM too.
        let encodedReference = try referenceJoinStep(a: a, b: b, window: window) ?? 0
        XCTAssertLessThanOrEqual(atJoin, max(reference * 1.1, encodedReference * 1.15),
            "\(captureLabel): unexpected broadband step at the join")
    }

    private func referenceJoinStep(a: URL, b: URL, window: Int) throws -> Float? {
        let from = a.appendingPathExtension("reference"), to = b.appendingPathExtension("reference")
        guard FileManager.default.fileExists(atPath: from.path), FileManager.default.fileExists(atPath: to.path) else { return nil }
        func samples(_ url: URL) throws -> [Float] {
            try Data(contentsOf: url).withUnsafeBytes { bytes in
                stride(from: 0, to: bytes.count, by: 4).map { index in
                    Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: index, as: UInt32.self)))
                }
            }
        }
        let join = Array(try samples(from).suffix(window)) + Array(try samples(to).prefix(window))
        return zip(join.dropFirst(), join).map { abs($0 - $1) }.max()
    }
}
#endif
