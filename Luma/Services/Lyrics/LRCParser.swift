// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// Parses LRC / ELRC timed lyrics and plain lyric text into OpenSubsonic models.
///
/// - Plain LRC: `[01:23.45]Hello world` → line-level timing only.
///   Per the spec, NO word interpolation is ever performed for lines without word stamps.
/// - ELRC: `[01:23.45]<01:23.45>Hel<01:23.80>lo` → word-level timing is preserved
///   as `CueLine` karaoke cues. Only explicit `<mm:ss.xx>` stamps are used.
nonisolated enum LRCParser {
    /// `[mm:ss.xx]` or `[mm:ss.xxx]` — may appear multiple times before the text.
    private static let timestampRegex = try! NSRegularExpression(
        pattern: #"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]"#
    )
    /// ELRC word stamps: `<mm:ss.xx>` or `<mm:ss.xxx>` inside the line body.
    private static let wordStampRegex = try! NSRegularExpression(
        pattern: #"<(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?>"#
    )
    /// The LRC metadata tag `[offset:+250]`: a shift in milliseconds applied to every timestamp.
    /// The LRC convention makes a positive value move the lyrics earlier, so it is subtracted.
    private static let offsetRegex = try! NSRegularExpression(
        pattern: #"\[offset:\s*([+-]?\d+)\s*\]"#,
        options: [.caseInsensitive]
    )
    /// A whole line that is only a metadata tag (`[ti:…]`). Section labels have no colon.
    private static let metadataLineRegex = try! NSRegularExpression(
        pattern: #"^\s*\[[A-Za-z#]+:[^\]]*\]\s*$"#
    )

    /// Parsed ELRC result: line-level entries plus optional word-level karaoke cues.
    struct EnhancedResult {
        let lines: [Line]
        let cueLines: [CueLine]
    }

    static func parseSynced(_ lrc: String) -> [Line] {
        parseEnhanced(lrc).lines
    }

    /// Parses LRC / ELRC. Lines without `<ts>` word stamps produce line-only entries
    /// (NO interpolation — each line stays a single token). Lines with word stamps
    /// produce both `Line` and word-level `CueLine` karaoke cues.
    static func parseEnhanced(_ lrc: String) -> EnhancedResult {
        // Each timed line with its optional word cues. `StructuredLyricsAdapter` matches a
        // `CueLine` to `line[cueLine.index]`, so cue indices are assigned only after sorting,
        // from each entry's final position. Counting only word-stamped source lines gave plain
        // lines no index and sorted lines the wrong one, so word timing landed on other rows.
        var entries: [(line: Line, cues: [LyricCue]?)] = []

        for raw in lrc.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            let ns = line as NSString
            let full = NSRange(location: 0, length: ns.length)
            let matches = timestampRegex.matches(in: line, range: full)
            guard !matches.isEmpty else { continue }

            let last = matches[matches.count - 1]
            let bodyStart = last.range.location + last.range.length
            let body = ns.substring(from: bodyStart)
            let bodyNS = body as NSString
            let wordMatches = wordStampRegex.matches(
                in: body,
                range: NSRange(location: 0, length: bodyNS.length)
            )

            // ── Plain LRC line (no word stamps) — line unit only, no interpolation.
            if wordMatches.isEmpty {
                let text = body.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                for match in matches {
                    guard let start = milliseconds(from: match, in: ns) else { continue }
                    entries.append((Line(value: text, start: start), nil))
                }
                continue
            }

            // ── ELRC line — explicit word stamps are the ONLY timing used.
            let strippedText = body
                .replacingOccurrences(
                    of: #"<\d{1,2}:\d{2}(?:\.\d{1,3})?>"#,
                    with: "",
                    options: .regularExpression
                )
                .trimmingCharacters(in: .whitespaces)

            var cues: [LyricCue] = []
            var byte = 0
            for (i, wordMatch) in wordMatches.enumerated() {
                guard let start = milliseconds(from: wordMatch, in: bodyNS) else { continue }
                let segStart = wordMatch.range.location + wordMatch.range.length
                let segEnd = i + 1 < wordMatches.count
                    ? wordMatches[i + 1].range.location
                    : bodyNS.length
                let segText = bodyNS
                    .substring(with: NSRange(location: segStart, length: segEnd - segStart))
                    .trimmingCharacters(in: .whitespaces)
                guard !segText.isEmpty else { continue }

                let end = i + 1 < wordMatches.count
                    ? milliseconds(from: wordMatches[i + 1], in: bodyNS)
                    : nil // last word end = line end (filled by lookahead downstream)
                let utf8 = segText.utf8.count
                cues.append(
                    LyricCue(
                        start: start,
                        end: end,
                        value: segText,
                        byteStart: byte,
                        byteEnd: byte + max(utf8 - 1, 0)
                    )
                )
                byte += utf8
            }

            guard !cues.isEmpty else { continue }

            // Word stamps are absolute times for the first line timestamp. A repeated line
            // (`[00:10][01:20]<…>chorus`) moves its words by the distance between stamps.
            let firstStamp = matches.lazy.compactMap { milliseconds(from: $0, in: ns) }.first
            for match in matches {
                guard let start = milliseconds(from: match, in: ns) else { continue }
                let delta = start - (firstStamp ?? start)
                let lineCues = delta == 0 ? cues : cues.map { cue in
                    LyricCue(
                        start: cue.start + delta,
                        end: cue.end.map { $0 + delta },
                        value: cue.value,
                        byteStart: cue.byteStart,
                        byteEnd: cue.byteEnd
                    )
                }
                entries.append((Line(value: strippedText, start: start), lineCues))
            }
        }

        // Stable by source order for equal start times.
        let sortedEntries = entries.enumerated()
            .sorted { lhs, rhs in
                let l = lhs.element.line.start ?? 0
                let r = rhs.element.line.start ?? 0
                return l != r ? l < r : lhs.offset < rhs.offset
            }
            .map(\.element)
        let sortedLines = sortedEntries.map(\.line)
        let cueLines: [CueLine] = sortedEntries.enumerated().compactMap { index, entry in
            guard let cues = entry.cues, let start = entry.line.start else { return nil }
            return CueLine(
                index: index,
                start: start,
                end: cues.last?.end ?? start,
                value: entry.line.value,
                agentId: nil,
                cue: cues
            )
        }
        let offset = offsetMilliseconds(in: lrc)
        guard offset != 0 else { return EnhancedResult(lines: sortedLines, cueLines: cueLines) }
        return EnhancedResult(
            lines: sortedLines.map { Line(value: $0.value, start: $0.start.map { shifted($0, by: offset) }) },
            cueLines: cueLines.map { line in
                CueLine(
                    index: line.index,
                    start: line.start.map { shifted($0, by: offset) },
                    end: line.end.map { shifted($0, by: offset) },
                    value: line.value,
                    agentId: line.agentId,
                    cue: line.cue.map { cue in
                        LyricCue(
                            start: shifted(cue.start, by: offset),
                            end: cue.end.map { shifted($0, by: offset) },
                            value: cue.value,
                            byteStart: cue.byteStart,
                            byteEnd: cue.byteEnd
                        )
                    }
                )
            }
        )
    }

    /// The file's `[offset:]` tag, in milliseconds (0 when absent or unreadable).
    static func offsetMilliseconds(in lrc: String) -> Int {
        let ns = lrc as NSString
        guard let match = offsetRegex.firstMatch(in: lrc, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return 0 }
        return Int(ns.substring(with: match.range(at: 1))) ?? 0
    }

    /// Timestamps never go below zero; a large positive offset clamps the first lines to 0.
    private static func shifted(_ milliseconds: Int, by offset: Int) -> Int {
        max(0, milliseconds - offset)
    }

    /// Plain text with the file's `[ti:]`/`[ar:]`/`[offset:]`-style metadata lines removed: none
    /// of them is a lyric, and an unsynced file that carries them would otherwise show the tags.
    static func parsePlain(_ text: String) -> [Line] {
        text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .filter { !isMetadataLine($0) }
            .map { Line(value: $0) }
    }

    /// `[ti:…]`, `[ar:…]`, `[offset:…]` and friends: a tag, not a lyric. A section label such as
    /// `[Chorus]` has no colon and is kept.
    private static func isMetadataLine(_ line: String) -> Bool {
        let ns = line as NSString
        return metadataLineRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static func milliseconds(from match: NSTextCheckingResult, in ns: NSString) -> Int? {
        guard match.numberOfRanges >= 3,
              let min = Int(ns.substring(with: match.range(at: 1))),
              let sec = Int(ns.substring(with: match.range(at: 2))) else { return nil }
        var ms = 0
        if match.numberOfRanges >= 4, match.range(at: 3).location != NSNotFound {
            let frac = ns.substring(with: match.range(at: 3))
            if frac.count <= 2 {
                ms = (Int(frac) ?? 0) * (frac.count == 1 ? 100 : 10)
            } else {
                ms = Int(frac.prefix(3)) ?? 0
            }
        }
        return (min * 60 + sec) * 1000 + ms
    }
}
