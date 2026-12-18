import Foundation
import XCTest
@testable import AudioStreaming

final class PCMTransitionAnalysisTests: XCTestCase {
    func testBoundedWindowsRetainTheAudibleTimelineAcrossPacketBoundaries() throws {
        let capture = PCMTransitionAnalysisCapture()
        let rate = Int(PCMTransitionAnalysisCapture.sourceRate)
        let count = rate * 15 + 3
        let chunkSize = 1003
        var samples = [Float](repeating: 0, count: chunkSize * 2)
        for start in stride(from: 0, to: count, by: chunkSize) {
            let length = min(chunkSize, count - start)
            for frame in 0..<length {
                let second = Float((start + frame) / rate)
                samples[frame * 2] = second
                samples[frame * 2 + 1] = 0
            }
            samples.withUnsafeBufferPointer {
                capture.append(stereo: $0.baseAddress!, startFrame: start, count: length)
            }
        }
        XCTAssertNil(capture.outro())
        capture.finish(frame: count)
        let intro = try XCTUnwrap(capture.intro())
        let outro = try XCTUnwrap(capture.outro())
        XCTAssertEqual(intro.count, Int(12 * PCMTransitionAnalysisCapture.rate))
        XCTAssertEqual(outro.samples.count, intro.count)
        XCTAssertEqual(outro.start, 3)
        XCTAssertEqual(outro.duration, 15 + 3.0 / Double(rate), accuracy: 0.0000001)
        XCTAssertEqual(intro.first, 0)
        XCTAssertEqual(intro.last, 5.5)
        XCTAssertEqual(outro.samples.first, 1.5)
        XCTAssertEqual(outro.samples.last, 7)
    }

    func testDiscontinuityCannotTurnMidTrackDataIntoAnIntro() {
        let capture = PCMTransitionAnalysisCapture()
        let rate = Int(PCMTransitionAnalysisCapture.sourceRate)
        let count = rate * 9
        let samples = [Float](repeating: 1, count: count * 2)
        samples.withUnsafeBufferPointer {
            capture.append(stereo: $0.baseAddress!, startFrame: 0, count: rate)
            capture.append(stereo: $0.baseAddress!, startFrame: rate * 10 + 1, count: count)
        }
        capture.finish(frame: rate * 19 + 1)
        XCTAssertNil(capture.intro())
        XCTAssertEqual(capture.outro()?.start, 10 + 4.0 / Double(rate))
        capture.reset()
        XCTAssertNil(capture.outro())
    }
}

