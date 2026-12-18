import AVFoundation
import XCTest
@testable import AudioStreaming

final class PCMRenderBufferTests: XCTestCase {
    func testWrappedReadPadsOutputAndCountsOnlySourceFrames() throws {
        try checkPartialRead(muted: false)
    }

    func testMutedReadAdvancesTheRingAndReturnsSilence() throws {
        try checkPartialRead(muted: true)
    }

    func testLateSuccessorShortensOnlyFixedFadeWithOneSecondBuffered() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32,
            sampleRate: 8_000, channels: 2, interleaved: true))
        func begunOverlap(fixed: Bool, remaining: Int, bufferedHead: Int) throws -> Int? {
            let player = AudioPlayerContext()
            let renderer = AudioRendererContext(configuration: .default, outputAudioFormat: format)
            let processor = AudioPlayerRenderProcessor(playerContext: player, rendererContext: renderer,
                outputAudioFormat: format.basicStreamDescription)
            let source = FileAudioSource(url: URL(fileURLWithPath: "/fixture.wav"), underlyingQueue: .main)
            let outgoing = AudioEntry(source: source, entryId: AudioEntryId(id: "a"), outputAudioFormat: format)
            let incoming = AudioEntry(source: source, entryId: AudioEntryId(id: "b"), outputAudioFormat: format)
            outgoing.framesState.lastFrameQueued = 48_000
            outgoing.framesState.queued = 48_000
            outgoing.framesState.played = 48_000 - remaining
            incoming.setTransition(PCMTransition(duration: 6, allowsShorterOverlap: fixed))
            incoming.framesState.queued = bufferedHead
            player.audioPlayingEntry = outgoing
            player.audioReadingEntry = incoming
            player.setInternalState(to: .playing)
            processor.firstBufferedEntry = { incoming }
            renderer.bufferContext.frameUsedCount = UInt32(remaining + bufferedHead)
            let samples = try XCTUnwrap(renderer.audioBuffer.mData).assumingMemoryBound(to: Float.self)
            samples.update(repeating: 0.1, count: (remaining + bufferedHead) * 2)
            var output = [Float](repeating: 0, count: 256)
            output.withUnsafeMutableBytes { storage in
                renderer.inOutAudioBufferList.pointee.mBuffers.mData = storage.baseAddress
                renderer.inOutAudioBufferList.pointee.mBuffers.mDataByteSize = UInt32(storage.count)
                _ = processor.inRender(inNumberFrames: 128)
            }
            return renderer.overlap?.frames
        }
        XCTAssertEqual(try begunOverlap(fixed: true, remaining: 16_000, bufferedHead: 16_000), 16_000)
        XCTAssertNil(try begunOverlap(fixed: true, remaining: 16_000, bufferedHead: 15_999))
        XCTAssertNil(try begunOverlap(fixed: true, remaining: 7_999, bufferedHead: 16_000))
        XCTAssertNil(try begunOverlap(fixed: false, remaining: 16_000, bufferedHead: 16_000))
    }

    func testOverlapKeepsExactFrameCursorAcrossPauseAndPromotion() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32,
            sampleRate: 8_000, channels: 2, interleaved: true))
        let player = AudioPlayerContext()
        let renderer = AudioRendererContext(configuration: .default, outputAudioFormat: format)
        let processor = AudioPlayerRenderProcessor(playerContext: player, rendererContext: renderer,
            outputAudioFormat: format.basicStreamDescription)
        let source = FileAudioSource(url: URL(fileURLWithPath: "/fixture.wav"), underlyingQueue: .main)
        let outgoing = AudioEntry(source: source, entryId: AudioEntryId(id: "outgoing"), outputAudioFormat: format)
        let incoming = AudioEntry(source: source, entryId: AudioEntryId(id: "incoming"), outputAudioFormat: format)
        outgoing.framesState.queued = 4
        outgoing.framesState.lastFrameQueued = 4
        incoming.framesState.queued = 7
        incoming.setTransition(PCMTransition(duration: 3.0 / 8_000, incomingOffset: 1.0 / 8_000))
        player.audioPlayingEntry = outgoing
        player.audioReadingEntry = incoming
        player.setInternalState(to: .playing)
        processor.firstBufferedEntry = { incoming }
        processor.audioFinishedPlaying = { _ in player.audioPlayingEntry = incoming }
        let ring = renderer.bufferContext
        ring.frameUsedCount = 11
        let samples = try XCTUnwrap(renderer.audioBuffer.mData).assumingMemoryBound(to: Float.self)
        for index in 0..<22 { samples[index] = index < 8 ? 0.5 : 0.25 }

        func render(_ frames: UInt32) -> [Float] {
            var result = [Float](repeating: -1, count: Int(frames) * 2)
            result.withUnsafeMutableBytes { storage in
                renderer.inOutAudioBufferList.pointee.mBuffers.mData = storage.baseAddress
                renderer.inOutAudioBufferList.pointee.mBuffers.mDataByteSize = UInt32(storage.count)
                _ = processor.inRender(inNumberFrames: frames)
            }
            return result
        }
        XCTAssertEqual(render(2), [0.5, 0.5, 0.5, 0.5])
        XCTAssertEqual(renderer.overlap?.consumed, 1)
        player.setInternalState(to: .paused)
        XCTAssertEqual(render(2), [0, 0, 0, 0])
        XCTAssertEqual(ring.frameStartIndex, 2)
        XCTAssertEqual(renderer.overlap?.consumed, 1)
        player.setInternalState(to: .playing)
        let ending = render(4)
        XCTAssertEqual(ending[0], 0.75 / sqrt(2), accuracy: 0.00001)
        XCTAssertEqual(Array(ending.dropFirst(2)), [0.25, 0.25, 0.25, 0.25, 0.25, 0.25])
        XCTAssertEqual(outgoing.framesPlayed, 4)
        XCTAssertEqual(incoming.framesPlayed, 6)
        XCTAssertEqual(incoming.framesState.overlappedHead, 3) // 1 skipped intro frame is not listening time.
        XCTAssertEqual(ring.frameUsedCount, 1)
        XCTAssertEqual(ring.frameStartIndex, 10)
    }

    private func checkPartialRead(muted: Bool) throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000, channels: 2, interleaved: true))
        let player = AudioPlayerContext()
        let renderer = AudioRendererContext(configuration: .default, outputAudioFormat: format)
        let processor = AudioPlayerRenderProcessor(playerContext: player, rendererContext: renderer,
            outputAudioFormat: format.basicStreamDescription)
        let source = FileAudioSource(url: URL(fileURLWithPath: "/fixture.wav"),
            underlyingQueue: DispatchQueue(label: "pcm-render-test"))
        let entry = AudioEntry(source: source, entryId: AudioEntryId(id: "fixture"), outputAudioFormat: format)
        entry.framesState.queued = 3
        player.audioPlayingEntry = entry
        player.audioReadingEntry = entry
        player.setInternalState(to: .playing)
        player.muted.write { $0 = muted }

        let ring = renderer.bufferContext
        ring.frameStartIndex = ring.totalFrameCount - 1
        ring.frameUsedCount = 3
        let ringBytes = try XCTUnwrap(renderer.audioBuffer.mData)
        let first = Int(ring.frameStartIndex) * Int(ring.sizeInBytes)
        ringBytes.storeBytes(of: Float(1), toByteOffset: first, as: Float.self)
        ringBytes.storeBytes(of: Float(2), toByteOffset: first + 4, as: Float.self)
        for (sample, value) in [Float(3), 4, 5, 6].enumerated() {
            ringBytes.storeBytes(of: value, toByteOffset: sample * 4, as: Float.self)
        }

        var output = [Float](repeating: -1, count: 10)
        try output.withUnsafeMutableBytes { storage in
            renderer.inOutAudioBufferList.pointee.mBuffers.mData = storage.baseAddress
            renderer.inOutAudioBufferList.pointee.mBuffers.mDataByteSize = UInt32(storage.count)
            let rendered = try XCTUnwrap(processor.inRender(inNumberFrames: 5))
            XCTAssertEqual(rendered.pointee.mBuffers.mDataByteSize, 40)
        }
        XCTAssertEqual(output, muted ? Array(repeating: 0, count: 10) : [1, 2, 3, 4, 5, 6, 0, 0, 0, 0])
        XCTAssertEqual(ring.frameStartIndex, 2)
        XCTAssertEqual(ring.frameUsedCount, 0)
        XCTAssertEqual(entry.framesPlayed, 3)
    }
}
