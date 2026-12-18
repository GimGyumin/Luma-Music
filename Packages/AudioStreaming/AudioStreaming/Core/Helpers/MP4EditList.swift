//
//  MP4EditList.swift
//  AudioStreaming
//
//  Luma patch: encoder priming and remainder from an MP4 audio track's edit list.
//

import Foundation

/// The audible interval an MP4 audio track declares with its edit list (`moov/trak/edts/elst`).
///
/// An AAC encoder writes priming samples before the first real sample and pads the last frame
/// (TN2258: 2112 priming samples for Apple's encoder, 1024 for FFmpeg's native `aac`). Apple
/// tools also write an `iTunSMPB` comment, which AudioFileStream turns into a packet table; FFmpeg
/// writes only the edit list (QuickTime File Format appendix G, "Audio priming"). For such a file
/// the packet table is missing and the priming would be played as a short silence at every track
/// boundary. This reader recovers the same three numbers from the edit list.
///
/// Only a single non-empty edit is accepted. An empty edit (`media_time == -1`) is skipped, and a
/// track with more than one real edit is not a priming edit, so it is left to the decoder.
public enum MP4EditList {
    public struct Trim: Equatable, Sendable {
        /// Frames, at the track's sample rate, before the first audible frame.
        public let primingFrames: Int64
        /// Audible frames.
        public let validFrames: Int64
        /// Frames after the last audible frame.
        public let remainderFrames: Int64
    }

    /// Priming and padding are a few codec frames. More than this share of the track is not an
    /// encoder trim, and trimming it would cut real audio.
    static let maximumTrimFraction = 0.10

    /// Reads a local file. A few box headers and the small `mvhd`/`mdhd`/`hdlr`/`elst` payloads
    /// are read; sample tables and media data are skipped.
    public static func trim(url: URL, sampleRate: Double) -> Trim? {
        guard url.isFileURL, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0 else { return nil }
        return trim(fileSize: size, sampleRate: sampleRate) { offset, count in
            guard (try? handle.seek(toOffset: offset)) != nil else { return nil }
            return try? handle.read(upToCount: count)
        }
    }

    /// Pure form over a byte reader, for tests.
    public static func trim(fileSize: UInt64, sampleRate: Double,
                            read: @escaping (UInt64, Int) -> Data?) -> Trim? {
        let reader = BoxReader(read: read)
        guard let moov = reader.children(in: 0..<fileSize, maxBoxes: 64).first(where: { $0.type == "moov" }) else {
            return nil
        }
        let moovChildren = reader.children(in: moov.payload)
        guard let mvhd = moovChildren.first(where: { $0.type == "mvhd" }),
              let movieTimescale = reader.movieTimescale(mvhd), movieTimescale > 0 else { return nil }
        for trak in moovChildren where trak.type == "trak" {
            let trakChildren = reader.children(in: trak.payload)
            guard let mdia = trakChildren.first(where: { $0.type == "mdia" }) else { continue }
            let mdiaChildren = reader.children(in: mdia.payload)
            guard let hdlr = mdiaChildren.first(where: { $0.type == "hdlr" }), reader.handlerType(hdlr) == "soun" else {
                continue
            }
            // The first audio track is the one AudioFileStream plays.
            guard let mdhd = mdiaChildren.first(where: { $0.type == "mdhd" }),
                  let media = reader.mediaHeader(mdhd), media.timescale > 0, media.duration > 0,
                  let edts = trakChildren.first(where: { $0.type == "edts" }),
                  let elst = reader.children(in: edts.payload).first(where: { $0.type == "elst" }),
                  let entries = reader.editEntries(elst) else { return nil }
            let real = entries.filter { $0.mediaTime != -1 }
            guard real.count == 1, let edit = real.first, edit.mediaTime >= 0 else { return nil }
            return make(edit: edit, movieTimescale: movieTimescale, media: media, sampleRate: sampleRate)
        }
        return nil
    }

