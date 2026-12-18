// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

// MARK: - Timing

nonisolated enum LyricTimingMode: String, Equatable, Sendable {
    case word
    case line
    case none
}

/// The document-wide timing parameters a TTML time expression is read against.
///
/// TTML2 defines frames and ticks as `ttp:frameRate` / `ttp:subFrameRate` / `ttp:tickRate`
/// divisions of a second (§7.2.5, §7.2.9, §7.2.10), with defaults of 30, 1 and frameRate ×
/// subFrameRate. Apple's lyric documents use plain seconds, but a document from a server-side
/// generator or another tool may use the frame form; without these parameters those time
/// expressions parse as `nil` and the lines carrying them are dropped.
nonisolated struct LyricTimingParameters: Equatable, Sendable {
    var frameRate: Double = 30
    var subFrameRate: Double = 1
    var tickRate: Double = 30

    init() {}

    /// `parameter` returns the value of a `ttp:` attribute on `<tt>` (`frameRate`, …).
    init(parameter: (String) -> String?) {
        var frameRate: Double = 30
        if let raw = parameter("frameRate"), let value = Double(raw), value > 0 { frameRate = value }
        if let raw = parameter("frameRateMultiplier") {
            // `numerator denominator`, used for 29.97 and other non-integral rates.
            let parts = raw.split(whereSeparator: { $0.isWhitespace }).compactMap { Double($0) }
            if parts.count == 2, parts[0] > 0, parts[1] > 0 { frameRate *= parts[0] / parts[1] }
        }
        var subFrameRate = 1.0
        if let raw = parameter("subFrameRate"), let value = Double(raw), value > 0 { subFrameRate = value }
        var tickRate = frameRate * subFrameRate
        if let raw = parameter("tickRate"), let value = Double(raw), value > 0 { tickRate = value }
        self.frameRate = frameRate
        self.subFrameRate = subFrameRate
        self.tickRate = tickRate
    }
}

nonisolated enum LyricTime {
    /// Parses a TTML time expression: `44.554`, `1:11.512`, `01:11.512`, `00:01:02:15` (frames),
    /// `2.5s`, `40t` (ticks) — the clock-time and offset-time forms of TTML2 §12.3.1.
    static func parse(_ string: String, timing: LyricTimingParameters = LyricTimingParameters()) -> TimeInterval? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for (suffix, multiplier) in [("ms", 0.001), ("h", 3600.0), ("m", 60.0), ("s", 1.0)] {
            if trimmed.hasSuffix(suffix) {
                guard let value = Double(trimmed.dropLast(suffix.count)), value.isFinite, value >= 0 else { return nil }
                return checked(value * multiplier)
            }
        }
        // Frames and ticks are offset-time metrics whose length comes from the document.
        for (suffix, rate) in [("f", timing.frameRate), ("t", timing.tickRate)] where trimmed.hasSuffix(suffix) {
            guard rate.isFinite, rate > 0,
                  let value = Double(trimmed.dropLast(suffix.count)), value.isFinite, value >= 0 else { return nil }
            return checked(value / rate)
        }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        // clock-time: hours ":" minutes ":" seconds ( fraction | ":" frames ( "." sub-frames )? )?
        if parts.count == 4 {
            guard timing.frameRate.isFinite, timing.frameRate > 0, timing.subFrameRate > 0,
                  let hours = Double(parts[0]), let minutes = Double(parts[1]),
                  let seconds = Double(parts[2]), hours >= 0, minutes >= 0, seconds >= 0 else { return nil }
            let frameParts = parts[3].split(separator: ".", omittingEmptySubsequences: false)
            guard frameParts.count <= 2, let frames = Double(frameParts[0]), frames >= 0 else { return nil }
            var subFrames = 0.0
            if frameParts.count == 2 {
                guard let parsed = Double(frameParts[1]), parsed >= 0 else { return nil }
                subFrames = parsed
            }
            let value = hours * 3600 + minutes * 60 + seconds
                + frames / timing.frameRate
                + subFrames / (timing.subFrameRate * timing.frameRate)
            return checked(value)
        }
        guard parts.allSatisfy({ Double($0).map { $0.isFinite && $0 >= 0 } == true }) else { return nil }
        let value: Double
        switch parts.count {
        case 1:
            guard let seconds = Double(parts[0]) else { return nil }
            value = seconds
        case 2:
            guard let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
            value = minutes * 60 + seconds
        case 3:
            guard let hours = Double(parts[0]),
                  let minutes = Double(parts[1]),
                  let seconds = Double(parts[2]) else { return nil }
            value = hours * 3600 + minutes * 60 + seconds
        default:
            return nil
        }
        return checked(value)
    }

    /// Rejects values a time expression cannot mean: negative, non-finite, or so large that
    /// millisecond conversion would overflow.
    private static func checked(_ seconds: Double) -> TimeInterval? {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) / 2000 else { return nil }
        return seconds
    }

    static func seconds(fromMilliseconds ms: Int) -> TimeInterval {
        TimeInterval(ms) / 1000
    }

    static func milliseconds(fromSeconds seconds: TimeInterval) -> Int {
        guard seconds.isFinite, abs(seconds) < Double(Int.max) / 2000 else { return 0 }
        return Int((seconds * 1000).rounded())
    }
}

