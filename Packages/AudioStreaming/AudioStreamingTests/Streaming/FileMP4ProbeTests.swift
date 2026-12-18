import Foundation
import XCTest
@testable import AudioStreaming

final class FileMP4ProbeTests: XCTestCase {
    private final class Capture: AudioStreamSourceDelegate {
        let finished = XCTestExpectation(description: "read MP4")
        var data = Data()
        var error: Error?
        func dataAvailable(source: CoreAudioStreamSource, data: Data) { self.data.append(data) }
        func endOfFileOccurred(source: CoreAudioStreamSource) { finished.fulfill() }
        func errorOccurred(source: CoreAudioStreamSource, error: Error) {
            self.error = error
            finished.fulfill()
        }
        func metadataReceived(data: [String: String]) {}
    }

    func testFastStartHeaderSplitAcrossReadsPreservesEveryByte() throws {
        func atom(_ name: String, _ payload: [UInt8]) -> Data {
            var length = UInt32(payload.count + 8).bigEndian
            return withUnsafeBytes(of: &length) { Data($0) } + Data(name.utf8) + Data(payload)
        }
        let file = atom("ftyp", Array("M4A ".utf8) + [0, 0, 0, 0])
            + atom("free", Array(repeating: 0, count: 32))
            + atom("moov", []) + atom("mdat", [10, 20, 30, 40])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let queue = DispatchQueue(label: "mp4-probe-test")
        let source = FileAudioSource(url: url, underlyingQueue: queue, readSize: 16)
        let capture = Capture()
        source.delegate = capture
        queue.sync { source.seek(at: 0) }
        wait(for: [capture.finished], timeout: 5)
        queue.sync { source.close() }
        XCTAssertNil(capture.error)
        XCTAssertEqual(capture.data, file)
    }
}
