// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import OSLog
import Testing
import Foundation
@testable import Luma

@Suite("AudioFaststartRemuxer — detection + skip paths")
struct AudioFaststartRemuxerTests {

    private typealias Remuxer = AudioFaststartRemuxer

    // MARK: - Hand-built ISO-BMFF boxes

    /// Big-endian bytes of an unsigned integer, most significant byte first.
    private func bigEndianBytes<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }

    private func zeros(_ count: Int) -> [UInt8] {
        [UInt8](repeating: 0, count: count)
    }

    /// Regular box: 32-bit size (header included), four-character type, zero-filled body.
    private func box(_ type: String, payload: Int) -> [UInt8] {
        bigEndianBytes(UInt32(8 + payload)) + Array(type.utf8) + zeros(payload)
    }

    /// Large box: the 32-bit size is the marker 1 and a 64-bit size follows the type.
    private func largeBox(_ type: String, payload: Int) -> [UInt8] {
        bigEndianBytes(UInt32(1)) + Array(type.utf8) + bigEndianBytes(UInt64(16 + payload)) + zeros(payload)
    }

    /// Open-ended box: a size of 0 means "until end of file", so it may only come last.
    private func toEndBox(_ type: String, payload: Int) -> [UInt8] {
        bigEndianBytes(UInt32(0)) + Array(type.utf8) + zeros(payload)
    }

    /// Writes `bytes` to a uniquely named file in the temporary directory.
    private func scratchFile(_ bytes: [UInt8], ext: String) throws -> URL {
        let name = "remux-test-" + UUID().uuidString + "." + ext
        let location = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try Data(bytes).write(to: location)
        return location
    }

    private func discard(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
    }

    /// A FLAC stream header followed by padding: valid audio bytes, but no `ftyp`.
    private var flacBytes: [UInt8] {
        Array("fLaC".utf8) + zeros(64)
    }

    // MARK: - classify(boxTypes:)

    @Test("moov before mdat is faststart", arguments: [
        ["ftyp", "moov", "mdat"],
        ["ftyp", "free", "moov", "free", "mdat"],
    ])
    func moovFirstIsFaststart(_ order: [String]) {
        #expect(Remuxer.classify(boxTypes: order) == .faststart)
    }

    @Test("mdat before moov needs remux", arguments: [
        ["ftyp", "mdat", "moov"],
        ["ftyp", "free", "mdat", "moov"],
    ])
    func mdatFirstNeedsRemux(_ order: [String]) {
        #expect(Remuxer.classify(boxTypes: order) == .needsRemux)
    }

    @Test("no ftyp is not an MP4", arguments: [
        ["moov", "mdat"],
        [],
    ])
    func noFtypIsNotMP4(_ order: [String]) {
        #expect(Remuxer.classify(boxTypes: order) == .notMP4)
    }

    @Test("no moov (or no mdat) is treated as faststart / no-op", arguments: [
        ["ftyp", "mdat"], // no index to move, so nothing can be improved
        ["ftyp", "moov"], // no media data behind the index
    ])
    func missingMoovOrMdatIsFaststart(_ order: [String]) {
        #expect(Remuxer.classify(boxTypes: order) == .faststart)
    }

    // MARK: - topLevelBoxTypes(in:)

    @Test("in-memory parser reads ordered top-level box types")
    func parsesInMemoryBoxOrder() {
        let indexFirst = box("ftyp", payload: 8) + box("moov", payload: 16) + box("mdat", payload: 32)
        #expect(Remuxer.topLevelBoxTypes(in: Data(indexFirst)) == ["ftyp", "moov", "mdat"])

        let mediaFirst = box("ftyp", payload: 8) + box("mdat", payload: 64) + box("moov", payload: 16)
        #expect(Remuxer.topLevelBoxTypes(in: Data(mediaFirst)) == ["ftyp", "mdat", "moov"])
    }

    @Test("parser handles 64-bit largesize and size==0 (to-EOF) boxes")
    func parsesLargeAndToEndBoxes() {
        let withLargeMedia = Data(box("ftyp", payload: 8) + largeBox("mdat", payload: 40) + box("moov", payload: 8))
        let largeOrder = Remuxer.topLevelBoxTypes(in: withLargeMedia)
        #expect(largeOrder == ["ftyp", "mdat", "moov"])
        #expect(Remuxer.classify(boxTypes: largeOrder) == .needsRemux)

        let withOpenEndedMedia = Data(box("ftyp", payload: 8) + box("moov", payload: 8) + toEndBox("mdat", payload: 24))
        #expect(Remuxer.topLevelBoxTypes(in: withOpenEndedMedia) == ["ftyp", "moov", "mdat"])
    }

    // MARK: - topLevelBoxTypes(atPath:)

    @Test("file scanner reads box order from disk and classifies mdat-first as needsRemux")
    func fileScannerRoundTrip() throws {
        let file = try scratchFile(
            box("ftyp", payload: 8) + box("mdat", payload: 4096) + box("moov", payload: 16),
            ext: "m4a"
        )
        defer { discard(file) }

        let scanned = Remuxer.topLevelBoxTypes(atPath: file.path)
        #expect(scanned == ["ftyp", "mdat", "moov"])
        #expect(Remuxer.classify(boxTypes: scanned ?? []) == .needsRemux)
    }

    // MARK: - Content sniffing and skip paths (never reaches AVFoundation)

    @Test("isM4AContainer detects an ftyp container regardless of extension")
    func contentDetection() throws {
        // MP4 bytes behind a misleading .mp3 name still count as a container.
        let misnamed = try scratchFile(
            box("ftyp", payload: 8) + box("mdat", payload: 16) + box("moov", payload: 8),
            ext: "mp3"
        )
        defer { discard(misnamed) }
        #expect(Remuxer.isM4AContainer(atPath: misnamed.path) == true)

        // FLAC bytes carry no ftyp, so they are not a container.
        let flac = try scratchFile(flacBytes, ext: "flac")
        defer { discard(flac) }
        #expect(Remuxer.isM4AContainer(atPath: flac.path) == false)
    }

    @Test("non-MP4 content is skipped (no ftyp → not a container)")
    func nonMP4ContentSkipped() async throws {
        let flac = try scratchFile(flacBytes, ext: "flac")
        defer { discard(flac) }
        let outcome = await Remuxer().remuxToFaststartIfNeeded(at: flac)
        #expect(outcome == .skipped)
    }

    @Test("already-faststart m4a is skipped (no export attempted)")
    func alreadyFaststartSkipped() async throws {
        let file = try scratchFile(
            box("ftyp", payload: 8) + box("moov", payload: 16) + box("mdat", payload: 32),
            ext: "m4a"
        )
        defer { discard(file) }
        let outcome = await Remuxer().remuxToFaststartIfNeeded(at: file)
        #expect(outcome == .skipped)
    }
}

extension AudioFaststartRemuxerTests {
    @Test(arguments: [UInt64.max, UInt64.max - 7, UInt64(15), UInt64(25)])
    func corruptMP4BoxCannotOverflowOrEnterTheDownloadStore(size: UInt64) async throws {
        let directory = temporaryRoot()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var bytes = Data([0, 0, 0, 8, 102, 116, 121, 112, 0, 0, 0, 1, 109, 100, 97, 116])
        for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: size >> shift)) }
        #expect(AudioFaststartRemuxer.topLevelBoxTypes(in: bytes).isEmpty)
        let file = directory.appendingPathComponent("invalid.mp4")
        try bytes.write(to: file)
        #expect(throws: AudioResponseRejection.self) {
            try AudioResponseValidator.validate(fileAt: file,
                response: URLResponse(url: file, mimeType: "audio/mp4", expectedContentLength: bytes.count, textEncodingName: nil),
                songId: "fixture", logger: Logger(subsystem: "tests", category: "mp4"))
        }
        _ = await AudioFaststartRemuxer().remuxToFaststartIfNeeded(at: file)
        #expect(try Data(contentsOf: file) == bytes)
    }
}