#if os(macOS)
final class RemotePCMTransitionTests: XCTestCase {
    func testPreparedStreamCanAcceptAnAnalyzedTransitionWithoutRestartingEitherEntry() async throws {
        guard let address = ProcessInfo.processInfo.environment["LUMA_AUTOMIX_HTTP_ROOT"] else {
            throw XCTSkip("Run scripts/host-tests/run-zero-base-stream-automix.sh for the loopback fixture.")
        }
        let base = try XCTUnwrap(URL(string: address))
        let outgoing = base.appendingPathComponent("outgoing.wav")
        let incoming = base.appendingPathComponent("incoming.wav")
        let headers = ["X-Playback-Fixture": "automix"]
        let player = AudioPlayer(configuration: AudioPlayerConfiguration(
            flushQueueOnSeek: false, bufferSizeInSeconds: 30, enableLogs: false))
        defer { player.stop() }
        player.play(url: outgoing, headers: headers, capturesTransitionAnalysis: true)
        let ready = ContinuousClock.now.advanced(by: .seconds(6))
        while player.progress < 0.1, ContinuousClock.now < ready {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThanOrEqual(player.progress, 0.1)
        player.queue(url: incoming, headers: headers, capturesTransitionAnalysis: true)
        let prepareBy = ContinuousClock.now.advanced(by: .seconds(9))
        var input: PCMTransitionAnalysis?
        while input == nil, ContinuousClock.now < prepareBy {
            input = player.transitionAnalysis(outgoingURL: outgoing, incomingURL: incoming)
            if input == nil { try await Task.sleep(for: .milliseconds(20)) }
        }
        let windows = try XCTUnwrap(input)
        XCTAssertEqual(windows.sampleRate, 11_025)
        XCTAssertEqual(windows.outgoingDuration, 14, accuracy: 0.002)
        XCTAssertEqual(windows.outgoingTailStart, 2, accuracy: 0.002)
        XCTAssertEqual(Double(windows.incomingHead.count) / windows.sampleRate, 9, accuracy: 0.002)
        XCTAssertFalse(player.applyAnalyzedTransition(PCMTransition(duration: 2),
            outgoingID: windows.outgoingID, incomingID: AudioEntryId(id: incoming.absoluteString)))
        XCTAssertTrue(player.applyAnalyzedTransition(PCMTransition(duration: 2),
            outgoingID: windows.outgoingID, incomingID: windows.incomingID))
        let overlapBy = ContinuousClock.now.advanced(by: .seconds(16))
        while !player.isMixingTransition, ContinuousClock.now < overlapBy {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(player.isMixingTransition)
        print("Stream capture at \(windows.sampleRate) Hz: tail origin \(windows.outgoingTailStart) s, blend began at \(player.progress) s")
    }

    /// The Lossless tier plays a high-resolution original through this engine,
    /// which converts it to its 44.1 kHz output, and blends it like any song.
    func testHighResolutionFlacIsConvertedAndCanBlend() async throws {
        guard let address = ProcessInfo.processInfo.environment["LUMA_AUTOMIX_HTTP_ROOT"] else {
            throw XCTSkip("Run scripts/host-tests/run-zero-base-stream-automix.sh for the loopback fixture.")
        }
        guard ProcessInfo.processInfo.environment["LUMA_AUTOMIX_PROFILE"] == "range" else {
            throw XCTSkip("Covered by the range profile.")
        }
        let base = try XCTUnwrap(URL(string: address))
        let outgoing = base.appendingPathComponent("hires-96000.flac")
        let incoming = base.appendingPathComponent("hires-192000.flac")
        let headers = ["X-Playback-Fixture": "automix"]
        let player = AudioPlayer(configuration: AudioPlayerConfiguration(
            flushQueueOnSeek: false, bufferSizeInSeconds: 30, enableLogs: false))
        defer { player.stop() }
        player.play(url: outgoing, headers: headers)
        player.queue(url: incoming, headers: headers, transition: PCMTransition(duration: 3), playbackGain: 1)
        let started = ContinuousClock.now.advanced(by: .seconds(6))
        while player.progress < 0.5, ContinuousClock.now < started {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThanOrEqual(player.progress, 0.5, "96 kHz FLAC did not start")
        XCTAssertEqual(player.duration, 12, accuracy: 0.1)
        let mixBy = ContinuousClock.now.advanced(by: .seconds(15))
        while !player.isMixingTransition, ContinuousClock.now < mixBy {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(player.isMixingTransition, "no blend into the 192 kHz FLAC")
        let nextBy = ContinuousClock.now.advanced(by: .seconds(8))
        while player.isMixingTransition || player.progress > 6, ContinuousClock.now < nextBy {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(player.duration, 12, accuracy: 0.1, "192 kHz FLAC duration")
        let advanceBy = ContinuousClock.now.advanced(by: .seconds(4))
        let after = player.progress
        while player.progress < after + 1, ContinuousClock.now < advanceBy {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThanOrEqual(player.progress, after + 1, "192 kHz FLAC did not keep playing")
        print("Hi-res FLAC: 96 kHz → 192 kHz blend, second track at \(player.progress) s")
    }

    /// A full-length track, entered by seeking: the successor's 12-second head
    /// must be decoded while a long blend still fits, not seconds before the end.
    func testLongTrackIsReadyForAnAnalysedBlendAfterASeek() async throws {
        guard let address = ProcessInfo.processInfo.environment["LUMA_AUTOMIX_HTTP_ROOT"] else {
            throw XCTSkip("Run scripts/host-tests/run-zero-base-stream-automix.sh for the loopback fixture.")
        }
        // Seeking a stream needs HTTP range requests.
        guard ProcessInfo.processInfo.environment["LUMA_AUTOMIX_PROFILE"] == "range" else {
            throw XCTSkip("The loopback server for this profile does not serve ranges.")
        }
        let base = try XCTUnwrap(URL(string: address))
        let outgoing = base.appendingPathComponent("long-outgoing.wav")
        let incoming = base.appendingPathComponent("long-incoming.wav")
        let headers = ["X-Playback-Fixture": "automix"]
        let player = AudioPlayer(configuration: AudioPlayerConfiguration(
            flushQueueOnSeek: false, bufferSizeInSeconds: 30, enableLogs: false))
        defer { player.stop() }
        player.play(url: outgoing, headers: headers, capturesTransitionAnalysis: true)
        let ready = ContinuousClock.now.advanced(by: .seconds(6))
        while player.progress < 0.1, ContinuousClock.now < ready {
            try await Task.sleep(for: .milliseconds(20))
        }
        player.queue(url: incoming, headers: headers, capturesTransitionAnalysis: true)
        player.seek(to: 45)
        let prepareBy = ContinuousClock.now.advanced(by: .seconds(40))
        var input: PCMTransitionAnalysis?
        while input == nil, ContinuousClock.now < prepareBy {
            input = player.transitionAnalysis(outgoingURL: outgoing, incomingURL: incoming)
            if input == nil { try await Task.sleep(for: .milliseconds(50)) }
        }
        let windows = try XCTUnwrap(input, "no analysis windows after a seek")
        let remaining = windows.outgoingDuration - player.progress
        print("Analysis ready with \(remaining) s left (tail origin \(windows.outgoingTailStart) s, duration \(windows.outgoingDuration) s)")
        XCTAssertEqual(windows.outgoingDuration, 80, accuracy: 0.05)
        XCTAssertGreaterThan(remaining, 14, "a 12-second blend no longer fits")
        XCTAssertTrue(player.applyAnalyzedTransition(PCMTransition(duration: 10),
            outgoingID: windows.outgoingID, incomingID: windows.incomingID))
        let overlapBy = ContinuousClock.now.advanced(by: .seconds(30))
        while !player.isMixingTransition, ContinuousClock.now < overlapBy {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(player.isMixingTransition)
        print("Blend began with \(80 - player.progress) s left")
    }
}
#endif
