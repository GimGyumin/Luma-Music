// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Encoder priming and padding a decoder has to skip for a split album to play as one
/// continuous PCM stream.
///
/// Both numbers come from the container's own gapless metadata — Apple's `iTunSMPB` comment
/// (an MP4 freeform item, or an ID3 `TXXX` frame) or the delay/padding pair of a LAME tag —
/// never from the catalogue duration, which counts the padding as audio. Rockbox reads the same
/// two fields (`lead_trim` / `tail_trim` in `apps/metadata/mp4.c`) and Apple's own sync writer
/// computes them for every file it copies (`iTunSMPB`, LAME tag, `SMPB` frame).
///
/// Nothing here changes what the decoder plays: AVFoundation already honours its own edit list
/// and priming. This only lets Luma reason about the *audible* length of a local file, which is
/// what a fade start and an end-of-track watchdog actually need.
nonisolated struct GaplessTrim: Sendable, Equatable {
    enum Source: String, Sendable {
        case itunesSMPB = "iTunSMPB"
        case lameTag = "LAME"
        /// CAF packet table: the same priming/valid/remainder counts the ALAC converter writes
        /// beside its magic cookie instead of an iTunSMPB comment.
        case cafPacketTable = "CAF pakt"
    }

    /// Source frames written before the first real sample.
    let leadSamples: Int
    /// Source frames appended after the last real sample.
    let trailingSamples: Int
    /// The encoded frame count, including priming and padding. iTunSMPB supplies the
    /// original sample count, while Xing supplies the encoded MPEG frame count.
    let totalSamples: Int?
    let source: Source

    /// Share of the container that is audible. Taking the ratio of the tag's own frame count
    /// keeps this independent of the sample rate, which a resolved stream URL does not carry.
    var audibleFraction: Double? {
        guard let totalSamples, leadSamples >= 0, trailingSamples >= 0,
              leadSamples < totalSamples, trailingSamples < totalSamples - leadSamples else { return nil }
        let audible = totalSamples - leadSamples - trailingSamples
        return Double(audible) / Double(totalSamples)
    }

    /// Encoder priming and padding are a fixed-size artefact of a codec frame — a few tens of
    /// milliseconds, never a share of the song. A tag that claims more than this is either not an
    /// encoder trim or a duration AVFoundation has already shortened by the container's edit list
    /// (an m4a reports the trimmed duration for its own edit list), and subtracting it a second
    /// time would start every fade early and cut the outro short. Such a tag is ignored, which
    /// leaves the container duration in place: the safe side of a double trim.
    static let maximumTrimFraction = 0.10

    /// Audible length of a container whose declared duration includes the padding.
    ///
    /// `nil` means "use the container duration": either the tag cannot be trusted (see
    /// `maximumTrimFraction`) or it carries no total. Callers treat a miss as no trim.
    func audibleSeconds(containerDuration: Double) -> Double? {
        guard containerDuration.isFinite, containerDuration > 0, let audibleFraction,
              audibleFraction >= 1 - Self.maximumTrimFraction else { return nil }
        return containerDuration * audibleFraction
    }
}

