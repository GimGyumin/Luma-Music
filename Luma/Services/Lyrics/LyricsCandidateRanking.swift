// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// Ranks external lyric candidates against the track Luma is playing.
///
/// LRCLIB's exact endpoint needs a near-exact title/artist/album/duration tuple. When it
/// misses, the search endpoint returns several recordings with the same or similar names.
/// Picking by "synced first, then duration" alone can choose a remix, a live version or a
/// different song with the same length. This matcher normalizes version/feature suffixes,
/// compares title and artist token sets plus edit distance, and uses duration only as a
/// bounded bonus. It mirrors the candidate-matching idea used by libraries such as beets,
/// without importing their code or database.
nonisolated enum LyricsCandidateRanking {
    struct Candidate: Sendable, Equatable {
        let title: String
        let artist: String
        let album: String?
        let duration: Double?
        let hasSynced: Bool
        let syncedLineCount: Int

        var traits: VersionTraits { VersionTraits(title: title) }
    }

    /// Version markers are preserved instead of being discarded by query normalization.
    /// A studio recording and its live/remix/instrumental counterpart can share a title and
    /// length but not their lyric timing or even their words, so those markers are a hard
    /// compatibility signal. A remaster/edit usually keeps the same vocal and is only a
    /// small preference.
    struct VersionTraits: Sendable, Equatable {
        let live: Bool
        let remix: Bool
        let instrumental: Bool
        let acoustic: Bool
        let demo: Bool
        let karaoke: Bool
        let remastered: Bool
        let edit: Bool
        let radioEdit: Bool
        let extendedEdit: Bool
        private let recordingEditions: Set<String>
        private let namedRemixes: Set<String>
        private let liveVenues: Set<String>

        init(title: String) {
            let markers = Self.markerText(title)
            let tokens = Set(markers.flatMap { $0.split { !$0.isLetter && !$0.isNumber } })
            live = tokens.contains("live")
            remix = !tokens.isDisjoint(with: ["mix", "remix", "remixed"])
            instrumental = tokens.contains("instrumental")
            acoustic = tokens.contains("acoustic")
            demo = tokens.contains("demo")
            karaoke = tokens.contains("karaoke")
            remastered = !tokens.isDisjoint(with: ["remaster", "remastered"])
            edit = !tokens.isDisjoint(with: ["edit", "edited"])
            radioEdit = edit && markers.contains { $0.contains("radio edit") }
            extendedEdit = (edit || remix) && markers.contains { $0.contains("extended edit") || $0.contains("extended mix") }
            namedRemixes = Set(markers.compactMap { marker in
                let words = LyricsCandidateRanking.cleanup(marker).split(separator: " ")
                guard words.count > 1, words.last == "remix" else { return nil }
                return words.dropLast().joined(separator: " ")
            })
            liveVenues = Set(markers.compactMap(Self.liveVenue))
            recordingEditions = Set(markers.compactMap { marker in
                let normalized = marker.trimmingCharacters(in: .whitespacesAndNewlines)
                if ["taylors version", "single version", "album version", "alternate take"].contains(normalized) {
                    return normalized
                }
                if normalized.range(of: #"^take\s+\d+\b"#, options: .regularExpression) != nil {
                    return normalized.split(whereSeparator: \.isWhitespace).prefix(2).joined(separator: " ")
                }
                if normalized.range(of: #"^re[- ]?record(?:ed|ing)\b"#, options: .regularExpression) != nil {
                    return "rerecorded"
                }
                return nil
            })
        }

        var arrangementChanging: Bool {
            live || remix || instrumental || acoustic || demo || karaoke
        }

        /// Nil means the candidate cannot be the same recording; a finite value is a score
        /// adjustment. The severity ordering is deliberate: a live/remix mismatch is not a
        /// stylistic difference for lyrics, while a remaster almost always keeps the vocal.
        func penalty(against other: VersionTraits) -> Double? {
            guard recordingEditions == other.recordingEditions else { return nil }
            if arrangementChanging != other.arrangementChanging { return nil }
            if arrangementChanging, !sameArrangement(as: other) { return nil }
            if !namedRemixes.isEmpty, !other.namedRemixes.isEmpty, namedRemixes.isDisjoint(with: other.namedRemixes) {
                return nil
            }
            if !liveVenues.isEmpty, !other.liveVenues.isEmpty, liveVenues.isDisjoint(with: other.liveVenues) {
                return nil
            }
            // Radio/extended edits change the sung timeline, not just the master. Never
            // attach their synced lyrics to the album version (or the reverse).
            if edit != other.edit || radioEdit != other.radioEdit || extendedEdit != other.extendedEdit {
                return nil
            }
            var result = 0.0
            if remastered != other.remastered { result -= 0.03 }
            return result
        }

        private func sameArrangement(as other: VersionTraits) -> Bool {
            live == other.live && remix == other.remix && instrumental == other.instrumental
                && acoustic == other.acoustic && demo == other.demo && karaoke == other.karaoke
        }

        private static func liveVenue(_ marker: String) -> String? {
            guard let location = marker.split(whereSeparator: { $0 == "," || $0 == "/" }).first else { return nil }
            let words = LyricsCandidateRanking.cleanup(String(location)).split(separator: " ")
            guard words.starts(with: ["live", "at"]) else { return nil }
            var venue = words.dropFirst(2)
            if venue.first == "the" { venue = venue.dropFirst() }
            if venue.count > 1, venue.last == "theater" || venue.last == "theatre" { venue = venue.dropLast() }
            return venue.isEmpty ? nil : venue.joined(separator: " ")
        }

        /// Only bracketed or dash-suffixed text is a version marker. "Live Forever" is a
        /// title, not a live recording.
        private static func markerText(_ title: String) -> Set<String> {
            let folded = HangulRomanization.fold(title)
            var markers: [String] = []
            if let regex = try? NSRegularExpression(pattern: #"\(([^)]*)\)|\[([^\]]*)\]"#) {
                let ns = folded as NSString
                for match in regex.matches(in: folded, range: NSRange(location: 0, length: ns.length)) {
                    for index in 1..<match.numberOfRanges where match.range(at: index).location != NSNotFound {
                        markers.append(ns.substring(with: match.range(at: index)))
                    }
                }
            }
            if let range = folded.range(of: #"\s+[-–—]\s+(.+)$"#, options: .regularExpression) {
                let marker = folded[range].drop(while: { $0.isWhitespace || "-–—".contains($0) })
                markers.append(String(marker))
            }
            return Set(markers.map { $0.lowercased() })
        }
    }

    static let minimumTitleSimilarity = 0.55
    static let minimumArtistSimilarity = 0.35

    /// Title sent to a fallback search: bracketed feature/version markers and a trailing
    /// ` - Remastered`/` - Live` suffix are removed. A parenthetical that is part of the
    /// actual title (for example "(I Can't Get No) Satisfaction") is left alone unless it
    /// starts with a known marker.
    static func queryTitle(_ raw: String) -> String {
        var value = HangulRomanization.fold(raw)
        value = value.replacingOccurrences(
                of: #"\s*[\(\[](?:feat\.?|ft\.?|featuring|with|prod\.?|remaster(?:ed)?|live|remix|version|edit|deluxe|bonus|take\s+\d+|alternate take|taylors version|single version|album version|re[- ]?record(?:ed|ing))(?=[^\p{L}\p{N}])[^\)\]]*[\)\]]"#,
            with: " ", options: .regularExpression)
        value = value.replacingOccurrences(
            of: #"\s+-\s+(?:remaster(?:ed)?|live|remix|version|edit|deluxe|bonus)\b.*$"#,
            with: "", options: [.regularExpression, .caseInsensitive])
        return cleanup(value)
    }

    /// Artist sent to a fallback search: the lead artist remains, featured artists are removed.
    static func queryArtist(_ raw: String) -> String {
        var value = HangulRomanization.fold(raw)
        value = value.replacingOccurrences(
            of: #"\s*(?:feat\.?|ft\.?|featuring|with)\s+.*$"#,
            with: "", options: [.regularExpression, .caseInsensitive])
        return cleanup(value)
    }

    /// Index of the best candidate, or nil when no candidate is close enough to be safe.
    static func bestIndex(_ candidates: [Candidate], match: LyricsMatchInfo) -> Int? {
        var best: (index: Int, score: Double, synced: Bool, durationDelta: Double, lines: Int)?
        let matchTraits = VersionTraits(title: match.title)
        for (index, candidate) in candidates.enumerated() {
            guard let score = score(candidate, match: match, matchTraits: matchTraits) else { continue }
            let delta: Double
            if let duration = candidate.duration, match.durationSeconds > 0 {
                delta = abs(duration - Double(match.durationSeconds))
            } else {
                delta = .infinity
            }
            let candidateRank = (index: index, score: score, synced: candidate.hasSynced,
                                 durationDelta: delta, lines: candidate.syncedLineCount)
            if isBetter(candidateRank, than: best) { best = candidateRank }
        }
        return best?.index
    }

    private static func score(_ candidate: Candidate, match: LyricsMatchInfo, matchTraits: VersionTraits) -> Double? {
        let title = max(
            similarity(candidate.title, match.title),
            similarity(queryTitle(candidate.title), queryTitle(match.title))
        )
        guard title >= minimumTitleSimilarity else { return nil }
        let artist: Double
        if let matchArtist = match.artist, !matchArtist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            artist = max(
                similarity(candidate.artist, matchArtist),
                similarity(queryArtist(candidate.artist), queryArtist(matchArtist))
            )
            guard artist >= minimumArtistSimilarity else { return nil }
        } else {
            artist = 0.7
        }
        let candidateTraits = candidate.traits
        guard let versionAdjustment = candidateTraits.penalty(against: matchTraits) else { return nil }
        var result = title * 0.62 + artist * 0.28 + versionAdjustment
        if let duration = candidate.duration, match.durationSeconds > 0 {
            switch abs(duration - Double(match.durationSeconds)) {
            case ...3: result += 0.10
            case ...8: result += 0.04
            case 30...: result -= 0.12
            default: break
            }
        }
        if let album = match.album, !album.isEmpty, let candidateAlbum = candidate.album {
            if similarity(candidateAlbum, album) >= 0.6 { result += 0.03 }
        }
        if candidate.hasSynced { result += 0.02 }
        return result
    }

    /// Normalized token-set Jaccard and character edit similarity, whichever is stronger.
    /// Hangul search tokens include romanizations, so a Korean title and its Latin spelling
    /// can still meet here.
    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let leftTokens = Set(HangulRomanization.searchTokens(lhs).filter { !$0.isEmpty })
        let rightTokens = Set(HangulRomanization.searchTokens(rhs).filter { !$0.isEmpty })
        guard !leftTokens.isEmpty, !rightTokens.isEmpty else { return 0 }
        let jaccard = Double(leftTokens.intersection(rightTokens).count)
            / Double(leftTokens.union(rightTokens).count)
        let left = compact(lhs)
        let right = compact(rhs)
        guard !left.isEmpty, !right.isEmpty else { return jaccard }
        let distance = levenshtein(left, right)
        let edit = 1 - Double(distance) / Double(max(left.count, right.count))
        return max(jaccard, max(0, edit))
    }

    private static func isBetter(
        _ candidate: (index: Int, score: Double, synced: Bool, durationDelta: Double, lines: Int),
        than best: (index: Int, score: Double, synced: Bool, durationDelta: Double, lines: Int)?
    ) -> Bool {
        guard let best else { return true }
        if abs(candidate.score - best.score) > 0.0001 { return candidate.score > best.score }
        if candidate.synced != best.synced { return candidate.synced }
        if candidate.durationDelta != best.durationDelta { return candidate.durationDelta < best.durationDelta }
        if candidate.lines != best.lines { return candidate.lines > best.lines }
        return candidate.index < best.index
    }

    private static func cleanup(_ value: String) -> String {
        value.replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func compact(_ value: String) -> [Character] {
        Array(cleanup(value).filter { !$0.isWhitespace }.prefix(160))
    }

    private static func levenshtein(_ lhs: [Character], _ rhs: [Character]) -> Int {
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }
        var previous = Array(0...rhs.count)
        var current = Array(repeating: 0, count: rhs.count + 1)
        for (i, left) in lhs.enumerated() {
            current[0] = i + 1
            for (j, right) in rhs.enumerated() {
                let cost = left == right ? 0 : 1
                current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + cost)
            }
            swap(&previous, &current)
        }
        return previous[rhs.count]
    }
}
