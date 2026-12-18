// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// A finite, unencrypted fMP4 presentation. Every resource is on the artwork CDN.
nonisolated struct MotionArtworkPlaylist: Sendable {
    struct Part: Equatable, Sendable {
        let url: URL
        let bytes: Range<Int>?
    }

    struct Variant: Sendable {
        let url: URL
        let bandwidth: Int
        let width: Int
        let height: Int
    }

    let parts: [Part]

    static func media(_ text: String, relativeTo base: URL) -> Self? {
        guard let lines = playlistLines(text), lines.last == "#EXT-X-ENDLIST",
              !lines.contains(where: { $0.hasPrefix("#EXT-X-DISCONTINUITY") || $0.hasPrefix("#EXT-X-GAP") }),
              lines.filter({ $0.hasPrefix("#EXT-X-MAP:") }).count == 1 else { return nil }
        var parts: [Part] = []
        var nextRange: String?
        for line in lines {
            if line.hasPrefix("#EXT-X-MAP:") {
                let fields = attributes(line)
                guard parts.isEmpty, let url = resource(fields["URI"], relativeTo: base) else { return nil }
                if let token = fields["BYTERANGE"] {
                    guard let range = byteRange(token, implicitOffset: 0) else { return nil }
                    parts.append(Part(url: url, bytes: range))
                } else {
                    parts.append(Part(url: url, bytes: nil))
                }
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                guard nextRange == nil else { return nil }
                nextRange = String(line.dropFirst("#EXT-X-BYTERANGE:".count))
            } else if !line.hasPrefix("#") {
                guard !parts.isEmpty, let url = resource(line, relativeTo: base) else { return nil }
                let range: Range<Int>?
                if let nextRange {
                    let previous = parts.count > 1 && parts.last?.url == url ? parts.last?.bytes?.upperBound : nil
                    guard let parsed = byteRange(nextRange, implicitOffset: previous) else { return nil }
                    range = parsed
                } else {
                    range = nil
                }
                parts.append(Part(url: url, bytes: range))
                nextRange = nil
                guard parts.count <= 65 else { return nil }
            }
        }
        guard parts.count > 1, nextRange == nil else { return nil }
        return Self(parts: parts)
    }

    static func variants(_ text: String, relativeTo base: URL) -> [Variant] {
        guard let lines = playlistLines(text) else { return [] }
        return zip(lines, lines.dropFirst()).compactMap { tag, path in
            guard tag.hasPrefix("#EXT-X-STREAM-INF:"), !path.hasPrefix("#"),
                  let url = trusted(path, relativeTo: base), url.pathExtension.lowercased() == "m3u8" else { return nil }
            let fields = attributes(tag)
            guard let bandwidth = fields["BANDWIDTH"].flatMap(Int.init), (1...2_500_000).contains(bandwidth),
                  let dimensions = fields["RESOLUTION"]?.split(separator: "x"), dimensions.count == 2,
                  let width = Int(dimensions[0]), let height = Int(dimensions[1]),
                  (1...1080).contains(width), (1...1440).contains(height) else { return nil }
            return Variant(url: url, bandwidth: bandwidth, width: width, height: height)
        }.sorted { $0.bandwidth > $1.bandwidth }
    }

    /// Bits per pixel per second below which a rendition of the chosen resolution is considered
    /// too coarsely quantised for a full-bleed artwork layer (about 0.02 bit per pixel per frame
    /// at 30 fps). The cheapest HEVC copy of a frame sits well above the floor; a truncated or
    /// audio-only listing does not, and choosing it would trade a visible frame for a few bytes.
    static let minimumBitsPerPixelPerSecond = 0.6

    /// Apple ships the same artwork loop as several renditions of one resolution — commonly
    /// H.264 at a high bitrate next to HEVC at roughly half of it. The display never shows
    /// more than the largest rendition, so pick that resolution first and then the cheapest
    /// transport for it: the frame is identical while the bytes and decode power are not.
    /// A rendition below the bitrate floor is skipped, because "cheapest" then no longer means
    /// "same frame in a better codec".
    static func preferredVariant(_ variants: [Variant], aspectRatio: Double?) -> Variant? {
        let matching = variants.filter { variant in
            guard let aspectRatio else { return true }
            return abs(Double(variant.width) / Double(variant.height) - aspectRatio) < 0.03
        }
        guard let widest = matching.map(\.width).max() else { return nil }
        let sameResolution = matching.filter { $0.width == widest }
        let aboveFloor = sameResolution.filter { variant in
            let pixels = Double(variant.width) * Double(variant.height)
            return Double(variant.bandwidth) >= pixels * Self.minimumBitsPerPixelPerSecond
        }
        if let cheapest = aboveFloor.min(by: { $0.bandwidth < $1.bandwidth }) { return cheapest }
        // Nothing at this resolution clears the floor: its highest bitrate is still the best frame
        // available, and dropping to a smaller one would change what the view can show.
        return sameResolution.max(by: { $0.bandwidth < $1.bandwidth })
    }

    /// Preserve the existing storefront fast path when the parts describe one contiguous file.
    var singleMovie: URL? {
        guard let first = parts.first, first.bytes?.lowerBound == 0,
              AppleArtworkCatalogEntry.MotionFormat(url: first.url) == .progressive else { return nil }
        var next = 0
        for part in parts {
            guard part.url == first.url, let range = part.bytes, range.lowerBound == next else { return nil }
            next = range.upperBound
        }
        return first.url
    }

    static func trusted(_ raw: String, relativeTo base: URL) -> URL? {
        guard let url = URL(string: raw, relativeTo: base)?.absoluteURL,
              url.scheme == "https", url.host == "mvod.itunes.apple.com", url.port == nil,
              url.user == nil, url.password == nil, url.fragment == nil else { return nil }
        return url
    }

    private static func resource(_ raw: String?, relativeTo base: URL) -> URL? {
        guard let raw, let url = trusted(raw, relativeTo: base),
              ["mp4", "m4s", "m4v", "mov"].contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }

    private static func playlistLines(_ text: String) -> [String]? {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.first == "#EXTM3U",
              !lines.contains(where: { $0.hasPrefix("#EXT-X-KEY:") || $0.hasPrefix("#EXT-X-SESSION-KEY:") })
        else { return nil }
        return lines
    }

    private static func byteRange(_ token: String, implicitOffset: Int?) -> Range<Int>? {
        let fields = token.split(separator: "@", omittingEmptySubsequences: false)
        guard let length = fields.first.flatMap({ Int($0) }), length > 0, fields.count <= 2,
              let offset = fields.count == 2 ? Int(fields[1]) : implicitOffset, offset >= 0,
              length <= Int.max - offset else { return nil }
        return offset..<(offset + length)
    }

    private static func attributes(_ line: String) -> [String: String] {
        guard let colon = line.firstIndex(of: ":"),
              let regex = try? NSRegularExpression(pattern: #"([A-Z0-9-]+)=(?:"([^"]*)"|([^,]*))"#)
        else { return [:] }
        let fields = String(line[line.index(after: colon)...])
        var attributes: [String: String] = [:]
        for match in regex.matches(in: fields, range: NSRange(fields.startIndex..<fields.endIndex, in: fields)) {
            guard let key = Range(match.range(at: 1), in: fields),
                  let value = Range(match.range(at: 2), in: fields) ?? Range(match.range(at: 3), in: fields)
            else { continue }
            attributes[String(fields[key])] = String(fields[value])
        }
        return attributes
    }
}