/// Byte-level readers for the two gapless tags that are found in the wild, written as pure
/// functions over `Data` so they can be exercised without a file.
nonisolated enum GaplessTrimParser {
    /// `" 00000000 00000840 000001A4 0000000000029A00 ..."` → lead, padding, encoded total.
    ///
    /// The layout is the one every tagger writes: a reserved word, the encoder delay, the
    /// padding, then a 64-bit total. Anything that does not parse cleanly is rejected rather
    /// than half-read, because a wrong trim shifts a whole album's fade points.
    static func iTunSMPB(_ text: String) -> (lead: Int, trailing: Int, total: Int?)? {
        let fields = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
        guard fields.count >= 4 else { return nil }
        func hex(_ field: Substring) -> Int? {
            Int(field, radix: 16)
        }
        guard let reserved = hex(fields[0]), reserved == 0,
              let lead = hex(fields[1]),
              let trailing = hex(fields[2]),
              let valid = hex(fields[3]), valid > 0,
              lead >= 0, trailing >= 0,
              lead <= Int.max - valid, trailing <= Int.max - valid - lead else { return nil }
        return (lead, trailing, valid + lead + trailing)
    }

    /// One MPEG audio frame header, enough to know its sample rate and sample count.
    struct Mp3Frame: Sendable, Equatable {
        let offset: Int
        let sampleRate: Double
        let samplesPerFrame: Int
    }

    /// First Layer III frame at or after `offset`.
    static func mp3Frame(in data: Data, from offset: Int = 0) -> Mp3Frame? {
        let last = data.endIndex - 4
        guard offset >= 0, offset <= data.count, data.startIndex + offset <= last else { return nil }
        var index = data.startIndex + offset
        while index <= last {
            guard data[index] == 0xFF, data[index + 1] & 0xE0 == 0xE0 else {
                index += 1
                continue
            }
            let versionBits = (data[index + 1] >> 3) & 0x03
            let layerBits = (data[index + 1] >> 1) & 0x03
            let sampleRateBits = (data[index + 2] >> 2) & 0x03
            let bitrateBits = (data[index + 2] >> 4) & 0x0F
            // Layer III only, and no reserved/absent sample-rate or bitrate index.
            guard layerBits == 0x01, versionBits != 0x01,
                  sampleRateBits != 0x03, bitrateBits != 0x00, bitrateBits != 0x0F else {
                index += 1
                continue
            }
            let sampleRates: [Double]
            let samplesPerFrame: Int
            switch versionBits {
            case 0x03: // MPEG-1
                sampleRates = [44_100, 48_000, 32_000]
                samplesPerFrame = 1152
            case 0x02: // MPEG-2
                sampleRates = [22_050, 24_000, 16_000]
                samplesPerFrame = 576
            default: // MPEG-2.5
                sampleRates = [11_025, 12_000, 8_000]
                samplesPerFrame = 576
            }
                return Mp3Frame(offset: index - data.startIndex, sampleRate: sampleRates[Int(sampleRateBits)],
                            samplesPerFrame: samplesPerFrame)
        }
        return nil
    }

    /// Byte offset of the first MPEG audio frame after an ID3v2 tag.
    ///
    /// A tag with embedded artwork is commonly larger than the head window and its payload can
    /// contain bytes that look like an MPEG sync word. Scanning from byte 0 can then either miss
    /// the real first frame or read a LAME tag out of the artwork. The ID3v2 header carries the
    /// exact tag length (syncsafe integer), so the audio starts at `10 + size` (+10 for a footer).
    static func id3v2AudioOffset(in data: Data) -> Int? {
        guard data.count >= 10, data[0] == 0x49, data[1] == 0x44, data[2] == 0x33,
              data[3] != 0xFF, data[4] != 0xFF else { return nil }
        let size = (Int(data[6]) << 21) | (Int(data[7]) << 14) | (Int(data[8]) << 7) | Int(data[9])
        guard size > 0, size <= 256 * 1024 * 1024 else { return nil }
        let footer = data[5] & 0x10 != 0 ? 10 : 0
        let offset = 10 + size + footer
        return offset > 10 ? offset : nil
    }

    /// LAME's gapless extension of a Xing/Info header: 12 bits of encoder delay and 12 bits of
    /// padding at byte 21 of the tag. Only LAME writes those; a Lavf/Lavc tag carries neither,
    /// so it is reported as no trim instead of guessed.
    static func lameTag(in data: Data, from offset: Int = 0) -> GaplessTrim? {
        guard let frame = mp3Frame(in: data, from: offset) else { return nil }
        let frameStart = data.startIndex + frame.offset
        let windowEnd = min(data.endIndex, frameStart + 200)
        guard let marker = firstMatch(["Xing", "Info"], in: data,
                                      range: frameStart..<windowEnd) else { return nil }
        var cursor = marker + 4
        guard cursor + 4 <= data.endIndex else { return nil }
        let flags = bigEndianUInt32(data, cursor)
        cursor += 4
        var frameCount = 0
        if flags & 0x01 != 0 {
            guard cursor + 4 <= data.endIndex else { return nil }
            frameCount = Int(bigEndianUInt32(data, cursor))
            cursor += 4
        }
        if flags & 0x02 != 0 { cursor += 4 }
        if flags & 0x04 != 0 { cursor += 100 }
        if flags & 0x08 != 0 { cursor += 4 }
        guard cursor + 24 <= data.endIndex else { return nil }
        let encoder = String(decoding: data[cursor..<(cursor + 9)], as: UTF8.self)
        guard encoder.hasPrefix("LAME") else { return nil }
        let delayOffset = cursor + 21
        let b0 = Int(data[delayOffset])
        let b1 = Int(data[delayOffset + 1])
        let b2 = Int(data[delayOffset + 2])
        let lead = (b0 << 4) | (b1 >> 4)
        let padding = ((b1 & 0x0F) << 8) | b2
        let total = frameCount > 0 ? frameCount * frame.samplesPerFrame : nil
        return GaplessTrim(leadSamples: lead, trailingSamples: padding,
                           totalSamples: total, source: .lameTag)
    }

    /// `iTunSMPB` as it is stored: an ID3 `TXXX` value after a NUL, or the payload of an MP4
    /// `data` box that follows the freeform item's `name` box.
    static func iTunSMPBComment(in data: Data) -> GaplessTrim? {
        guard let marker = firstMatch(["iTunSMPB"], in: data) else { return nil }
        let start = marker + 8
        guard start < data.count else { return nil }
        let stop = min(data.count, start + 384)
        // ID3: description, NUL, value.
        for piece in data[start..<stop].split(separator: 0) {
            let text = String(decoding: piece, as: UTF8.self)
            if let parsed = iTunSMPB(text) {
                return GaplessTrim(leadSamples: parsed.lead, trailingSamples: parsed.trailing,
                                   totalSamples: parsed.total, source: .itunesSMPB)
            }
        }
        // MP4: [4 size]['data'][4 type][4 locale][payload], the box after the `name` box.
        guard let box = firstMatch(["data"], in: data, range: start..<stop) else { return nil }
        let sizeOffset = box - 4
        guard sizeOffset >= 0, box + 12 <= data.count else { return nil }
        let size = Int(bigEndianUInt32(data, sizeOffset))
        guard size > 16 else { return nil }
        let payloadEnd = min(data.count, box + size - 4)
        guard box + 12 < payloadEnd else { return nil }
        let text = String(decoding: data[(box + 12)..<payloadEnd], as: UTF8.self)
        guard let parsed = iTunSMPB(text) else { return nil }
        return GaplessTrim(leadSamples: parsed.lead, trailingSamples: parsed.trailing,
                           totalSamples: parsed.total, source: .itunesSMPB)
    }

    /// CAF's packet table (`pakt`): `mNumberPackets`, `mNumberValidFrames`, `mPrimingFrames`,
    /// `mRemainderFrames`, as 8- and 4-byte big-endian values.
    ///
    /// The ALAC converter writes this table next to the magic cookie, so an ALAC `.caf` has exact
    /// priming and padding counts without an iTunSMPB comment. Valid frames exclude the priming
    /// and remainder the table reports, so the encoded total is their sum; that gives the same
    /// three numbers `GaplessTrim` takes from iTunSMPB.
    static func cafPacketTable(in data: Data) -> GaplessTrim? {
        guard data.prefix(4).elementsEqual("caff".utf8) else { return nil }
        return cafPacketTable(fileSize: UInt64(data.count)) { offset, count in
            let start = data.startIndex + Int(offset)
            return Data(data[start..<(start + count)])
        }
    }

    /// The table may follow a large Audio Data chunk. Skip other chunks by size and
    /// read the fixed-size description without loading the variable packet sizes.
    static func cafPacketTable(fileSize: UInt64, read: (UInt64, Int) -> Data?) -> GaplessTrim? {
        let headerSize: UInt64 = 12
        var offset: UInt64 = 8
        for _ in 0..<64 {
            guard offset <= fileSize, fileSize - offset >= headerSize,
                  let header = read(offset, Int(headerSize)), header.count == Int(headerSize) else { return nil }
            let size = bigEndianUInt64(header, 4)
            let start = offset + headerSize
            guard size <= fileSize - start else { return nil }
            if header.prefix(4).elementsEqual("pakt".utf8) {
                guard size >= 24, let table = read(start, 24), table.count == 24 else { return nil }
                let packets = bigEndianUInt64(table, 0)
                let valid = bigEndianUInt64(table, 8)
                let lead = UInt64(bigEndianUInt32(table, 16))
                let trailing = UInt64(bigEndianUInt32(table, 20))
                guard packets <= UInt64(Int64.max), valid > 0,
                      lead <= UInt64(Int32.max), trailing <= UInt64(Int32.max),
                      valid <= UInt64(Int.max) - lead - trailing else { return nil }
                return GaplessTrim(leadSamples: Int(lead), trailingSamples: Int(trailing),
                                   totalSamples: Int(valid + lead + trailing), source: .cafPacketTable)
            }
            offset = start + size
        }
        return nil
    }

    // MARK: - Byte helpers

    private static func firstMatch(_ needles: [String], in data: Data,
                                   range: Range<Int>? = nil) -> Int? {
        for needle in needles {
            let search = Data(needle.utf8)
            if let found = data.range(of: search, options: [], in: range) {
                return found.lowerBound
            }
        }
        return nil
    }

    private static func bigEndianUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= data.startIndex, offset <= data.endIndex - 4 else { return 0 }
        return UInt32(data[offset]) << 24
            | UInt32(data[offset + 1]) << 16
            | UInt32(data[offset + 2]) << 8
            | UInt32(data[offset + 3])
    }

    private static func bigEndianUInt64(_ data: Data, _ offset: Int) -> UInt64 {
        guard offset >= data.startIndex, offset <= data.endIndex - 8 else { return 0 }
        var value: UInt64 = 0
        for index in 0..<8 { value = (value << 8) | UInt64(data[offset + index]) }
        return value
    }
}

