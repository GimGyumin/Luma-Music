// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import AVFoundation
import OSLog

/// Rewrites downloaded MP4/M4A audio whose `mdat` comes before `moov` into faststart order.
///
/// The AudioStreaming engine reads files through AudioFileStream, which cannot open an M4A until it
/// has seen `moov`; a download stored in the other order would never play offline. The rewrite uses
/// AVAssetExportSession's passthrough preset, so AAC and ALAC samples are copied, never re-encoded.
/// Anything that is not an MP4 container, or is already faststart, is left alone.
nonisolated struct AudioFaststartRemuxer: Sendable {
    enum Outcome: Sendable, Equatable {
        /// Nothing to do (not MP4, already faststart, or unreadable); the file was not touched.
        case skipped
        /// The file now holds the faststart rewrite.
        case remuxed
        /// A rewrite was attempted and did not complete; the original file is unchanged.
        case failed
    }

    enum FaststartState: Sendable, Equatable {
        case notMP4
        case faststart
        case needsRemux
    }

    /// Rewrites `fileURL` in place when its boxes are in non-faststart order.
    ///
    /// The container is recognised from its bytes (an `ftyp` box, see `classify`), not from its
    /// extension, so an M4A saved under a misleading name such as `.mp3` is still handled. The
    /// result replaces the original in one atomic swap; on every failure path the original stays.
    func remuxToFaststartIfNeeded(at fileURL: URL) async -> Outcome {
        guard let layout = Self.topLevelBoxTypes(atPath: fileURL.path),
              Self.classify(boxTypes: layout) == .needsRemux else { return .skipped }

        let name = fileURL.lastPathComponent
        let source = AVURLAsset(url: fileURL)
        guard let exporter = AVAssetExportSession(asset: source, presetName: AVAssetExportPresetPassthrough) else {
            Logger.download.warning("[REMUX] passthrough preset unavailable for '\(name, privacy: .public)' — original kept")
            return .failed
        }
        // Network optimisation is what places `moov` first; passthrough keeps the audio bit-exact.
        exporter.shouldOptimizeForNetworkUse = true

        let staging = fileURL.deletingLastPathComponent()
            .appendingPathComponent("faststart-\(UUID().uuidString).m4a")
        do {
            try await exporter.export(to: staging, as: .m4a)
        } catch {
            Self.discard(staging)
            Logger.download.warning("[REMUX] export failed for '\(name, privacy: .public)': \(error.logSummary, privacy: .public) — original kept")
            return .failed
        }

        guard Self.byteCount(at: staging) > 0 else {
            Self.discard(staging)
            Logger.download.warning("[REMUX] empty export for '\(name, privacy: .public)' — original kept")
            return .failed
        }

        do {
            // Same directory, same volume: the swap is atomic and moves `staging` away on success.
            _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: staging)
        } catch {
            Self.discard(staging)
            Logger.download.warning("[REMUX] atomic swap failed for '\(name, privacy: .public)': \(error.logSummary, privacy: .public) — original kept")
            return .failed
        }
        Logger.download.info("[REMUX] faststart-remuxed '\(name, privacy: .public)'")
        return .remuxed
    }

    private nonisolated static func discard(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Size of the file at `url`, or 0 when it cannot be read.
    private nonisolated static func byteCount(at url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int64 else { return 0 }
        return size
    }

    // MARK: - Pure box-layout logic (no I/O — unit-testable)

    /// True when the file is an ISO base media (MP4/M4A/M4B) container, judged by the presence of
    /// a top-level `ftyp` box rather than by the file's extension.
    nonisolated static func isM4AContainer(atPath path: String) -> Bool {
        topLevelBoxTypes(atPath: path)?.contains("ftyp") ?? false
    }

    /// Decides what a top-level box sequence needs. Without `ftyp` it is not MP4. It needs a remux
    /// only when an `mdat` appears before `moov`; a layout missing either box counts as faststart,
    /// because there is nothing a rewrite could improve.
    nonisolated static func classify(boxTypes types: [String]) -> FaststartState {
        guard types.contains("ftyp") else { return .notMP4 }
        guard let moovIndex = types.firstIndex(of: "moov"),
              let mdatIndex = types.firstIndex(of: "mdat"),
              mdatIndex < moovIndex else { return .faststart }
        return .needsRemux
    }

    /// Lists the top-level box types, in order, of an MP4 held in memory.
    nonisolated static func topLevelBoxTypes(in data: Data, limit: Int = 64) -> [String] {
        let buffer = [UInt8](data)
        return scanBoxTypes(total: UInt64(buffer.count), limit: limit) { offset, length in
            let first = Int(offset)
            let end = first + length
            guard first >= 0, end <= buffer.count else { return nil }
            return Array(buffer[first..<end])
        }
    }

    /// Lists the top-level box types, in order, of an MP4 file. Only box headers are read; the
    /// scan seeks over payloads such as `mdat`. Returns nil when the file cannot be opened.
    nonisolated static func topLevelBoxTypes(atPath path: String, limit: Int = 64) -> [String]? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let fileLength = try? handle.seekToEnd() else { return nil }
        return scanBoxTypes(total: fileLength, limit: limit) { offset, length in
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let chunk = try? handle.read(upToCount: length),
                  chunk.count == length else { return nil }
            return [UInt8](chunk)
        }
    }

    /// Follows the chain of top-level boxes. Every box starts with a 32-bit big-endian size and a
    /// four-character type; a size of 1 means a 64-bit size follows the type, and a size of 0 means
    /// the box extends to the end of the data. Hops from header to header, never reading payloads.
    ///
    /// Any inconsistency (a short read, a size smaller than its own header, a box that would run
    /// past the end, or a chain that does not land exactly on the end) yields an empty list, so a
    /// damaged file is never mistaken for a faststart one.
    private nonisolated static func scanBoxTypes(
        total: UInt64,
        limit: Int,
        read: (_ offset: UInt64, _ length: Int) -> [UInt8]?
    ) -> [String] {
        var found: [String] = []
        var cursor: UInt64 = 0
        while found.count < limit, cursor <= total {
            let remaining = total - cursor
            guard remaining >= 8 else { break }
            guard let header = read(cursor, 8), header.count == 8 else { return [] }

            let compactSize = bigEndianValue(header.prefix(4))
            let boxSize: UInt64
            let headerSize: UInt64
            switch compactSize {
            case 1:
                guard remaining >= 16,
                      let wide = read(cursor + 8, 8), wide.count == 8 else { return [] }
                boxSize = bigEndianValue(wide)
                headerSize = 16
            case 0:
                boxSize = remaining
                headerSize = 8
            default:
                boxSize = compactSize
                headerSize = 8
            }

            guard boxSize >= headerSize, boxSize <= remaining else { return [] }
            found.append(String(bytes: header[4..<8], encoding: .ascii) ?? "????")
            cursor += boxSize
        }
        guard found.count >= limit || cursor == total else { return [] }
        return found
    }

    /// Reads `bytes` as one unsigned big-endian integer.
    private nonisolated static func bigEndianValue<Bytes: Collection>(_ bytes: Bytes) -> UInt64
    where Bytes.Element == UInt8 {
        bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}