// MARK: - Role

nonisolated enum LyricRole: Equatable, Sendable, Hashable {
    case main
    case background
    case custom(String)

    static func map(_ raw: String?) -> LyricRole {
        guard let raw, !raw.isEmpty else { return .main }
        let lower = raw.lowercased()
        if lower == "x-bg" || lower == "bg" || lower == "background" || lower.hasSuffix("-bg") {
            return .background
        }
        if lower == "main" || lower == "voice" { return .main }
        return .custom(raw)
    }

    var isBackground: Bool {
        if case .background = self { return true }
        return false
    }
}

// MARK: - Document model

nonisolated struct LyricAgent: Equatable, Sendable, Hashable {
    let id: String
    let name: String?
    let type: String?
    /// Wire / TTML role string when present (`main`, `bg`, `voice`, …).
    let role: String?
}

nonisolated struct LyricWord: Equatable, Sendable, Hashable {
    struct RubySegment: Equatable, Sendable, Hashable {
        let text: String
        let begin: TimeInterval
        let end: TimeInterval
    }

    let text: String
    let begin: TimeInterval
    let end: TimeInterval
    let role: LyricRole
    var agentId: String? = nil
    var ruby: String? = nil
    var rubySegments: [RubySegment] = []
}

nonisolated struct LyricLine: Equatable, Sendable, Hashable {
    let begin: TimeInterval?
    let end: TimeInterval?
    let key: String?
    let agentId: String?
    let words: [LyricWord]
    /// Stable document order (TTML / source order). Never reorder for rendering.
    let documentOrder: Int
    /// Index into OpenSubsonic `line[]` when adapted from JSON; `nil` for pure TTML.
    let sourceLineIndex: Int?
    var preservesSourceSpacing: Bool = false
    var preservesSourceTiming: Bool = false

    var mainWords: [LyricWord] { words.filter { !$0.role.isBackground } }
    var backgroundWords: [LyricWord] { words.filter(\.role.isBackground) }
    var isBackgroundOnly: Bool {
        !words.isEmpty && words.allSatisfy(\.role.isBackground)
    }

    var displayText: String {
        let texts = mainWords.map(\.text)
        if preservesSourceSpacing {
            return texts.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Without an authoritative full line, preserve explicit spaces and do not
        // invent separators between CJK syllables or mixed-script fragments.
        let isCJK = texts.contains { text in
            text.unicodeScalars.contains { scalar in
                switch scalar.value {
                case 0xAC00...0xD7AF,   // Hangul Syllables
                     0x1100...0x11FF,   // Hangul Jamo
                     0x3130...0x318F,   // Hangul Compatibility Jamo
                     0x4E00...0x9FFF,   // CJK Unified Ideographs
                     0x3040...0x30FF,   // Hiragana + Katakana
                     0x3400...0x4DBF,   // CJK Extension A
                     0xF900...0xFAFF,   // CJK Compatibility Ideographs
                     0x2E80...0x2EFF:   // CJK Radicals Supplement
                    return true
                default: return false
                }
            }
        }
        if isCJK {
            let joined = texts.joined()
            return joined
        }
        // TTML words mostly carry their own trailing spaces ("Your "), except the last word
        // in a line, glued syllables ("heart"+"breaker"), and background spans.
        // Explicit whitespace takes precedence over fallback word separators.
        let needsSpaceSeparator = !texts.contains { $0.contains(where: \.isWhitespace) }
        let joined = texts.joined(separator: needsSpaceSeparator ? " " : "")
        return joined.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var resolvedBegin: TimeInterval? {
        begin ?? words.map(\.begin).min()
    }

    var resolvedEnd: TimeInterval? {
        end ?? words.compactMap(\.end).max()
    }
}

nonisolated struct LyricSection: Equatable, Sendable, Hashable {
    let begin: TimeInterval?
    let end: TimeInterval?
    let songPart: String?
    let lines: [LyricLine]
}

/// One `<translation><text for="key">` value with x-bg separation done structurally
/// at parse time (SAX level), so the main text and chorus/backing text never merge.
nonisolated struct LyricTranslation: Equatable, Sendable, Hashable {
    /// Main translation text — x-bg spans are **never** appended to this.
    let main: String
    /// Chorus / backing translation pulled from `<span ttm:role="x-bg">`.
    let background: String
    /// Time range of the x-bg span inside the translation (may be nil when untimed).
    /// This is the translation's own timing — NOT the main line's begin/end.
    let backgroundBegin: TimeInterval?
    let backgroundEnd: TimeInterval?
    /// Apple TTML marks machine-generated translation layers with this attribute.
    let automaticallyCreated: Bool

    init(
        main: String,
        background: String,
        backgroundBegin: TimeInterval?,
        backgroundEnd: TimeInterval?,
        automaticallyCreated: Bool = false
    ) {
        self.main = main
        self.background = background
        self.backgroundBegin = backgroundBegin
        self.backgroundEnd = backgroundEnd
        self.automaticallyCreated = automaticallyCreated
    }
}

nonisolated struct LyricTransliteration: Equatable, Sendable, Hashable {
    let words: [LyricWord]
    let automaticallyCreated: Bool
    var main: String { words.filter { !$0.role.isBackground }.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines) }
    var background: String { words.filter(\.role.isBackground).map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines) }
}

