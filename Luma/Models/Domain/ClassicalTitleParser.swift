// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Classical work / movement recognition for catalogues that only carry a track title.
///
/// OpenSubsonic servers may send `works` and `movements`, but most Navidrome libraries
/// (and every legacy library) flatten a recording into one string such as
/// `Symphony No. 5 in C minor, Op. 67: I. Allegro con brio`. Search, grouping and the
/// “same work” shelf all need that structure, so it is derived from the title itself:
/// no external metadata, no network.
///
/// The parser is deliberately conservative. It only reports a work when the title
/// carries a work marker (a catalogue number, a numbered genre, or a movement), so pop
/// titles such as `Live at Wembley 1988` or `Billie Jean (Live)` stay untouched.
nonisolated enum ClassicalTitleParser {
    struct Parsed: Sendable, Equatable {
        /// Work name without its movement, e.g. `Symphony No. 5 in C minor`.
        let work: String
        /// Catalogue number when present, e.g. `Op. 67`, `BWV 1007`, `K. 626`.
        let catalogue: String?
        /// Movement heading, e.g. `I. Allegro con brio`.
        let movement: String?
        /// 1-based movement number when the heading states one.
        let movementNumber: Int?

        /// Stable identity for “all movements of this work”: folded work + catalogue.
        var key: String {
            let base = HangulRomanization.key(work)
            guard let catalogue else { return base }
            return base + "|" + HangulRomanization.key(catalogue)
        }
    }

    /// Genres and forms whose titles are ordinary works, not pop songs.
    private static let workForms: Set<String> = [
        "symphony", "symphonie", "sonata", "concerto", "suite", "quartet", "quintet",
        "trio", "sextet", "septet", "octet", "partita", "prelude", "prélude", "preludes",
        "nocturne", "étude", "etude", "waltz", "valse", "mazurka", "polonaise", "ballade",
        "impromptu", "requiem", "mass", "messe", "cantata", "oratorio", "overture",
        "bagatelle", "serenade", "divertimento", "rhapsody", "fugue", "toccata", "romance",
        "intermezzo", "impromptus", "variations", "concerto grosso", "symphonic poem",
        "symphony no", "string quartet", "piano sonata", "violin concerto", "cello suite",
    ]

    /// Movement headings that follow a colon without a numeral: `: Allegro con brio`.
    private static let movementWords: Set<String> = [
        "allegro", "allegretto", "adagio", "andante", "andantino", "presto", "prestissimo",
        "largo", "larghetto", "lento", "moderato", "vivace", "grave", "maestoso", "scherzo",
        "menuett", "menuet", "minuet", "finale", "aria", "arioso", "rondo", "introitus",
        "kyrie", "gloria", "creduto", "credo", "sanctus", "benedictus", "agnus", "prélude",
        "prelude", "allemande", "courante", "sarabande", "gigue", "bourrée", "gavotte",
        "passacaglia", "chaconne", "adagietto", "lacrimosa", "dies", "rex", "tuba",
        "confutatis", "recordare", "domine", "sostenuto", "con", "moto", "agitato",
        "cantabile", "dolce", "espressivo", "tranquillo", "feroce",
    ]

    private static let romanNumerals: [String: Int] = [
        "i": 1, "ii": 2, "iii": 3, "iv": 4, "v": 5, "vi": 6, "vii": 7,
        "viii": 8, "ix": 9, "x": 10, "xi": 11, "xii": 12,
    ]

    /// Parses a track title into work / catalogue / movement. `nil` when the title shows
    /// no classical work structure.
    static func parse(_ title: String) -> Parsed? {
        let cleaned = strippingEditionTags(title)
        guard !cleaned.isEmpty else { return nil }
        let split = splitMovement(cleaned)
        var work = split.head
        var catalogue = catalogueNumber(in: cleaned)
        if catalogue == nil, let movement = split.movement {
            catalogue = catalogueNumber(in: movement)
        }
        guard let catalogue else {
            guard split.movement != nil || isWorkTitle(work) else { return nil }
            return HeadTail.make(work, catalogue: nil, movement: split.movement)
        }
        // The catalogue number belongs to the work, not to the movement heading.
        if let range = work.range(of: catalogue, options: [.caseInsensitive]) {
            work.removeSubrange(range)
        }
        work = work.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—"))
        if work.isEmpty { work = split.head }
        return HeadTail.make(work, catalogue: catalogue, movement: split.movement)
    }

    /// 1-based movement number a query asks for (`1악장`, `movement 3`, `iii`), else nil.
    static func movementRequest(_ query: String) -> Int? {
        let words = HangulRomanization.words(query)
        for (index, word) in words.enumerated() {
            // "1악장" / "3movement" arrive as one folded word.
            if let value = leadingNumber(in: word), word.contains("악장") || word.contains("movement") {
                return value
            }
            if ["악장", "movement", "movements", "mvt", "mov", "no"].contains(word),
               index + 1 < words.count, let value = Int(words[index + 1]) {
                if word == "no" { continue }  // "no. 5" is a work number, not a movement.
                return value
            }
            if word.count >= 2, let value = romanNumerals[word] { return value }
        }
        return nil
    }

    /// Query words that only express "the Nth movement" rather than text to match.
    /// Ranking removes them from the lexical requirement and uses the number to promote
    /// the movement inside its work.
    static func movementRequestTerms(_ query: String) -> Set<String> {
        let words = HangulRomanization.words(query)
        var terms = Set<String>()
        for (index, word) in words.enumerated() {
            if word.contains("악장") || ["movement", "movements", "mvt", "mov"].contains(word) {
                terms.insert(word)
                if let value = leadingNumber(in: word) { terms.insert(String(value)) }
                if index + 1 < words.count, Int(words[index + 1]) != nil { terms.insert(words[index + 1]) }
                // "3rd movement": the ordinal belongs to the request, a bare work number
                // ("Symphony No. 5, 2악장") does not.
                if index > 0, words[index - 1].contains(where: \.isLetter),
                   Int(leadingNumber(in: words[index - 1]).map(String.init) ?? "") != nil {
                    terms.insert(words[index - 1])
                }
            }
            if word.count >= 2, romanNumerals[word] != nil { terms.insert(word) }
        }
        return terms
    }

    private static func leadingNumber(in word: String) -> Int? {
        var digits = ""
        for character in word {
            guard character.isNumber else { break }
            digits.append(character)
        }
        return Int(digits)
    }

    // MARK: - Pieces

    private struct HeadTail { var head: String; var movement: String?
        static func make(_ work: String, catalogue: String?, movement: String?) -> Parsed {
            Parsed(work: work.trimmingCharacters(in: .whitespacesAndNewlines),
                   catalogue: catalogue,
                   movement: movement?.trimmingCharacters(in: .whitespacesAndNewlines),
                   movementNumber: movement.flatMap(movementNumber(of:)))
        }
    }

    /// Splits `work: movement` and `work - movement` forms.
    private static func splitMovement(_ title: String) -> HeadTail {
        // A colon is the most common separator in catalogue exports.
        if let range = title.range(of: ":") {
            let head = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(title[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if movementNumber(of: tail) != nil || startsWithMovementWord(tail) {
                return HeadTail(head: head, movement: tail)
            }
        }
        // "… - II. Allegro" / "…, 2악장" without a colon.
        if let range = title.range(of: " - ") {
            let head = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(title[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if movementNumber(of: tail) != nil {
                return HeadTail(head: head, movement: tail)
            }
        }
        if let range = title.range(of: #",\s*(\d{1,2}\s*악장|\d{1,2}\s*(st|nd|rd|th)?\s*movement)\s*$"#,
                                  options: [.regularExpression, .caseInsensitive]) {
            let head = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(title[range.lowerBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
            return HeadTail(head: head, movement: tail)
        }
        return HeadTail(head: title, movement: nil)
    }

    /// `I.`, `II.`, `3.`, `1악장`, `movement 2`, `Mvt. 4`, `No. 3` style movement headings.
    private static func movementNumber(of text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        // Roman numeral heading: "I. Allegro", "IV. Finale".
        if let dot = trimmed.firstIndex(of: ".") {
            let head = String(trimmed[..<dot]).trimmingCharacters(in: .whitespaces).lowercased()
            if let value = romanNumerals[head] { return value }
            if let value = Int(head), value > 0, value <= 30 { return value }
        }
        let lowered = trimmed.lowercased()
        let patterns = [
            #"^(\d{1,2})\s*악장"#,
            #"^(?:movement|mvt\.?|mov\.?)\s*(\d{1,2})"#,
            #"^(\d{1,2})\s*(?:st|nd|rd|th)\s+(?:movement|mvt)"#,
        ]
        for pattern in patterns {
            if let range = lowered.range(of: pattern, options: .regularExpression),
               let value = Int(lowered[range].filter(\.isNumber)), value > 0 {
                return value
            }
        }
        return nil
    }

    private static func startsWithMovementWord(_ text: String) -> Bool {
        guard let first = HangulRomanization.words(text).first else { return false }
        return movementWords.contains(first.lowercased())
    }

    /// True when the head looks like a classical work name without a catalogue number.
    private static func isWorkTitle(_ text: String) -> Bool {
        let lowered = HangulRomanization.fold(text)
        if lowered.contains("no.") || lowered.contains(" no ") { return true }
        let words = Set(HangulRomanization.words(text))
        if !words.isDisjoint(with: workForms) { return true }
        return !words.isDisjoint(with: ["bwv", "kv", "k", "hob", "op", "rv", "woo"])
    }

    private static func catalogueNumber(in text: String) -> String? {
        let patterns = [
            #"(?i)\bop\.?\s*\d{1,3}[a-z]?(?:\s*(?:no\.?|/)\s*\d{1,3})?"#,
            #"(?i)\bbwv\s*\d{1,4}[a-z]?"#,
            #"(?i)\b(?:kv|k)\.?\s*\d{1,4}"#,
            #"(?i)\bhob\.?\s*[ivx]+[a-z]?:?\s*\d{1,3}"#,
            #"(?i)\brv\.?\s*\d{1,4}"#,
            #"(?i)\b woo\s*\d{1,3}"#,
        ]
        for pattern in patterns {
            if let range = text.range(of: pattern, options: .regularExpression) {
                return String(text[range]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    /// Drops `(Live)`, `[Remastered 2011]` and `- Deluxe Edition` tails before parsing.
    private static func strippingEditionTags(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let bracket = #"[\(\[]\s*(?i:live|remaster(?:ed)?(?:\s*\d{4})?|deluxe(?:\s+edition)?|expanded|anniversary(?:\s+edition)?|bonus(?:\s+track)?|mono|stereo|instrumental|acoustic(?:\s+version)?|demo)\s*[\)\]]"#
        while let range = text.range(of: bracket, options: .regularExpression) {
            text.removeSubrange(range)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }
}
