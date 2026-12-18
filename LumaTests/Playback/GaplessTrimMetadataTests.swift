// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
import Foundation
@testable import Luma

@Suite("Gapless trim metadata")
struct GaplessTrimMetadataTests {
    // MARK: - iTunSMPB

    @Test func parsesEncoderDelayPaddingAndTotal() throws {
        // 0x840 = 2112 frames of priming, 0x1A4 = 420 frames of padding,
        // 0x29A00 = 170496 original frames, excluding delay and padding.
        let parsed = try #require(GaplessTrimParser.iTunSMPB(
            " 00000000 00000840 000001A4 0000000000029A00 00000000 00000000 00000000 00000000"
        ))
        #expect(parsed.lead == 2112)
        #expect(parsed.trailing == 420)
        #expect(parsed.total == 173_028)
    }

    @Test func rejectsAReservedWordThatIsNotZero() {
        #expect(GaplessTrimParser.iTunSMPB("00000001 00000840 000001A4 0000000000029A00") == nil)
    }

    @Test func rejectsAZeroOriginalSampleCount() {
        #expect(GaplessTrimParser.iTunSMPB("00000000 00001000 00001000 0000000000000000") == nil)
    }

    @Test(arguments: [
        "00000000 -0000840 000001A4 0000000000029A00",
        "00000000 7fffffffffffffff 00000001 7fffffffffffffff",
        "00000000 00000004 00000004 -000000000000008",
    ])
    func rejectsImpossibleCountsWithoutOverflow(tag: String) {
        #expect(GaplessTrimParser.iTunSMPB(tag) == nil)
    }

    @Test func rejectsTextThatIsNotATag() {
        #expect(GaplessTrimParser.iTunSMPB("not a gapless tag") == nil)
    }

    @Test func audibleSecondsShrinkByTheTrimmedShare() throws {
        let parsed = try #require(GaplessTrimParser.iTunSMPB("00000000 00000840 000001A4 0000000000029A00"))
        let trim = GaplessTrim(leadSamples: parsed.lead, trailingSamples: parsed.trailing,
                               totalSamples: parsed.total, source: .itunesSMPB)
        // 170496 audible frames of 173028 encoded frames.
        let audible = try #require(trim.audibleSeconds(containerDuration: 100))
        #expect(abs(audible - 100 * 170_496 / 173_028) < 0.001)
        #expect(audible < 100)
    }

    // MARK: - Plausibility

    @Test func aTrimClaimingAThirdOfTheFileIsNotApplied() throws {
        // Not an encoder artefact: either a bogus tag or a duration that already excludes the
        // padding. Ignoring it keeps the container duration instead of trimming twice.
        let trim = GaplessTrim(leadSamples: 0, trailingSamples: 4_410_000,
                               totalSamples: 13_230_000, source: .itunesSMPB)
        #expect(trim.audibleFraction != nil)
        #expect(trim.audibleSeconds(containerDuration: 300) == nil)
    }

    @Test func aSmallRealTrimIsStillApplied() throws {
        let trim = GaplessTrim(leadSamples: 2_112, trailingSamples: 420,
                               totalSamples: 170_496, source: .itunesSMPB)
        #expect(trim.audibleSeconds(containerDuration: 100) != nil)
    }

    // MARK: - CAF packet table (ALAC)

    private func cafPacketTable(valid: Int, priming: Int, remainder: Int, earlierChunkSize: Int = 0) -> Data {
        func be(_ value: Int, _ count: Int) -> [UInt8] {
            (0..<count).map { UInt8((value >> (8 * (count - 1 - $0))) & 0xFF) }
        }
        var bytes = Array("caff".utf8)
        bytes.append(contentsOf: [0x00, 0x01, 0x00, 0x00])   // file version, flags
        if earlierChunkSize > 0 {
            bytes.append(contentsOf: "data".utf8)
            bytes.append(contentsOf: be(earlierChunkSize, 8))
            bytes.append(contentsOf: Array(repeating: 0, count: earlierChunkSize))
        }
        bytes.append(contentsOf: Array("pakt".utf8))         // chunk type
        bytes.append(contentsOf: be(25, 8))                  // fixed header and one variable packet size
        bytes.append(contentsOf: be(1, 8))
        bytes.append(contentsOf: be(valid, 8))
        bytes.append(contentsOf: be(priming, 4))
        bytes.append(contentsOf: be(remainder, 4))
        bytes.append(64)
        return Data(bytes)
    }

    @Test func readsTheCafPacketTableOfAnAlacFile() throws {
        // 10 s at 44.1 kHz with 1 024 priming and 3 072 remainder frames.
        let data = cafPacketTable(valid: 441_000, priming: 1_024, remainder: 3_072)
        let trim = try #require(GaplessTrimParser.cafPacketTable(in: data))
        #expect(trim.leadSamples == 1_024)
        #expect(trim.trailingSamples == 3_072)
        #expect(trim.totalSamples == 445_096)
        #expect(trim.source == .cafPacketTable)
        let audible = try #require(trim.audibleSeconds(containerDuration: 445_096.0 / 44_100))
        #expect(abs(audible - 10) < 0.001)
    }

    @Test func ignoresACafWithoutAPacketTable() {
        var bytes = Array("caff".utf8)
        bytes.append(contentsOf: [0x00, 0x01, 0x00, 0x00])
        bytes.append(contentsOf: Array(repeating: 0x00, count: 64))
        #expect(GaplessTrimParser.cafPacketTable(in: Data(bytes)) == nil)
    }

    @Test func findsAPacketTableBeyondTheInitialFileWindow() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try cafPacketTable(valid: 48_037, priming: 2_112, remainder: 27,
                           earlierChunkSize: 4 * GaplessTrimReader.scanBytes).write(to: url)
        let trim = try #require(GaplessTrimReader.read(url: url))
        #expect(trim.leadSamples == 2_112)
        #expect(trim.trailingSamples == 27)
        #expect(trim.totalSamples == 50_176)
    }

    // MARK: - LAME tag

    /// A minimal MPEG-1 Layer III frame carrying a Xing header with the LAME extension.
    private func lameFrame(lead: Int, padding: Int, frames: Int = 1000) -> Data {
        var bytes: [UInt8] = [
            0xFF, 0xFB, 0x90, 0x00,             // MPEG-1 Layer III, 128 kbit/s, 44.1 kHz
        ]
        bytes.append(contentsOf: Array("Xing".utf8))
        bytes.append(contentsOf: [0x00, 0x00, 0x00, 0x01])                  // flags: frames present
        bytes.append(contentsOf: [UInt8((frames >> 24) & 0xFF), UInt8((frames >> 16) & 0xFF),
                                  UInt8((frames >> 8) & 0xFF), UInt8(frames & 0xFF)])
        bytes.append(contentsOf: Array("LAME3.100".utf8))                    // 9 bytes of encoder
        bytes.append(contentsOf: Array(repeating: 0x00, count: 12))          // revision … bitrate
        bytes.append(UInt8((lead >> 4) & 0xFF))                              // 12 bits of delay
        bytes.append(UInt8(((lead & 0x0F) << 4) | ((padding >> 8) & 0x0F)))   // low nibble + padding high
        bytes.append(UInt8(padding & 0xFF))
        bytes.append(contentsOf: Array(repeating: 0x00, count: 32))
        return Data(bytes)
    }

    @Test func readsTheLameDelayAndPaddingPair() throws {
        let trim = try #require(GaplessTrimParser.lameTag(in: lameFrame(lead: 576, padding: 1300)))
        #expect(trim.leadSamples == 576)
        #expect(trim.trailingSamples == 1300)
        #expect(trim.totalSamples == 1000 * 1152)
        #expect(trim.source == .lameTag)
    }

    @Test func findsTheMp3FrameRateAndSampleCount() throws {
        let frame = try #require(GaplessTrimParser.mp3Frame(in: lameFrame(lead: 0, padding: 0)))
        #expect(frame.sampleRate == 44_100)
        #expect(frame.samplesPerFrame == 1152)
    }

    @Test func mp3FrameSearchSupportsABufferSliceAndRejectsNegativeOffsets() throws {
        let data = Data([0, 0]) + lameFrame(lead: 576, padding: 1300)
        let slice = data.dropFirst(2)
        let trim = try #require(GaplessTrimParser.lameTag(in: slice))
        #expect(trim.leadSamples == 576)
        #expect(GaplessTrimParser.mp3Frame(in: slice, from: -1) == nil)
        #expect(GaplessTrimParser.mp3Frame(in: Data(slice.prefix(4)))?.offset == 0)
    }

    @Test func ignoresAnEncoderWithoutGaplessFields() {
        var bytes = lameFrame(lead: 576, padding: 1300)
        bytes.replaceSubrange(16..<25, with: Array("Lavf58.29".utf8))
        #expect(GaplessTrimParser.lameTag(in: bytes) == nil)
    }

    // MARK: - File scanning

    @Test func readsATagFromALocalFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-trim-\(UUID().uuidString).mp3")
        try lameFrame(lead: 2112, padding: 420).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let trim = try #require(GaplessTrimReader.read(url: url))
        #expect(trim.leadSamples == 2112)
        #expect(trim.trailingSamples == 420)
    }

    private func id3v2Tag(payloadBytes: Int, footer: Bool = false) -> Data {
        var bytes = Array("ID3".utf8)
        bytes.append(contentsOf: [4, 0, footer ? 0x10 : 0x00])
        let size = payloadBytes
        bytes.append(contentsOf: [
            UInt8((size >> 21) & 0x7F), UInt8((size >> 14) & 0x7F),
            UInt8((size >> 7) & 0x7F), UInt8(size & 0x7F),
        ])
        bytes.append(contentsOf: Array(repeating: 0x00, count: payloadBytes))
        if footer { bytes.append(contentsOf: Array(repeating: 0x00, count: 10)) }
        return Data(bytes)
    }

    @Test func findsALameTagAfterAnId3TagLargerThanTheHeadWindow() throws {
        // 300 KB of artwork is larger than the 192 KB head window. The real first MPEG frame
        // follows it, so scanning only the file head used to miss the LAME trim entirely.
        var file = id3v2Tag(payloadBytes: 300_000)
        file.append(lameFrame(lead: 1_104, padding: 961))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-id3-large-\(UUID().uuidString).mp3")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let trim = try #require(GaplessTrimReader.read(url: url))
        #expect(trim.leadSamples == 1_104)
        #expect(trim.trailingSamples == 961)
        #expect(trim.source == .lameTag)
    }

    @Test func id3v2AudioOffsetAccountsForTheFooter() {
        let tag = id3v2Tag(payloadBytes: 64, footer: true)
        #expect(GaplessTrimParser.id3v2AudioOffset(in: tag) == 10 + 64 + 10)
        #expect(GaplessTrimParser.id3v2AudioOffset(in: Data("no tag".utf8)) == nil)
    }

    @Test func trimmingTwoEncodedHalvesReconstructsTheContinuousSignal() {
        // Software/sample-level check, not an AVPlayer/DAC capture: a continuous tone is split
        // into two encoded halves, each with its own priming and padding, then the tag values
        // are applied to the decoded samples. The reconstructed stream must be identical to
        // the original at the join, with no duplicated or missing frame.
        let sampleRate = 44_100.0
        let frames = 44_100
        let split = frames / 2
        let lead = 2_112
        let padding = 420
        let tone: [Float] = (0..<frames).map { index in
            Float(sin(2 * Double.pi * 440 * Double(index) / sampleRate)) * 0.5
        }
        func encoded(_ range: Range<Int>) -> [Float] {
            Array(repeating: 0, count: lead) + Array(tone[range]) + Array(repeating: 0, count: padding)
        }
        func trimmed(_ samples: [Float]) -> [Float] {
            Array(samples.dropFirst(lead).dropLast(padding))
        }
        let reconstructed = trimmed(encoded(0..<split)) + trimmed(encoded(split..<frames))
        #expect(reconstructed.count == tone.count)
        let maximumDifference = zip(reconstructed, tone).map { abs($0 - $1) }.max() ?? .infinity
        #expect(maximumDifference < 1e-6)
        let boundaryDelta = abs(reconstructed[split] - reconstructed[split - 1])
        #expect(boundaryDelta < 0.1, "a 440 Hz tone must not show a sample-boundary click")
    }

    @Test func readsAnSMPBTagInsideALargeMoovAfterMdat() throws {
        // Non-faststart layout: a 300 KB mdat followed by a 250 KB moov whose iTunSMPB
        // sits at the start of the moov. The old 192 KB head/tail windows both miss it.
        func box(_ type: String, _ payload: Data) -> Data {
            var result = Data()
            var size = UInt32(8 + payload.count).bigEndian
            withUnsafeBytes(of: &size) { result.append(contentsOf: $0) }
            result.append(contentsOf: Array(type.utf8))
            result.append(payload)
            return result
        }
        var ftyp = Data("M4A ".utf8)
        ftyp.append(contentsOf: [0, 0, 0, 0])
        var moov = Data("iTunSMPB\0".utf8)
        moov.append(Data(" 00000000 00000840 000001A4 0000000000029A00 00000000 00000000".utf8))
        moov.append(0)
        moov.append(Data(repeating: 0, count: 250_000))
        var file = box("ftyp", ftyp)
        file.append(box("mdat", Data(repeating: 0, count: 300_000)))
        file.append(box("moov", moov))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-mp4-moov-\(UUID().uuidString).m4a")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let trim = try #require(GaplessTrimReader.read(url: url))
        #expect(trim.leadSamples == 2_112)
        #expect(trim.trailingSamples == 420)
        #expect(trim.source == .itunesSMPB)
    }

    @Test func findsASMPBTagInTheMiddleOfALargeMoov() throws {
        // Freeform metadata can sit between two large sample tables, outside both 192 KB
        // windows of a multi-megabyte moov. The bounded container walk must still find it.
        func box(_ type: String, _ payload: Data) -> Data {
            var result = Data()
            var size = UInt32(8 + payload.count).bigEndian
            withUnsafeBytes(of: &size) { result.append(contentsOf: $0) }
            result.append(contentsOf: Array(type.utf8))
            result.append(payload)
            return result
        }
        var ftyp = Data("M4A ".utf8)
        ftyp.append(contentsOf: [0, 0, 0, 0])
        let text = " 00000000 00000840 000001A4 0000000000029A00 00000000 00000000"
        var dataPayload = Data([0, 0, 0, 1, 0, 0, 0, 0])
        dataPayload.append(Data(text.utf8))
        let freeform = box("----",
            box("mean", Data([0, 0, 0, 0]) + Data("com.apple.iTunes".utf8))
            + box("name", Data("iTunSMPB".utf8))
            + box("data", dataPayload))
        let meta = box("meta", Data([0, 0, 0, 0]) + box("ilst", freeform))
        let moovPayload = box("free", Data(repeating: 0, count: 400_000))
            + box("udta", meta)
            + box("free", Data(repeating: 0, count: 400_000))
        var file = box("ftyp", ftyp)
        file.append(box("mdat", Data(repeating: 0, count: 300_000)))
        file.append(box("moov", moovPayload))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-mp4-udta-\(UUID().uuidString).m4a")
        try file.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let trim = try #require(GaplessTrimReader.read(url: url))
        #expect(trim.leadSamples == 2_112)
        #expect(trim.trailingSamples == 420)
        #expect(trim.source == .itunesSMPB)
    }

    @Test func repeatedLookupsInsideTheRevalidationWindowSkipTheFileSystem() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-cache-\(UUID().uuidString).mp3")
        try lameFrame(lead: 2_112, padding: 420).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = GaplessTrimCache()
        let first = try #require(cache.trim(for: url))
        #expect(first.leadSamples == 2_112)
        // A second lookup within the window answers from memory: no stat, no rescan.
        try lameFrame(lead: 0, padding: 0).write(to: url)
        #expect(cache.trim(for: url)?.leadSamples == 2_112)
    }

    @Test func aFileWithoutATagIsReportedAsNoTrim() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-notrim-\(UUID().uuidString).mp3")
        try Data(repeating: 0x00, count: 4096).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(GaplessTrimReader.read(url: url) == nil)
    }
}