/// Reads a local file's gapless tag without loading the file.
///
/// The scan is bounded: an MP3 keeps its tag in the first frame, and an MP4 keeps `moov` at
/// either end of the file (faststart or not), so a fixed window at each end covers both. This is
/// the same shape as Rockbox's metadata parser, which reads only the atoms it needs, and as the
/// iPod firmware's StreamCache, which streams fixed-size chunks instead of whole files.
nonisolated enum GaplessTrimReader {
    /// Bytes read from each end of the file.
    static let scanBytes = 192 * 1024

    static func read(url: URL) -> GaplessTrim? {
        guard url.isFileURL,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0 else { return nil }

        let headCount = Int(min(size, UInt64(scanBytes)))
        guard let head = read(handle, at: 0, count: headCount) else { return nil }
        if let comment = GaplessTrimParser.iTunSMPBComment(in: head) { return comment }
        if head.prefix(4).elementsEqual("caff".utf8) {
            return GaplessTrimParser.cafPacketTable(fileSize: size) { offset, count in
                read(handle, at: offset, count: count)
            }
        }
        // Skip a leading ID3v2 tag before looking for the first MPEG frame. The tag may be
        // larger than the head window, in which case its audio start is read separately.
        let audioOffset = GaplessTrimParser.id3v2AudioOffset(in: head) ?? 0
        if audioOffset < head.count,
           let lame = GaplessTrimParser.lameTag(in: head, from: audioOffset) { return lame }
        if audioOffset >= head.count, UInt64(audioOffset) < size,
           let audio = read(handle, at: UInt64(audioOffset), count: 8 * 1024),
           let lame = GaplessTrimParser.lameTag(in: audio) { return lame }

        // A non-faststart MP4 can put a large `moov` after `mdat`. The first/last windows
        // then miss an iTunSMPB that sits inside the middle of `moov`. Walk the top-level
        // atoms (a few header reads, no payload download) and inspect the moov edges.
        if let tag = moovComment(handle: handle, fileSize: size) { return tag }
        guard size > UInt64(scanBytes) else { return nil }

        let tailOffset = size - UInt64(scanBytes)
        guard let tail = read(handle, at: tailOffset, count: scanBytes) else { return nil }
        return GaplessTrimParser.iTunSMPBComment(in: tail)
    }

    /// Locate a top-level `moov` without reading the media payload, then scan the first and
    /// last bounded window of its payload. This covers faststart files already handled by the
    /// head window and long sample tables that push `udta` outside both file-end windows.
    private static func moovComment(handle: FileHandle, fileSize: UInt64) -> GaplessTrim? {
        var offset: UInt64 = 0
        var boxes = 0
        while offset + 8 <= fileSize, boxes < 64 {
            boxes += 1
            guard let header = read(handle, at: offset, count: 16), header.count >= 8 else { return nil }
            let shortSize = UInt64(be32(header, 0))
            let type = String(decoding: header[4..<8], as: UTF8.self)
            var headerSize: UInt64 = 8
            var boxSize = shortSize
            if shortSize == 1 {
                guard header.count >= 16 else { return nil }
                boxSize = be64(header, 8)
                headerSize = 16
            } else if shortSize == 0 {
                boxSize = fileSize - offset
            }
            guard boxSize >= headerSize, boxSize <= fileSize - offset else { return nil }
            if type == "moov" {
                let payload = offset + headerSize
                let payloadSize = boxSize - headerSize
                // Walk the metadata containers (`udta` → `meta` → `ilst` → `----`) rather
                // than only the two ends of a possibly multi-megabyte `moov`. The freeform
                // item is small, so this reads a few hundred bytes even when sample tables
                // push it into the middle of the atom.
                if let tag = comment(inBoxesOf: handle, range: payload..<(payload + payloadSize), depth: 0) {
                    return tag
                }
                if let data = read(handle, at: payload, count: Int(min(payloadSize, UInt64(scanBytes)))),
                   let tag = GaplessTrimParser.iTunSMPBComment(in: data) {
                    return tag
                }
                if payloadSize > UInt64(scanBytes),
                   let data = read(handle, at: payload + payloadSize - UInt64(scanBytes), count: scanBytes),
                   let tag = GaplessTrimParser.iTunSMPBComment(in: data) {
                    return tag
                }
                return nil
            }
            // Only ISO-BMFF files are worth walking; an MP3/FLAC begins with a non-ASCII
            // type or an ID3 tag and has no top-level moov.
            guard ["ftyp", "free", "skip", "wide", "mdat", "uuid"].contains(type) else { return nil }
            offset += boxSize
        }
        return nil
    }

    /// Bounded recursive walk of ISO-BMFF metadata boxes. Only the containers that can hold
    /// the freeform `iTunSMPB` item are entered; media payloads (`mdat`, sample entries) are
    /// never read. `meta` is a FullBox, so its four version/flag bytes are skipped.
    private static func comment(
        inBoxesOf handle: FileHandle, range: Range<UInt64>, depth: Int
    ) -> GaplessTrim? {
        guard depth <= 6 else { return nil }
        var offset = range.lowerBound
        var boxes = 0
        while offset + 8 <= range.upperBound, boxes < 256 {
            boxes += 1
            guard let header = read(handle, at: offset, count: 16), header.count >= 8 else { return nil }
            let shortSize = UInt64(be32(header, 0))
            let type = String(decoding: header[4..<8], as: UTF8.self)
            var headerSize: UInt64 = 8
            var boxSize = shortSize
            if shortSize == 1 {
                guard header.count >= 16 else { return nil }
                boxSize = be64(header, 8)
                headerSize = 16
            } else if shortSize == 0 {
                boxSize = range.upperBound - offset
            }
            guard boxSize >= headerSize, boxSize <= range.upperBound - offset else { return nil }
            let payload = offset + headerSize
            let payloadEnd = payload + boxSize - headerSize
            if ["udta", "meta", "ilst"].contains(type) {
                let start = payload + (type == "meta" ? 4 : 0)
                if start <= payloadEnd,
                   let tag = comment(inBoxesOf: handle, range: start..<payloadEnd, depth: depth + 1) {
                    return tag
                }
            } else if type == "----" || type == "data" {
                if let data = read(handle, at: payload, count: Int(min(payloadEnd - payload, 8 * 1024))),
                   let tag = GaplessTrimParser.iTunSMPBComment(in: data) {
                    return tag
                }
            }
            offset += boxSize
        }
        return nil
    }

    private static func read(_ handle: FileHandle, at offset: UInt64, count: Int) -> Data? {
        guard offset <= UInt64(Int.max), count > 0 else { return nil }
        guard (try? handle.seek(toOffset: offset)) != nil else { return nil }
        return try? handle.read(upToCount: count)
    }

    private static func be32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset]) << 24 | UInt32(data[offset + 1]) << 16
            | UInt32(data[offset + 2]) << 8 | UInt32(data[offset + 3])
    }

    private static func be64(_ data: Data, _ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= data.count else { return 0 }
        var value: UInt64 = 0
        for index in 0..<8 { value = (value << 8) | UInt64(data[offset + index]) }
        return value
    }
}

