// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Hangul ↔ Latin search support.
///
/// Siri/local search compares a query against catalog strings. Korean and Latin are
/// different scripts, so a raw substring match can never match a Hangul query to a
/// Latin title (or the reverse). `HangulRomanization` romanizes Hangul so both sides
/// of a comparison share a script, and folds case / diacritics / full-width glyphs.
///
/// Three romanization families are emitted for a Hangul word because Korean names are
/// spelled several ways in real libraries: Revised Romanization (`김규민` → `gimgyumin`),
/// McCune–Reischauer without diacritics (`김규민` → `kimkyumin`, the spelling most
/// international catalogues and Discogs/Apple exports use), and the surname spellings
/// that do not follow either system (`이` → `lee`, `박` → `park`). Indexed entries also
/// carry their 초성 form (`김규민` → `ㄱㄱㅁ`) so a Korean keyboard's initial-consonant
/// search finds them.
nonisolated enum HangulRomanization {

    // MARK: - Folding

    /// Case, width, diacritic and jamo-folded form of `text`.
    ///
    /// Compatibility decomposition (NFKD) normalizes full-width Latin and splits Hangul
    /// syllables into conjoining jamo; combining marks are dropped and the result is
    /// recomposed to NFC so Hangul syllables stay one scalar each. Anything left as
    /// conjoining jamo is mapped to the compatibility jamo a Korean keyboard produces.
    static func fold(_ text: String) -> String {
        var buffer = String.UnicodeScalarView()
        buffer.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.decomposedStringWithCompatibilityMapping.unicodeScalars
        where scalar.properties.generalCategory != .nonspacingMark {
            buffer.append(scalar)
        }
        let composed = String(buffer).precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
        var out = ""
        out.reserveCapacity(composed.count)
        for scalar in composed.unicodeScalars {
            let canonical = Self.canonicalKana(scalar)
            out += conjoiningJamo[canonical.value] ?? String(canonical)
        }
        return out
    }

    /// Hiragana and katakana are the same search unit for Japanese titles. NFKD already
    /// maps half-width katakana to full-width; this maps hiragana (and the iteration marks)
    /// to katakana so `さくら` and `サクラ` produce the same folded token. Voiced kana lose
    /// their combining mark during the fold and therefore also meet here.
    private static func canonicalKana(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        switch scalar.value {
        case 0x3041...0x3096, 0x309D...0x309F:
            return Unicode.Scalar(scalar.value + 0x60) ?? scalar
        default:
            return scalar
        }
    }

    /// Words of the folded text: maximal runs of letters and digits.
    static func words(_ text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Whole-phrase comparison key: folded words joined by a single space.
    ///
    /// The catalog precomputes this same key per entry, so an exact-title or prefix
    /// test is a plain string comparison instead of a per-row `json_extract` + `lower`.
    static func key(_ text: String) -> String { words(text).joined(separator: " ") }

    // MARK: - Romanization

    enum Style: Sendable { case revised, mccuneReischauer }

    /// Romanizes Hangul syllables and compatibility jamo. Non-Hangul characters pass
    /// through unchanged. Defaults to Revised Romanization.
    static func romanize(_ text: String, style: Style = .revised) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            out += romanized(scalar, style: style) ?? String(scalar)
        }
        return out
    }

    /// Initial-consonant form (초성), the way a Korean keyboard searches.
    static func initials(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (0xAC00...0xD7A3).contains(value) {
                out.append(choseong[Int((value - 0xAC00) / 588)])
            } else if (0x3131...0x314E).contains(value) {
                out.append(Character(scalar))
            } else {
                out.append(Character(scalar))
            }
        }
        return out
    }

    /// True when the text is nothing but compatibility jamo (a typed 초성 query).
    static func isJamoOnly(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { (0x3131...0x3163).contains($0.value) }
    }

    // MARK: - Search tokens

    /// Query-side tokens: the word itself, its romanizations and common surname spellings.
    ///
    /// A typed 초성 word contributes its own form; an ordinary syllable word does not
    /// expand to 초성 here, because a two-character 초성 probe matches most of a Korean
    /// library and only widens the candidate set without improving the result.
    static func searchTokens(_ text: String) -> [String] { tokens(text, forIndex: false) }

    /// Index-side tokens: `searchTokens` plus the 초성 form of every Hangul word, so a
    /// typed 초성 query can reach it.
    static func indexTokens(_ text: String) -> [String] { tokens(text, forIndex: true) }

    private static func tokens(_ text: String, forIndex: Bool) -> [String] {
        var tokens: [String] = []
        var seen = Set<String>()
        func add(_ token: String) {
            guard !token.isEmpty, seen.insert(token).inserted else { return }
            tokens.append(token)
        }
        for word in words(text) {
            add(word)
            guard word.unicodeScalars.contains(where: { isHangul($0) }) else { continue }
            if isJamoOnly(word) {
                // Typed initials, not text: romanizing them would make "ㅂㄹㅇ" search for
                // "br"/"pr" and pull in unrelated Latin titles.
                add(initials(word))
                continue
            }
            add(romanize(word).lowercased())
            add(romanize(word, style: .mccuneReischauer).replacingOccurrences(of: "'", with: "").lowercased())
            if forIndex {
                // Entry-side only: a typed 초성 query is matched against these tokens.
                let initials = initials(word)
                if initials.count >= 2 { add(initials) }
                // "kim gyumin" typed without a space, for a name whose first syllable is
                // a surname: the mixed spelling no single system produces.
                if word.count > 1, let variants = surnameVariants[String(word.prefix(1))] {
                    let rest = romanize(String(word.dropFirst())).lowercased()
                    for variant in variants { add(variant + rest) }
                }
            }
            if word.count == 1 {
                for variant in surnameVariants[word] ?? [] { add(variant) }
            }
        }
        if forIndex {
            // A Korean phrase typed without spaces ("빌리진") is the common initial-consonant
            // query. Per-word tokens alone would require "ㅂㄹ ㅈ"; add the whole-phrase
            // initial form so "ㅂㄹㅈ" reaches "빌리 진" and "ㅁㅇㅋㅈㅅ" reaches "마이클 잭슨".
            let hangulWords = words(text).filter { word in word.unicodeScalars.contains(where: { isHangul($0) }) }
            if hangulWords.count >= 2 {
                let phraseInitials = initials(hangulWords.joined())
                if phraseInitials.count >= 2 { add(phraseInitials) }
            }
        }
        return tokens
    }

    /// Every Latin spelling of a whole name, concatenated the way a keyboard without
    /// spaces produces it: `김규민` → `gimgyumin`, `kimgyumin`, `kymgyumin`; `김 규민` too.
    /// Ranking uses these to accept a romanized query (`kim gyumin`) for a Hangul entry.
    static func romanizedKeys(_ text: String) -> [String] {
        let words = words(text)
        guard !words.isEmpty, words.contains(where: { $0.unicodeScalars.contains(where: { isHangul($0) }) }) else {
            return []
        }
        let romanized = words.map { romanize($0).lowercased() }
        var keys = [romanized.joined()]
        // Substitute the surname spelling of the first syllable.
        let first = words[0]
        if first.count > 1, !isJamoOnly(first) {
            let syllable = String(first.prefix(1))
            let rest = String(first.dropFirst())
            for variant in surnameVariants[syllable] ?? [] where variant != romanized[0] {
                var parts = romanized
                parts[0] = variant + romanize(rest).lowercased()
                keys.append(parts.joined())
            }
        }
        return Array(Set(keys))
    }

    // MARK: - Hangul syllable decomposition

    private static func romanized(_ scalar: Unicode.Scalar, style: Style) -> String? {
        let value = scalar.value
        let tables: (initials: [String], vowels: [String], finals: [String]) =
            style == .revised ? (initialConsonants, vowels, finalConsonants)
                              : (mrInitialConsonants, mrVowels, mrFinalConsonants)
        if (0xAC00...0xD7A3).contains(value) {
            let code = value - 0xAC00
            return tables.initials[Int(code / 588)]
                + tables.vowels[Int((code % 588) / 28)]
                + tables.finals[Int(code % 28)]
        }
        if (0x3131...0x318E).contains(value) {
            return style == .revised
                ? compatibilityJamo[value]
                : mrCompatibilityJamo[value]
        }
        return nil
    }

    private static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return (0xAC00...0xD7A3).contains(value)
            || (0x1100...0x11FF).contains(value)
            || (0x3130...0x318F).contains(value)
    }

    // MARK: - Revised Romanization tables

    private static let initialConsonants = [
        "g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s",
        "ss", "", "j", "jj", "ch", "k", "t", "p", "h",
    ]

    private static let vowels = [
        "a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa",
        "wae", "oe", "yo", "u", "wo", "we", "wi", "yu", "eu", "ui", "i",
    ]

    private static let finalConsonants = [
        "", "k", "k", "k", "n", "n", "n", "t", "l", "k",
        "m", "l", "l", "l", "p", "l", "m", "p", "p", "t",
        "t", "ng", "t", "t", "k", "t", "p", "t",
    ]

    private static let compatibilityJamo: [UInt32: String] = [
        0x3131: "g", 0x3132: "kk", 0x3134: "n", 0x3137: "d", 0x3138: "tt",
        0x3139: "r", 0x3141: "m", 0x3142: "b", 0x3143: "pp", 0x3145: "s",
        0x3146: "ss", 0x3147: "", 0x3148: "j", 0x3149: "jj", 0x314A: "ch",
        0x314B: "k", 0x314C: "t", 0x314D: "p", 0x314E: "h",
        0x314F: "a", 0x3150: "ae", 0x3151: "ya", 0x3152: "yae", 0x3153: "eo",
        0x3154: "e", 0x3155: "yeo", 0x3156: "ye", 0x3157: "o", 0x3158: "wa",
        0x3159: "wae", 0x315A: "oe", 0x315B: "yo", 0x315C: "u", 0x315D: "wo",
        0x315E: "we", 0x315F: "wi", 0x3160: "yu", 0x3161: "eu", 0x3162: "ui",
        0x3163: "i",
    ]

    // MARK: - McCune–Reischauer tables (apostrophes dropped so the result is typeable)

    private static let mrInitialConsonants = [
        "k", "kk", "n", "t", "tt", "r", "m", "p", "pp", "s",
        "ss", "", "ch", "tch", "ch", "k", "t", "p", "h",
    ]

    private static let mrVowels = [
        "a", "ae", "ya", "yae", "o", "e", "yo", "ye", "o", "wa",
        "wae", "oe", "yo", "u", "wo", "we", "wi", "yu", "u", "ui", "i",
    ]

    private static let mrFinalConsonants = [
        "", "k", "k", "ks", "n", "nj", "nh", "t", "l", "lk",
        "lm", "lp", "ls", "lt", "lp", "lh", "m", "p", "ps", "t",
        "t", "ng", "t", "t", "k", "t", "p", "t",
    ]

    private static let mrCompatibilityJamo: [UInt32: String] = [
        0x3131: "k", 0x3132: "kk", 0x3134: "n", 0x3137: "t", 0x3138: "tt",
        0x3139: "r", 0x3141: "m", 0x3142: "p", 0x3143: "pp", 0x3145: "s",
        0x3146: "ss", 0x3147: "", 0x3148: "ch", 0x3149: "tch", 0x314A: "ch",
        0x314B: "k", 0x314C: "t", 0x314D: "p", 0x314E: "h",
        0x314F: "a", 0x3150: "ae", 0x3151: "ya", 0x3152: "yae", 0x3153: "o",
        0x3154: "e", 0x3155: "yo", 0x3156: "ye", 0x3157: "o", 0x3158: "wa",
        0x3159: "wae", 0x315A: "oe", 0x315B: "yo", 0x315C: "u", 0x315D: "wo",
        0x315E: "we", 0x315F: "wi", 0x3160: "yu", 0x3161: "u", 0x3162: "ui",
        0x3163: "i",
    ]

    // MARK: - 초성 and jamo tables

    private static let choseong: [Character] = [
        "ㄱ", "ㄲ", "ㄴ", "ㄷ", "ㄸ", "ㄹ", "ㅁ", "ㅂ", "ㅃ", "ㅅ",
        "ㅆ", "ㅇ", "ㅈ", "ㅉ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ",
    ]

    private static let conjoiningJamo: [UInt32: String] = [
        0x1100: "ㄱ", 0x1101: "ㄲ", 0x1102: "ㄴ", 0x1103: "ㄷ", 0x1104: "ㄸ",
        0x1105: "ㄹ", 0x1106: "ㅁ", 0x1107: "ㅂ", 0x1108: "ㅃ", 0x1109: "ㅅ",
        0x110A: "ㅆ", 0x110B: "ㅇ", 0x110C: "ㅈ", 0x110D: "ㅉ", 0x110E: "ㅊ",
        0x110F: "ㅋ", 0x1110: "ㅌ", 0x1111: "ㅍ", 0x1112: "ㅎ",
        0x1161: "ㅏ", 0x1162: "ㅐ", 0x1163: "ㅑ", 0x1164: "ㅒ", 0x1165: "ㅓ",
        0x1166: "ㅔ", 0x1167: "ㅕ", 0x1168: "ㅖ", 0x1169: "ㅗ", 0x116A: "ㅘ",
        0x116B: "ㅙ", 0x116C: "ㅚ", 0x116D: "ㅛ", 0x116E: "ㅜ", 0x116F: "ㅝ",
        0x1170: "ㅞ", 0x1171: "ㅟ", 0x1172: "ㅠ", 0x1173: "ㅡ", 0x1174: "ㅢ",
        0x1175: "ㅣ",
    ]

    /// Surname spellings that neither romanization system produces. Only single-syllable
    /// Hangul words use this table, so a common syllable inside a longer name cannot
    /// pull in unrelated Latin words.
    private static let surnameVariants: [String: [String]] = [
        "김": ["kim", "gim", "kym"], "이": ["lee", "yi", "ri", "i"],
        "박": ["park", "pak", "bak"], "최": ["choi", "choe"],
        "정": ["jung", "jeong", "chung", "chong"], "강": ["kang", "gang"],
        "조": ["cho", "jo"], "윤": ["yoon", "yun"], "장": ["jang", "chang"],
        "임": ["lim", "im", "yim"], "한": ["han"], "오": ["oh", "o"],
        "서": ["seo", "suh"], "신": ["shin", "sin"], "권": ["kwon", "gwon"],
        "황": ["hwang", "whang"], "안": ["ahn", "an"], "송": ["song"],
        "류": ["ryu", "yu", "liu"], "홍": ["hong"], "전": ["jeon", "jun", "chun"],
        "고": ["ko", "go"], "문": ["moon", "mun"], "양": ["yang"],
        "손": ["son", "sohn"], "배": ["bae", "bai"], "백": ["baek", "paek", "back"],
        "허": ["heo", "hur", "huh"], "유": ["yoo", "yu"], "남": ["nam"],
        "심": ["sim", "shim"], "노": ["noh", "no", "roh"], "하": ["ha"],
        "곽": ["kwak", "gwak"], "성": ["sung", "seong"], "차": ["cha"],
        "주": ["joo", "ju", "chu"], "우": ["woo", "wu", "u"], "구": ["koo", "gu"],
        "민": ["min"], "진": ["jin", "chin"], "나": ["na"], "지": ["ji", "jee"],
        "엄": ["um", "eom", "om"], "채": ["chae", "che"], "원": ["won", "weon"],
        "천": ["chun", "cheon"], "방": ["bang", "pang"], "공": ["kong", "gong"],
        "현": ["hyun", "hyeon"], "함": ["ham"], "변": ["byun", "byeon"],
        "염": ["yeom", "yom"], "여": ["yeo"], "추": ["chu", "choo"],
        "도": ["do", "to"], "소": ["so"], "석": ["seok", "suk"],
        "선": ["seon", "sun"], "설": ["seol", "sul"], "마": ["ma"],
        "길": ["gil", "kil"], "연": ["yeon", "yun"], "위": ["wi", "wee"],
        "표": ["pyo"], "명": ["myung", "myeong"], "기": ["ki", "gi"],
        "반": ["ban", "pan"], "왕": ["wang"], "금": ["keum", "geum", "kum"],
        "옥": ["ok"], "육": ["yook", "yuk"], "인": ["in"], "제": ["je", "che"],
        "모": ["mo"], "국": ["kook", "guk", "kuk"], "은": ["eun", "un"],
        "용": ["yong"], "예": ["ye"], "경": ["kyung", "gyeong"],
        "봉": ["bong"], "사": ["sa"], "부": ["boo", "bu"], "가": ["ka", "ga"],
        "복": ["bok", "pok"], "태": ["tae"], "목": ["mok"], "형": ["hyung", "hyeong"],
        "두": ["doo", "du"], "학": ["hak"], "피": ["pi"],
    ]
}
