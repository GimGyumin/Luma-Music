#if os(macOS)
import Foundation
import XCTest
@testable import AudioStreaming

final class ProgressiveCrossfadeTests: XCTestCase {
    func testMixesUnknownLengthTranscodesFromTheStart() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let codec = env["LUMA_TRANSCODE_FIXTURE"], ["aac", "mp3"].contains(codec),
              let root = env["LUMA_AUTOMIX_HTTP_ROOT"] else {
            throw XCTSkip("Requires the subsonic-aac or subsonic-mp3 loopback profile")
        }
        let outgoing = try XCTUnwrap(URL(string: "\(root)/rest/stream.view?id=outgoing&format=\(codec)"))
        let incoming = try XCTUnwrap(URL(string: "\(root)/rest/stream.view?id=incoming&format=\(codec)"))
        let player = AudioPlayer(configuration: AudioPlayerConfiguration(bufferSizeInSeconds: 30, enableLogs: false))
        defer { player.stop() }
        let headers = ["X-Playback-Fixture": "automix"]
        player.play(url: outgoing, headers: headers, capturesTransitionAnalysis: true)
        let ready = ContinuousClock.now.advanced(by: .seconds(6))
        while player.progress < 0.1 && ContinuousClock.now < ready { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertGreaterThanOrEqual(player.progress, 0.1)
        player.queue(url: incoming, headers: headers, transition: PCMTransition(duration: 6))
        let end = ContinuousClock.now.advanced(by: .seconds(19))
        var mixed = false
        var heardHead = 0.0
        while ContinuousClock.now < end && heardHead == 0 {
            mixed = mixed || player.isMixingTransition
            heardHead = player.overlappedHeadDuration(for: incoming)
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertTrue(mixed)
        XCTAssertEqual(heardHead, 6, accuracy: 1 / 44_100.0)
    }
}
#endif