/// Small lock-guarded memo so the progress loop never re-reads a file for the same tag.
///
/// It stores misses as well: a file without gapless metadata must not be scanned again on every
/// tick. Entries are keyed by path and revalidated by size/mtime, but at most once every
/// ``revalidationInterval``: the fade check asks for the same file a few times a second, and a
/// `stat` per tick is exactly the I/O this cache exists to avoid. A file replaced within that
/// window keeps its old trim until the next check; a fade boundary shifted by a few ticks is not
/// audible, and the next song re-reads the file anyway.
nonisolated final class GaplessTrimCache: @unchecked Sendable {
    private struct Entry {
        let size: Int
        let modified: TimeInterval
        let trim: GaplessTrim?
        var checkedAt: Date
    }

    static let revalidationInterval: TimeInterval = 30

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    private static let limit = 64

    func trim(for url: URL) -> GaplessTrim? {
        guard url.isFileURL else { return nil }
        let path = url.path
        let now = Date()

        lock.lock()
        if let entry = entries[path],
           now.timeIntervalSince(entry.checkedAt) < Self.revalidationInterval {
            lock.unlock()
            return entry.trim
        }
        lock.unlock()

        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0

        lock.lock()
        if let entry = entries[path], entry.size == size, entry.modified == modified {
            entries[path] = Entry(size: size, modified: modified, trim: entry.trim, checkedAt: now)
            lock.unlock()
            return entry.trim
        }
        lock.unlock()

        let trim = GaplessTrimReader.read(url: url)
        lock.lock()
        if entries.count >= Self.limit, entries[path] == nil { entries.removeAll(keepingCapacity: true) }
        entries[path] = Entry(size: size, modified: modified, trim: trim, checkedAt: now)
        lock.unlock()
        return trim
    }
}
