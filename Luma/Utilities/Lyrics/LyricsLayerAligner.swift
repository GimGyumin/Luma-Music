// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// Aligns a secondary lyric layer (pronunciation / translation) onto primary lines.
nonisolated enum LyricsLayerAligner {
    /// Returns one secondary string per primary line (empty when unmatched).
    static func align(primary: [Line], secondary: [Line]) -> [String] {
        guard !primary.isEmpty else { return [] }
        if secondary.isEmpty {
            return Array(repeating: "", count: primary.count)
        }
        if primary.count == secondary.count {
            return secondary.map(\.value)
        }

        return primary.map { line in
            guard let start = line.start else { return "" }
            var best: Line?
            var bestDelta = Int.max
            for candidate in secondary {
                guard let cStart = candidate.start else { continue }
                let delta = abs(cStart - start)
                if delta < bestDelta {
                    bestDelta = delta
                    best = candidate
                }
            }
            // Allow ±2s matching window for loosely aligned layers.
            guard bestDelta <= 2_000, let best else { return "" }
            return best.value
        }
    }

    /// The server may carry readings in several languages (for example Korean
    /// and romaji for a Japanese song). Order: the listener's choice, the
    /// listener's languages, the lyric's own language, a Latin reading, the first.
    static func pronunciation(for primary: StructuredLyrics, in list: LyricsList,
                              selected: String? = nil, preferred: [String] = []) -> StructuredLyrics? {
        let candidates = pronunciationTracks(in: list)
        if let selected, let match = candidates.first(where: { normalize($0.lang) == selected }) { return match }
        for language in preferred.compactMap(normalize) {
            let base = language.split(separator: "-").first
            if let match = candidates.first(where: {
                let parts = (normalize($0.lang) ?? "und").split(separator: "-")
                return parts.first == base && !parts.contains("latn")
            }) { return match }
        }
        if let lang = normalize(primary.lang), let match = candidates.first(where: { normalize($0.lang) == lang }) {
            return match
        }
        return candidates.first { normalize($0.lang)?.contains("latn") == true } ?? candidates.first
    }

    static func pronunciationTracks(in list: LyricsList) -> [StructuredLyrics] {
        list.structuredLyrics.filter {
            $0.kind == .pronunciation && textLines(for: $0).contains { !$0.value.allSatisfy(\.isWhitespace) }
        }
    }

    static func translationTracks(in list: LyricsList) -> [StructuredLyrics] {
        list.structuredLyrics.filter {
            $0.kind == .translation && textLines(for: $0).contains { !$0.value.allSatisfy(\.isWhitespace) }
        }
    }

    static func textLines(for layer: StructuredLyrics?) -> [Line] {
        guard let layer else { return [] }
        if layer.line.contains(where: { !$0.value.allSatisfy(\.isWhitespace) }) { return layer.line }
        return layer.cueLine.map { line in
            let text = line.value.allSatisfy(\.isWhitespace) ? line.cue.map(\.value).joined() : line.value
            return Line(value: text, start: line.start ?? line.cue.first?.start)
        }
    }

    static func normalize(_ lang: String?) -> String? {
        let tag = (lang ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "_", with: "-")
        return tag.isEmpty || tag == "xxx" ? "und" : tag
    }
}
