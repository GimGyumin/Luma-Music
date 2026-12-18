import Foundation

/// AudioFileStream requires the CAF packet table before the audio chunk.
/// For a local file, present the table in that order without touching the file.
struct CafStreamLayout {
    let audioChunkStart: Int
    let audioChunkEnd: Int
    let packetTable: Data

    var streamLength: Int { audioChunkEnd + packetTable.count }

    static func read(from url: URL, byteCount: Int) throws -> Self? {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let header = try file.read(upToCount: 8), header.count == 8,
              header.prefix(6).elementsEqual([0x63, 0x61, 0x66, 0x66, 0, 1]) else { return nil }

        var offset = 8
        var audio: Range<Int>?
        // Skip payloads by their declared lengths. Keep work bounded for malformed containers.
        for _ in 0..<4096 {
            guard offset <= byteCount - 12 else { return nil }
            try file.seek(toOffset: UInt64(offset))
            guard let chunk = try file.read(upToCount: 12), chunk.count == 12 else { return nil }
            let tag = chunk.prefix(4)
            let size = chunk.withUnsafeBytes { raw in
                Int64(bigEndian: raw.loadUnaligned(fromByteOffset: 4, as: Int64.self))
            }
            let payloadStart = offset + 12
            guard size >= 0, size <= byteCount - payloadStart else { return nil }
            let end = payloadStart + Int(size)

            if tag.elementsEqual("data".utf8), audio == nil, size >= 4 {
                audio = offset..<end
            } else if tag.elementsEqual("pakt".utf8) {
                // The header includes a fixed 24-byte table prefix followed by packet sizes.
                guard let audio, size >= 24, size <= 8 * 1024 * 1024,
                      let payload = try file.read(upToCount: Int(size)), payload.count == size else { return nil }
                return Self(audioChunkStart: audio.lowerBound, audioChunkEnd: audio.upperBound,
                            packetTable: chunk + payload)
            }
            offset = end
        }
        return nil
    }

    func fileOffset(for streamOffset: Int) -> Int {
        if streamOffset < audioChunkStart { return streamOffset }
        return max(audioChunkStart, streamOffset - packetTable.count)
    }

    func insertingPacketTable(in bytes: Data, fileOffset: Int) -> Data {
        let index = audioChunkStart - fileOffset
        guard index >= 0, index < bytes.count else { return bytes }
        return bytes.prefix(index) + packetTable + bytes.dropFirst(index)
    }
}
