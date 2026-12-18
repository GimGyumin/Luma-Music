// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Query-time ranking is independent of search providers and playback identity.
nonisolated enum LibrarySearchRanking {
    enum Kind: String, Sendable { case artist, album, song, playlist }
    struct Signals: Sendable, Codable {
        var plays = 0
        var lastPlayed: Date?
        var favorite = false
        func score(at date: Date) -> Double {
            let age = lastPlayed.map { max(0, date.timeIntervalSince($0)) / 86_400 }
            return min(10, log2(1 + Double(max(0, plays))) * 2)
                + (age.map { 4 / (1 + $0 / 14) } ?? 0) + (favorite ? 4 : 0)
        }
    }
    struct Candidate: Sendable {
        let id: String
        let kind: Kind
        let title: String
        var artist = ""
        var album = ""
        var details = ""
        var albumID: String?
        var signals = Signals()
        var externalPosition: Int?
        /// The title shown in the app's language, searched like the title.
        var alternateTitle: String?
        var alternateArtist: String?
    }
    struct Hit: Sendable {
        let id: String
        let kind: Kind
        let tier: Int
        let field: String
        let score: Double
        let external: Double
        let personal: Double
        let fts: Double
        let version: Int
        let title: String
        let family: String
        let albumKey: String
    }
    struct Result: Sendable {
        var lexical: [Hit]
        var top: [Hit]
        var intent: String {
            guard let first = lexical.first else { return "unknown" }
            if first.version > 0 { return "edition" }
            if first.field == "combined" { return "combined" }
            if first.tier <= 2 { return first.kind.rawValue }
            return first.field
        }
    }

    static func words(_ text: String) -> [String] { HangulRomanization.words(text) }
    private static let editions: Set<String> = [
        "live", "remix", "remaster", "remastered", "demo", "instrumental", "edit", "deluxe",
        "anniversary", "compilation", "atmos", "라이브", "리믹스", "리마스터", "데모"
    ]
    /// One insertion, deletion, substitution or adjacent transposition on a substantial word.
    static func near(_ lhs: String, _ rhs: String) -> Bool {
        guard lhs.count >= 4, abs(lhs.count - rhs.count) <= 1 else { return false }
        let a = Array(lhs), b = Array(rhs)
        var i = 0
        while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        if a.count == b.count {
            if i == a.count { return true }
            if a.dropFirst(i + 1).elementsEqual(b.dropFirst(i + 1)) { return true }
            return i + 1 < a.count && a[i] == b[i+1] && a[i+1] == b[i]
                && a.dropFirst(i+2).elementsEqual(b.dropFirst(i+2))
        }
        return a.count > b.count
            ? a.dropFirst(i+1).elementsEqual(b.dropFirst(i))
            : b.dropFirst(i+1).elementsEqual(a.dropFirst(i))
    }

    static func rank(_ candidates: [Candidate], query: String, related: Set<String> = [],
                     semantic: Set<String> = [], fts: [String: Double] = [:],
                     now: Date = Date()) -> Result {
        // `1악장`, `movement 3`, `ii` ask for one movement of a work rather than the work,
        // so those words are not required to appear in the text of a hit.
        let movementRequest = ClassicalTitleParser.movementRequest(query)
        let requestWords = movementRequest == nil ? [] : ClassicalTitleParser.movementRequestTerms(query)
        let q = words(query).filter { !requestWords.contains($0) }
        guard !q.isEmpty else { return Result(lexical: [], top: []) }
        let phrase = q.joined(separator: " ")
        var seen = Set<String>()
        var hits: [Hit] = []
        for c in candidates {
            if Task.isCancelled { return .init(lexical: [], top: []) }
            guard seen.insert(c.id).inserted else { continue }
            var searched = c.title
            if let alternate = c.alternateTitle {
                let translated = words(alternate), original = words(c.title)
                if !q.allSatisfy({ token in original.contains { $0.contains(token) } }),
                   q.contains(where: { token in translated.contains { $0.contains(token) } }) { searched = alternate }
            }
            let name = words(searched), title = name.joined(separator: " ")
            let artist = words(c.artist) + words(c.alternateArtist ?? ""), album = words(c.album)
            let detail = words(c.details)
            let all = name + artist + album + detail
            func covered(_ field: [String]) -> Bool {
                q.allSatisfy { token in field.contains { $0.hasPrefix(token) } }
            }
            // Built only if the cheaper tiers all fail: every spelling Luma indexes for the
            // candidate's words (Revised, McCune–Reischauer, surname variants, 초성).
            var indexedCache: [String]?
            var keysCache: [String]?
            func romanizedMatch() -> Bool {
                let tokens: [String]
                if let indexedCache { tokens = indexedCache } else {
                    // Feed the original fields as well as the word array: indexTokens can
                    // add a whole-phrase 초성 form ("빌리 진" → "ㅂㄹㅈ") only when it sees
                    // the words together.
                    tokens = [searched, c.artist, c.alternateArtist ?? "", c.album, c.details]
                        .flatMap { HangulRomanization.indexTokens($0) }
                    indexedCache = tokens
                }
                if q.allSatisfy({ t in tokens.contains { $0.hasPrefix(t) } }) { return true }
                let keys: [String]
                if let keysCache { keys = keysCache } else {
                    keys = HangulRomanization.romanizedKeys(name.joined(separator: " "))
                        + HangulRomanization.romanizedKeys(artist.joined(separator: " "))
                    keysCache = keys
                }
                guard !keys.isEmpty else { return false }
                return keys.contains { $0.hasPrefix(q.joined()) }
            }
            let tier: Int, strength: Int, field: String
            if title == phrase { (tier, strength, field) = (1, 60, "title") }
            else if covered(name) {
                let exactWords = q.allSatisfy(name.contains)
                (tier, strength, field) = (2, (exactWords ? 48 : 38) + (title.hasPrefix(phrase) ? 5 : 0), "title")
            } else if covered(all), q.count > 1, !covered(artist), !covered(album) {
                (tier, strength, field) = (3, 46, "combined")
            } else if covered(artist) || covered(album) || related.contains(c.id) {
                (tier, strength, field) = (4, 36, covered(artist) ? "artist" : covered(album) ? "album" : "relationship")
            } else if q.allSatisfy({ t in all.contains { $0.contains(t) } }) {
                (tier, strength, field) = (5, 34, "substring")
            } else if romanizedMatch() {
                (tier, strength, field) = (5, 36, "romanization")
            } else if q.allSatisfy({ t in all.contains { $0 == t || near(t, $0) } }) {
                (tier, strength, field) = (5, 26, "spelling")
            } else if semantic.contains(c.id) {
                (tier, strength, field) = (5, 12, "index")
            } else { continue }
            let variants = editions.intersection(name + album + detail)
            let requested = variants.intersection(q)
            var version = !requested.isEmpty ? 7 : (variants.isEmpty ? 0 : -6)
            // Movement headings of one work share a family, so a work listed once never
            // floods the top results with all of its movements. Asking for a movement
            // promotes exactly that movement inside its family.
            let classical = c.kind == .song ? ClassicalTitleParser.parse(c.title) : nil
            if let movementRequest {
                if classical?.movementNumber == movementRequest { version = 9 }
                else if classical?.movementNumber != nil { version = -8 }
            }
            let personal = c.signals.score(at: now)
            let typeBonus = c.kind == .artist && tier <= 2 ? 20 : c.kind == .album ? 4 : 0
            let ftsValue = min(1, max(0, fts[c.id] ?? 0))
            let external = c.externalPosition.map { 10 / sqrt(Double(max(1, $0))) } ?? 0
            let score = Double(strength + typeBonus + version) + personal + ftsValue + external
            // A title suffix is used only for spacing in Top Results. Every recording keeps its own ID.
            let core = name.firstIndex(where: editions.contains).map { Array(name.prefix($0)) } ?? name
            let family: String
            if let classical, !artist.isEmpty {
                family = (artist + ["|", classical.key]).joined(separator: " ")
            } else {
                family = c.kind == .song && !artist.isEmpty
                    ? (artist + ["|"] + (core.isEmpty ? name : core)).joined(separator: " ") : ""
            }
            hits.append(.init(id: c.id, kind: c.kind, tier: tier, field: field, score: score,
                              external: external, personal: personal, fts: ftsValue, version: version, title: title,
                              family: family, albumKey: c.albumID ?? (album.isEmpty ? "" : (artist + album).joined(separator: " "))))
        }
        hits.sort {
            if $0.tier != $1.tier { return $0.tier < $1.tier }
            if $0.score != $1.score { return $0.score > $1.score }
            return ($0.title, $0.id) < ($1.title, $1.id)
        }
        var pool = hits, top: [Hit] = []
        var albums: [String: Int] = [:], families: [String: Int] = [:], types: [Kind: Int] = [:]
        func adjusted(_ hit: Hit) -> Double {
            guard hit.tier != 1 else { return hit.score }
            let albumPenalty = hit.kind == .song ? albums[hit.albumKey, default: 0] * 7 : 0
            let penalty = albumPenalty + families[hit.family, default: 0] * 18 + types[hit.kind, default: 0] * 4
            return hit.score - Double(penalty)
        }
        while let first = pool.first, top.count < 20 {
            var best = 0
            if first.tier != 1 {
                for i in pool.indices.dropFirst() {
                    guard pool[i].tier == first.tier else { break }
                    if adjusted(pool[i]) > adjusted(pool[best]) { best = i }
                }
            }
            let hit = pool.remove(at: best)
            top.append(hit)
            types[hit.kind, default: 0] += 1
            if !hit.family.isEmpty { families[hit.family, default: 0] += 1 }
            if hit.kind == .song, !hit.albumKey.isEmpty { albums[hit.albumKey, default: 0] += 1 }
        }
        return .init(lexical: hits, top: top + pool)
    }
}
