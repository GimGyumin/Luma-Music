import Foundation
import XCTest
@testable import AudioStreaming

final class CafStreamLayoutTests: XCTestCase {
    func testLatePacketTableMovesAheadOfAudioAndKeepsSeekOffsets() throws {
        let header = Data([0x63, 0x61, 0x66, 0x66, 0, 1, 0, 0])
        let audio = chunk("data", payload: Data(repeating: 0x17, count: 12))
        let table = chunk("pakt", payload: Data(repeating: 0x23, count: 28))
        let original = header + audio + table
        try withFile(original) { url in
            let layout = try XCTUnwrap(CafStreamLayout.read(from: url, byteCount: original.count))
            XCTAssertEqual(layout.streamLength, original.count)
            let prefix = layout.insertingPacketTable(in: header, fileOffset: 0)
            let audioWithTable = layout.insertingPacketTable(in: audio, fileOffset: header.count)
            XCTAssertEqual(prefix + audioWithTable, header + table + audio)
            let firstAudioByte = header.count + table.count + 12 + 4
            XCTAssertEqual(layout.fileOffset(for: firstAudioByte), header.count + 12 + 4)
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
        let alreadyOptimized = header + table + audio
        try withFile(alreadyOptimized) { url in
            XCTAssertNil(try CafStreamLayout.read(from: url, byteCount: alreadyOptimized.count))
        }
    }

    func testTruncatedPacketTableIsNotUsedAsAHeader() throws {
        let header = Data([0x63, 0x61, 0x66, 0x66, 0, 1, 0, 0])
        let audio = chunk("data", payload: Data(repeating: 0x17, count: 12))
        let table = chunk("pakt", payload: Data(repeating: 0x23, count: 28))
        let truncated = header + audio + Data(table.prefix(18))
        try withFile(truncated) { url in
            XCTAssertNil(try CafStreamLayout.read(from: url, byteCount: truncated.count))
        }
    }

    private func chunk(_ tag: String, payload: Data) -> Data {
        var size = UInt64(payload.count).bigEndian
        return Data(tag.utf8) + withUnsafeBytes(of: &size) { Data($0) } + payload
    }

    private func withFile(_ bytes: Data, check: (URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try bytes.write(to: url)
        try check(url)
    }
}