nonisolated struct LyricDocument: Equatable, Sendable {
    let language: String?
    let timing: LyricTimingMode
    let duration: TimeInterval?
    let leadingSilence: TimeInterval
    /// Apple Music `<audio lyricOffset="..."/>` — added to playback time before
    /// comparing against TTML begin/end (`displayTime = playerTime + lyricOffset`).
    /// Negative values shift lyrics earlier; positive shift later.
    let lyricOffset: TimeInterval
    let agents: [String: LyricAgent]
    let songwriters: [String]
    let sections: [LyricSection]
    /// TTML `<translation xml:lang>` attribute — language code of the embedded translation.
    var translationLanguage: String? = nil
    /// TTML `<text for="key">` pairs parsed from `<translations>`, keyed by the
    /// referenced `<p itunes:key="...">`. Main text and x-bg are kept separate.
    var translations: [String: LyricTranslation] = [:]
    var translationsByLanguage: [String: [String: LyricTranslation]] = [:]
    var transliterationsByLanguage: [String: [String: LyricTransliteration]] = [:]
    var preferredPronunciationLanguages: [String] = []
    /// The listener's explicit reading language (normalized tag), if any.
    var selectedPronunciationLanguage: String?
    /// Set when the chosen language exists only as a separate server track.
    var ignoresEmbeddedPronunciation = false

    func pronunciation(for key: String) -> LyricTransliteration? {
        guard !ignoresEmbeddedPronunciation else { return nil }
        // A preferred Latin layer may cover only some lines. Choose among the
        // languages that actually contain this line's key, not the whole song.
        let languages = transliterationsByLanguage.keys.filter { transliterationsByLanguage[$0]?[key] != nil }.sorted()
        if let selected = selectedPronunciationLanguage,
           let matched = languages.first(where: { LyricsLayerAligner.normalize($0) == selected }) {
            return transliterationsByLanguage[matched]?[key]
        }
        for preference in preferredPronunciationLanguages {
            let base = preference.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            let scripts: Set<String> = base == "ko" ? ["hang", "kore"] : base == "ja" ? ["hira", "kana", "jpan"] : []
            if let matched = languages.first(where: {
                let parts = $0.lowercased().split(separator: "-").map(String.init)
                return !Set(parts).isDisjoint(with: scripts) || (parts.first == base && !parts.contains("latn"))
            }) { return transliterationsByLanguage[matched]?[key] }
        }
        let preferred = languages.first { $0.lowercased().contains("latn") } ?? languages.first
        return preferred.flatMap { transliterationsByLanguage[$0]?[key] }
    }

    func pronunciation(for line: LyricLine) -> LyricTransliteration? {
        if let key = line.key, let supplied = pronunciation(for: key), !supplied.words.isEmpty { return supplied }
        guard line.words.contains(where: { !($0.ruby ?? "").isEmpty }) else { return nil }
        // Keep timed reading segments and the associated source role. Untimed words
        // use the source interval so surrounding lyric timing is preserved.
        return LyricTransliteration(words: line.words.flatMap { word in
            if !word.rubySegments.isEmpty {
                let leadingSpace = word.text.prefix(while: \.isWhitespace)
                let trailingSpace = word.text.reversed().prefix(while: \.isWhitespace).reversed()
                return word.rubySegments.enumerated().map { index, segment in
                    var text = segment.text
                    if index == 0, text.first?.isWhitespace == false { text = String(leadingSpace) + text }
                    if index == word.rubySegments.count - 1, text.last?.isWhitespace == false {
                        text += String(trailingSpace)
                    }
                    return LyricWord(text: text, begin: segment.begin, end: segment.end,
                        role: word.role, agentId: word.agentId)
                }
            }
            return [LyricWord(text: word.ruby.flatMap { $0.isEmpty ? nil : $0 } ?? word.text,
                begin: word.begin, end: word.end, role: word.role, agentId: word.agentId)]
        }, automaticallyCreated: false)
    }

    mutating func selectTranslation(preferredLanguages: [String]) {
        func normalized(_ identifier: String) -> String {
            identifier.replacingOccurrences(of: "_", with: "-").lowercased()
        }
        func matchingLanguage() -> String? {
            let available = translationsByLanguage.keys.sorted().map { key in
                let identifier = normalized(key)
                let language = Locale.Language(identifier: identifier)
                return (key, identifier, Locale.Language(identifier: language.maximalIdentifier))
            }
            var fallback: String?
            for language in preferredLanguages {
                let identifier = normalized(language)
                if let exact = available.first(where: { $0.1 == identifier }) { return exact.0 }
                let requested = Locale.Language(identifier: identifier)
                let expanded = Locale.Language(identifier: requested.maximalIdentifier)
                guard let code = requested.languageCode else { continue }
                let languageMatches = available.filter { $0.2.languageCode == code }
                if let equivalent = languageMatches.first(where: { $0.2 == expanded }) { return equivalent.0 }
                if let script = expanded.script, let scriptMatch = languageMatches.first(where: { $0.2.script == script }) {
                    return scriptMatch.0
                }
                if fallback == nil { fallback = languageMatches.first?.0 }
            }
            return fallback
        }
        if let match = matchingLanguage() {
            translationLanguage = match
            translations = translationsByLanguage[match] ?? [:]
        }
    }

    /// Flat lines in document order.
    var allLines: [LyricLine] {
        sections.flatMap(\.lines).sorted { $0.documentOrder < $1.documentOrder }
    }

    /// Main translation strings aligned with `allLines` order (empty where no translation exists).
    /// x-bg content is never merged into these strings.
    var translatedLines: [String] {
        guard !translations.isEmpty else { return [] }
        return allLines.map { line in
            guard let key = line.key, let translated = translations[key] else { return "" }
            return translated.main.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Background / chorus translation strings aligned with `allLines`.
    var backgroundTranslatedLines: [String] {
        guard !translations.isEmpty else { return [] }
        return allLines.map { line in
            guard let key = line.key, let translated = translations[key] else { return "" }
            return translated.background.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    var primaryAgentId: String? {
        let counts = allLines.reduce(into: [String: Int]()) { partial, line in
            guard let id = line.agentId, !line.isBackgroundOnly else { return }
            partial[id, default: 0] += 1
        }
        if let explicit = agents.values.first(where: { ($0.role ?? "").lowercased() == "main" })?.id,
           counts[explicit] != nil {
            return explicit
        }
        return counts.max { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            return lhs.key > rhs.key
        }?.key
    }
}

// MARK: - Timeline query

nonisolated enum LyricTimelineQuery {
    static func activeLines(in document: LyricDocument, at time: TimeInterval) -> [LyricLine] {
        document.allLines.filter { line in
            guard let begin = line.resolvedBegin else { return false }
            let end = line.resolvedEnd ?? begin
            return time >= begin && time < end
        }
    }

    static func activeWords(
        in line: LyricLine,
        at time: TimeInterval,
        role: LyricRole? = nil
    ) -> [LyricWord] {
        line.words.filter { word in
            if let role {
                switch (role, word.role) {
                case (.main, .main), (.main, .custom): break
                case (.background, .background): break
                case (.custom(let a), .custom(let b)) where a == b: break
                default: return false
                }
            }
            return time >= word.begin && time < word.end
        }
    }

    static func progress(for word: LyricWord, at time: TimeInterval) -> Double {
        guard time >= word.begin else { return 0 }
        guard time <= word.end else { return 1 }
        let span = max(word.end - word.begin, 0.001)
        return min(1, max(0, (time - word.begin) / span))
    }
}
