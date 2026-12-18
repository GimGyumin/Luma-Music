// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Acceptance rules for a MusicBrainz recording search hit.
///
/// MusicBrainz answers `recording:"…"` with its own relevance score and a list that can contain
/// covers, live versions and same-titled songs by other artists. Taking the first hit that carries
/// an ISRC (what the client used to do) attaches that other recording's identifier to the song,
/// and every external link built from it then points at the wrong track. A hit is accepted only
/// when MusicBrainz rates it strongly and the title — with the artist, when known — agrees.
nonisolated enum MusicBrainzMatchPolicy {
    /// MusicBrainz relevance below which the hit matched on a word rather than the song.
    static let minimumSearchScore = 80
    /// Local agreement score: an exact title alone, or a contained title plus the artist.
    static let minimumLocalScore = 5

    /// The fields of a search hit this policy looks at.
    struct Candidate: Sendable, Equatable {
        let title: String?
        let artistNames: [String]
        let hasISRC: Bool
        let searchScore: Int?

        init(title: String?, artistNames: [String] = [], hasISRC: Bool = false, searchScore: Int? = nil) {
            self.title = title
            self.artistNames = artistNames
            self.hasISRC = hasISRC
            self.searchScore = searchScore
        }
    }

    /// Exact title 5, contained title 3, matching artist credit 3, ISRC present 2.
    static func localScore(_ candidate: Candidate, title: String, artist: String?) -> Int {
        var score = 0
        if titleMatches(candidate.title, title: title) {
            let exact = candidate.title.map { $0.localizedCaseInsensitiveCompare(title) == .orderedSame } ?? false
            score += exact ? 5 : 3
        }
        if let artist, !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           candidate.artistNames.contains(where: { matches($0, artist) }) {
            score += 3
        }
        if candidate.hasISRC { score += 2 }
        return score
    }

    static func accepts(_ candidate: Candidate, title: String, artist: String?) -> Bool {
        if let searchScore = candidate.searchScore, searchScore < minimumSearchScore { return false }
        // The song's own title has to be there at all: a same-artist hit for another song can
        // otherwise reach the threshold on artist and ISRC alone.
        guard titleMatches(candidate.title, title: title) else { return false }
        guard localScore(candidate, title: title, artist: artist) >= minimumLocalScore else { return false }
        // When both sides name an artist they must agree: a same-titled cover would otherwise
        // pass on the title and its own ISRC alone.
        let wanted = artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !wanted.isEmpty, !candidate.artistNames.isEmpty else { return true }
        return candidate.artistNames.contains(where: { matches($0, wanted) })
    }

    /// Credit names and the library's artist string rarely agree exactly (`feat.` credits,
    /// "The …", transliterations), so containment in either direction counts.
    private static func matches(_ credit: String, _ artist: String) -> Bool {
        guard !credit.isEmpty else { return false }
        return credit.localizedCaseInsensitiveContains(artist)
            || artist.localizedCaseInsensitiveContains(credit)
    }

    static func titleMatches(_ candidateTitle: String?, title: String) -> Bool {
        guard let candidateTitle, !candidateTitle.isEmpty, !title.isEmpty else { return false }
        return candidateTitle.localizedCaseInsensitiveCompare(title) == .orderedSame
            || candidateTitle.localizedCaseInsensitiveContains(title)
            || title.localizedCaseInsensitiveContains(candidateTitle)
    }

    /// ISO 3901 (ISRC): two letters, three alphanumerics, two digits, five digits.
    static func isValidISRC(_ value: String) -> Bool {
        let characters = Array(value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
        guard characters.count == 12 else { return false }
        let isLetter: (Character) -> Bool = { $0.isASCII && $0.isLetter }
        let isDigit: (Character) -> Bool = { $0.isASCII && $0.isNumber }
        return characters[0..<2].allSatisfy(isLetter)
            && characters[2..<5].allSatisfy { isLetter($0) || isDigit($0) }
            && characters[5..<12].allSatisfy(isDigit)
    }

    /// MusicBrainz entity identifiers (recording, release, artist, work) are UUIDs. The value is
    /// interpolated into a request path, so it is checked before it is used.
    static func isValidMBID(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 5, parts.map(\.count).elementsEqual([8, 4, 4, 4, 12]) else { return false }
        return parts.allSatisfy { part in part.allSatisfy(\.isHexDigit) }
    }
}