    static func make(edit: EditEntry, movieTimescale: UInt32, media: MediaHeader, sampleRate: Double) -> Trim? {
        let total = Double(media.duration)
        let priming = Double(edit.mediaTime)
        // `segment_duration` is in the movie timescale. Zero means "to the end" (CMAF style).
        let valid = edit.segmentDuration == 0
            ? total - priming
            : (Double(edit.segmentDuration) * Double(media.timescale) / Double(movieTimescale)).rounded()
        let remainder = total - priming - valid
        guard valid > 0, remainder >= 0, priming + remainder > 0,
              (priming + remainder) / total <= maximumTrimFraction else { return nil }
        // Media timescale is normally the sample rate; convert when it is not.
        let scale = sampleRate > 0 ? sampleRate / Double(media.timescale) : 1
        return Trim(primingFrames: Int64((priming * scale).rounded()),
                    validFrames: Int64((valid * scale).rounded()),
                    remainderFrames: Int64((remainder * scale).rounded()))
    }

    struct EditEntry: Equatable {
        let segmentDuration: UInt64
        let mediaTime: Int64
    }

    struct MediaHeader: Equatable {
        let timescale: UInt32
        let duration: UInt64
    }

    struct Box {
        let type: String
        let payload: Range<UInt64>
    }

    struct BoxReader {
        let read: (UInt64, Int) -> Data?

        func children(in range: Range<UInt64>, maxBoxes: Int = 256) -> [Box] {
            var boxes: [Box] = []
            var offset = range.lowerBound
            while offset + 8 <= range.upperBound, boxes.count < maxBoxes {
                guard let header = read(offset, 16), header.count >= 8 else { break }
                let bytes = [UInt8](header)
                let shortSize = UInt64(be32(bytes, 0))
                let type = String(decoding: bytes[4..<8], as: UTF8.self)
                var headerSize: UInt64 = 8
                var size = shortSize
                if shortSize == 1 {
                    guard bytes.count >= 16 else { break }
                    size = be64(bytes, 8)
                    headerSize = 16
                } else if shortSize == 0 {
                    size = range.upperBound - offset
                }
                guard size >= headerSize, size <= range.upperBound - offset else { break }
                boxes.append(Box(type: type, payload: (offset + headerSize)..<(offset + size)))
                offset += size
            }
            return boxes
        }

        private func bytes(_ box: Box, max: Int) -> [UInt8]? {
            let count = Int(min(UInt64(max), box.payload.upperBound - box.payload.lowerBound))
            guard count > 0, let data = read(box.payload.lowerBound, count), data.count == count else { return nil }
            return [UInt8](data)
        }

        func movieTimescale(_ mvhd: Box) -> UInt32? {
            guard let b = bytes(mvhd, max: 32), b.count >= 4 else { return nil }
            let offset = b[0] == 1 ? 20 : 12
            guard b.count >= offset + 4 else { return nil }
            return be32(b, offset)
        }

        func mediaHeader(_ mdhd: Box) -> MediaHeader? {
            guard let b = bytes(mdhd, max: 36), b.count >= 4 else { return nil }
            if b[0] == 1 {
                guard b.count >= 32 else { return nil }
                return MediaHeader(timescale: be32(b, 20), duration: be64(b, 24))
            }
            guard b.count >= 20 else { return nil }
            return MediaHeader(timescale: be32(b, 12), duration: UInt64(be32(b, 16)))
        }

        func handlerType(_ hdlr: Box) -> String? {
            guard let b = bytes(hdlr, max: 12), b.count >= 12 else { return nil }
            return String(decoding: b[8..<12], as: UTF8.self)
        }

        func editEntries(_ elst: Box) -> [EditEntry]? {
            guard let b = bytes(elst, max: 8 + 16 * 20), b.count >= 8 else { return nil }
            let version = b[0]
            let count = Int(be32(b, 4))
            let stride = version == 1 ? 20 : 12
            guard count > 0, count <= 16, b.count >= 8 + count * stride else { return nil }
            return (0..<count).map { index in
                let at = 8 + index * stride
                if version == 1 {
                    return EditEntry(segmentDuration: be64(b, at), mediaTime: Int64(bitPattern: be64(b, at + 8)))
                }
                return EditEntry(segmentDuration: UInt64(be32(b, at)),
                                 mediaTime: Int64(Int32(bitPattern: be32(b, at + 4))))
            }
        }
    }

    static func be32(_ b: [UInt8], _ at: Int) -> UInt32 {
        UInt32(b[at]) << 24 | UInt32(b[at + 1]) << 16 | UInt32(b[at + 2]) << 8 | UInt32(b[at + 3])
    }

    static func be64(_ b: [UInt8], _ at: Int) -> UInt64 {
        UInt64(be32(b, at)) << 32 | UInt64(be32(b, at + 4))
    }
}
