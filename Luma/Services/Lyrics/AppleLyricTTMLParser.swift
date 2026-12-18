// Luma - Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

nonisolated enum AppleLyricTTMLParser {
    enum ParseError: Error { case invalidXML, emptyDocument }

    static func parse(data: Data) throws -> LyricDocument {
        guard data.count <= 8 * 1024 * 1024 else { throw ParseError.invalidXML }
        let delegate = TTMLTreeParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw parser.parserError ?? ParseError.invalidXML }
        guard let root = delegate.root, root.name == "tt" else { throw ParseError.emptyDocument }
        return try TTMLDocumentDecoder().decode(root)
    }

    static func parse(string: String) throws -> LyricDocument {
        guard let data = string.data(using: .utf8) else { throw ParseError.invalidXML }
        return try parse(data: data)
    }
}

/// Mixed content order distinguishes adjacent syllables from explicit word spaces.
nonisolated private final class TTMLNode {
    enum Content { case text(String), node(TTMLNode) }
    let name: String
    let attributes: [String: String]
    var content: [Content] = []
    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }
    var children: [TTMLNode] { content.compactMap { if case .node(let node) = $0 { return node }; return nil } }
    var text: String {
        var result = ""
        appendText(to: &result)
        return result
    }

    private func appendText(to result: inout String) {
        for item in content {
            switch item {
            case .text(let value): result += value
            case .node(let node): node.appendText(to: &result)
            }
        }
    }

    func descendants(_ name: String) -> [TTMLNode] {
        var result: [TTMLNode] = []
        appendDescendants(named: name, to: &result)
        return result
    }

    private func appendDescendants(named name: String, to result: inout [TTMLNode]) {
        for case .node(let child) in content {
            if child.name == name { result.append(child) }
            child.appendDescendants(named: name, to: &result)
        }
    }
    func apple(_ name: String) -> String? {
        attributes["http://itunes.apple.com/lyric-ttml-extensions|\(name)"]
            ?? attributes["http://music.apple.com/lyric-ttml-internal|\(name)"] ?? attributes[name]
    }
    func metadata(_ name: String) -> String? { attributes["http://www.w3.org/ns/ttml#metadata|\(name)"] ?? attributes[name] }
    /// `ttp:` document parameters (`frameRate`, `tickRate`, …), which time expressions are read against.
    func parameter(_ name: String) -> String? { attributes["http://www.w3.org/ns/ttml#parameter|\(name)"] ?? attributes[name] }
    func xml(_ name: String) -> String? { attributes["http://www.w3.org/XML/1998/namespace|\(name)"] }
    var role: String? { metadata("role") }
    var ruby: String? { attributes["http://www.w3.org/ns/ttml#styling|ruby"] }
}

nonisolated private final class TTMLTreeParser: NSObject, XMLParserDelegate {
    private(set) var root: TTMLNode?
    private var stack: [TTMLNode] = []
    private var namespaces = ["xml": ["http://www.w3.org/XML/1998/namespace"]]
    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
        namespaces[prefix, default: []].append(namespaceURI)
    }
    func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) { _ = namespaces[prefix]?.popLast() }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        guard stack.count < 128 else { parser.abortParsing(); return }
        var resolved: [String: String] = [:]
        for (key, value) in attributes {
            let parts = key.split(separator: ":", maxSplits: 1)
            if parts.count == 2, let uri = namespaces[String(parts[0])]?.last {
                resolved["\(uri)|\(parts[1])"] = value
            } else { resolved[key] = value }
        }
        let node = TTMLNode(name: elementName, attributes: resolved)
        if let parent = stack.last { parent.content.append(.node(node)) } else { root = node }
        stack.append(node)
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) { _ = stack.popLast() }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let node = stack.last else { return }
        if case .text(let previous) = node.content.last {
            node.content[node.content.count - 1] = .text(previous + string)
        } else { node.content.append(.text(string)) }
    }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) { self.parser(parser, foundCharacters: text) }
    }
    func parser(_ parser: XMLParser, foundIgnorableWhitespace whitespaceString: String) {
        self.parser(parser, foundCharacters: whitespaceString)
    }
}

nonisolated private final class TTMLDocumentDecoder {
    private struct Range {
        var begin: Double? = nil
        var end: Double? = nil
    }
    private var order = 0
    private var sections: [LyricSection] = []
    private var translations: [String: [String: LyricTranslation]] = [:]
    private var transliterations: [String: [String: LyricTransliteration]] = [:]
    private var hasWordTiming = false
    private var songDuration: Double?
    private var hasPlaceholderContainerTiming = false
    private var timing = LyricTimingParameters()
    /// `xml:id` → `itunes:key` for lines that carry both. A `<text for>` may name either.
    private var keyAliases: [String: String] = [:]

    func decode(_ root: TTMLNode) throws -> LyricDocument {
        guard let body = root.children.first(where: { $0.name == "body" }) else { throw AppleLyricTTMLParser.ParseError.emptyDocument }
        // TTML2 §7.2.5–7.2.11: frame and tick metrics are document parameters on `<tt>`.
        timing = LyricTimingParameters(parameter: { root.parameter($0) })
        let declaredDuration = parseTime(body.attributes["dur"])
        // Some exports leave both the body duration and a div's end at zero while
        // supplying a positive, absolute timeline on the nested paragraphs.
        hasPlaceholderContainerTiming = declaredDuration == 0 && body.descendants("div").contains {
            parseTime($0.attributes["end"]) == 0 && (parseTime($0.attributes["begin"]) ?? 0) > 0
        }
        let duration = hasPlaceholderContainerTiming ? nil : declaredDuration
        songDuration = duration
        var agents: [String: LyricAgent] = [:]
        for node in root.descendants("agent") {
            guard let id = node.xml("id") ?? node.attributes["id"] else { continue }
            agents[id] = LyricAgent(id: id, name: node.children.first(where: { $0.name == "name" })?.text.trimmingCharacters(in: .whitespacesAndNewlines), type: node.attributes["type"], role: node.role)
        }
        readBody(body, inherited: Range(end: duration), part: nil, agent: nil, preserve: root.xml("space") == "preserve")
        let bodyLines = sections.flatMap(\.lines)
        guard !bodyLines.isEmpty else { throw AppleLyricTTMLParser.ParseError.emptyDocument }
        // A whitespace-only span is formatting, not a lyric. The parser must not turn a
        // blank document into a row of spaces (the renderer would show an empty line).
        guard bodyLines.contains(where: { line in
            line.words.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }) else { throw AppleLyricTTMLParser.ParseError.emptyDocument }
        // One index serves every translation element instead of rescanning all lines per
        // `<text for>`; the alias map covers provider documents that key lines by xml:id.
        var lineIndex: [String: LyricLine] = [:]
        for line in bodyLines {
            if let key = line.key { lineIndex[key] = line }
        }
        for (element, pronunciation) in [("translation", false), ("transliteration", true)] {
            for layer in root.descendants(element) {
                let language = layer.xml("lang") ?? "und"
                let automaticallyCreated = layer.apple("automaticallyCreated") == "true"
                for text in layer.children where text.name == "text" {
                    guard let referenced = text.attributes["for"] else { continue }
                    let owner = lineIndex[referenced] ?? keyAliases[referenced].flatMap { lineIndex[$0] }
                    // Store under the line's own key so translatedLines still aligns.
                    let key = owner?.key ?? referenced
                    let inherited = pronunciation ? Range(begin: owner?.begin, end: owner?.end) : Range()
                    let words = tokens(text, inherited: inherited, role: .main, agent: nil, preserve: false, localization: true)
                    if pronunciation {
                        // A human layer outranks a machine layer for the same key; apple
                        // ships both, and the automatic one can arrive later.
                        let existing = transliterations[language]?[key]
                        guard existing == nil || (!automaticallyCreated && existing?.automaticallyCreated == true)
                        else { continue }
                        transliterations[language, default: [:]][key] = LyricTransliteration(
                            words: words,
                            automaticallyCreated: automaticallyCreated
                        )
                    } else {
                        let existing = translations[language]?[key]
                        guard existing == nil || (!automaticallyCreated && existing?.automaticallyCreated == true)
                        else { continue }
                        translations[language, default: [:]][key] = translation(
                            words,
                            automaticallyCreated: automaticallyCreated
                        )
                    }
                }
            }
        }
        let metadata = root.descendants("iTunesMetadata").first
        let offset = root.descendants("audio").first?.attributes["lyricOffset"].flatMap(Double.init) ?? 0
        let timed = sections.flatMap(\.lines).contains { $0.begin != nil }
        let language = translations.keys.sorted().first
        return LyricDocument(
            language: root.xml("lang"), timing: hasWordTiming ? .word : (timed ? .line : .none),
            duration: duration, leadingSilence: parseTime(metadata?.attributes["leadingSilence"]) ?? 0,
            lyricOffset: offset.isFinite ? offset : 0, agents: agents,
            songwriters: root.descendants("songwriter").map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) },
            sections: sections, translationLanguage: language, translations: language.flatMap { translations[$0] } ?? [:],
            translationsByLanguage: translations, transliterationsByLanguage: transliterations
        )
    }

    private func parseTime(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        return LyricTime.parse(raw, timing: timing)
    }

    private func range(_ node: TTMLNode, inherited: Range) -> Range {
        let ownBegin = parseTime(node.attributes["begin"])
        let begin = ownBegin ?? inherited.begin
        var end = parseTime(node.attributes["end"])
        var dur = parseTime(node.attributes["dur"])
        if hasPlaceholderContainerTiming {
            if node.name == "body", dur == 0 { dur = nil }
            if node.name == "div", end == 0, let ownBegin, ownBegin > 0 { end = nil }
        }
        // TTML2 §12.2.2: with both `end` and `dur` the active interval is the lesser of the
        // `dur` value and `end − begin` (the SMIL 3.0 §5.4.3 rule TTML adopts). Taking `end`
        // alone, as before, kept a `<p>` on screen past its stated duration.
        let ownEnd: Double?
        switch (end, dur) {
        case let (declaredEnd?, declaredDur?):
            ownEnd = min(declaredEnd, (begin ?? 0) + declaredDur)
        case let (declaredEnd?, nil):
            ownEnd = declaredEnd
        case let (nil, declaredDur?):
            ownEnd = (begin ?? 0) + declaredDur
        case (nil, nil):
            ownEnd = nil
        }
        return Range(begin: [begin, inherited.begin].compactMap { $0 }.max(), end: [ownEnd, inherited.end].compactMap { $0 }.min())
    }

    private func readBody(_ node: TTMLNode, inherited: Range, part: String?, agent: String?, preserve: Bool) {
        let bounds = range(node, inherited: inherited)
        let part = node.apple("song-part") ?? node.apple("songPart") ?? part
        let agent = node.metadata("agent") ?? agent
        let preserve = node.xml("space").map { $0 == "preserve" } ?? preserve
        let initialSectionCount = sections.count
        var lines: [LyricLine] = []
        func flush() {
            guard !lines.isEmpty else { return }
            sections.append(LyricSection(begin: bounds.begin, end: bounds.end, songPart: part, lines: lines))
            lines = []
        }
        for child in node.children {
            if child.name == "div" {
                flush()
                readBody(child, inherited: bounds, part: part, agent: agent, preserve: preserve)
            } else if child.name == "p" {
                // Server excerpts can retain stale div bounds. Explicit p clocks remain
                // authoritative; timed spans are still constrained to their owning p.
                let parentRange = Range(
                    begin: child.attributes["begin"] == nil ? bounds.begin : nil,
                    end: child.attributes["end"] == nil && child.attributes["dur"] == nil ? bounds.end : songDuration
                )
                let lineRange = range(child, inherited: parentRange)
                if let begin = lineRange.begin, let end = lineRange.end, end <= begin { continue }
                let key: String? = child.apple("key") ?? child.xml("id") ?? "__luma_line_\(order)"
                if let explicitKey = child.apple("key"), let xmlKey = child.xml("id"), explicitKey != xmlKey {
                    // Both identifiers name this line; a `<text for>` may use either.
                    keyAliases[xmlKey] = explicitKey
                }
                let lineAgent = child.metadata("agent") ?? agent
                let words = tokens(child, inherited: lineRange, role: LyricRole.map(child.role), agent: lineAgent, preserve: preserve, localization: false)
                guard !words.isEmpty else { continue }
                let begin = lineRange.begin ?? (child.descendants("span").contains { $0.attributes["begin"] != nil } ? words.map(\.begin).min() : nil)
                lines.append(LyricLine(begin: begin, end: begin == nil ? nil : lineRange.end ?? words.map(\.end).max(), key: key, agentId: lineAgent, words: words, documentOrder: order, sourceLineIndex: nil, preservesSourceSpacing: true, preservesSourceTiming: true))
                order += 1
                if let key {
                    readInlinePronunciation(child, key: key, inherited: parentRange, role: .main, agent: lineAgent, language: nil)
                    for inline in child.descendants("span") where inline.role == "x-translation" {
                        let language = inline.xml("lang") ?? "und"
                        let values = tokens(inline, inherited: lineRange, role: .main, agent: lineAgent, preserve: false, localization: true)
                        // Inline translations are human-authored; they replace a machine
                        // layer but never a previously accepted human one.
                        let existing = translations[language]?[key]
                        guard existing == nil || existing?.automaticallyCreated == true else { continue }
                        translations[language, default: [:]][key] = translation(values)
                    }
                }
            }
        }
        flush()
        if sections.count == initialSectionCount, node.name == "div", part != nil {
            sections.append(LyricSection(begin: bounds.begin, end: bounds.end, songPart: part, lines: []))
        }
    }

    private func readInlinePronunciation(_ node: TTMLNode, key: String, inherited: Range,
                                         role: LyricRole, agent: String?, language: String?) {
        let role = role.isBackground || node.role == "x-bg" ? .background : role
        let agent = node.metadata("agent") ?? agent
        let language = node.xml("lang") ?? language
        if node.role == "x-roman" {
            let words = tokens(node, inherited: inherited, role: role, agent: agent, preserve: false, localization: true)
            guard !words.isEmpty else { return }
            let keyLanguage = language ?? "und"
            let previous = transliterations[keyLanguage]?[key]?.words ?? []
            transliterations[keyLanguage, default: [:]][key] = LyricTransliteration(
                words: previous + words, automaticallyCreated: false
            )
        } else if node.role != "x-translation" {
            let bounds = range(node, inherited: inherited)
            for child in node.children {
                readInlinePronunciation(child, key: key, inherited: bounds, role: role, agent: agent, language: language)
            }
        }
    }

    private func tokens(_ node: TTMLNode, inherited: Range, role: LyricRole, agent: String?, preserve: Bool, localization: Bool) -> [LyricWord] {
        if !localization, ["x-translation", "x-roman"].contains(node.role ?? "") { return [] }
        if ["text", "textContainer", "delimiter"].contains(node.ruby ?? "") { return [] }
        let bounds = range(node, inherited: inherited)
        if let begin = bounds.begin, let end = bounds.end, end <= begin {
            // Some word-timed sources encode delimiters as zero-duration spans.
            // They have no sung interval, but still separate the surrounding words.
            let raw = node.text
            if !raw.isEmpty, raw.allSatisfy(\.isWhitespace),
               !raw.contains(where: \.isNewline) {
                return [LyricWord(text: preserve ? raw : " ", begin: begin, end: begin, role: role, agentId: agent)]
            }
            return []
        }
        let role = role.isBackground ? role : (node.role == "x-bg" ? .background : role)
        let agent = node.metadata("agent") ?? agent
        let preserve = node.xml("space").map { $0 == "preserve" } ?? preserve
        var words: [LyricWord] = []
        for item in node.content {
            switch item {
            case .text(let raw):
                let text = preserve || !raw.utf8.contains(where: { $0 <= 0x20 || $0 >= 0x80 })
                    ? raw : Self.collapsingWhitespace(in: raw)
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if words.isEmpty, node.name == "span", !raw.contains(where: \.isNewline) {
                        words.append(LyricWord(text: text, begin: bounds.begin ?? 0, end: bounds.end ?? 0, role: role, agentId: agent))
                    }
                    let isPreservedFormattingWhitespace = preserve && raw.contains(where: \.isNewline)
                    if !isPreservedFormattingWhitespace,
                       !words.isEmpty,
                       words[words.count - 1].role == role,
                       !words[words.count - 1].text.hasSuffix(" ") {
                        let last = words.removeLast()
                        words.append(LyricWord(text: last.text + (preserve ? text : " "),
                            begin: last.begin, end: last.end, role: last.role, agentId: last.agentId,
                            ruby: last.ruby, rubySegments: last.rubySegments))
                    }
                } else {
                    words.append(LyricWord(text: text, begin: bounds.begin ?? 0, end: bounds.end ?? bounds.begin ?? 0, role: role, agentId: agent))
                }
            case .node(let child):
                if child.name == "br" {
                    words.append(LyricWord(text: "\n", begin: bounds.begin ?? 0, end: bounds.end ?? 0, role: role, agentId: agent))
                } else {
                    words.append(contentsOf: tokens(child, inherited: bounds, role: role, agent: agent, preserve: preserve, localization: localization))
                }
            }
        }
        if !localization, node.name == "span", node.attributes["begin"] != nil, !words.isEmpty { hasWordTiming = true }
        if node.ruby == "container" {
            let segments = rubySegments(in: node, bounds: bounds)
            let bases = words.indices.filter { !words[$0].text.allSatisfy(\.isWhitespace) }
            // Explicit base/text groups can share the paragraph clock. In a one-to-one
            // grouping their position identifies the base even when every interval overlaps.
            let explicitBases = node.children.flatMap { child in
                child.ruby == "baseContainer" ? child.children.filter { $0.ruby == "base" }
                    : child.ruby == "base" ? [child] : []
            }
            let pairsByOrder = bases.count == segments.count && bases.count == explicitBases.count
                && zip(bases, explicitBases).allSatisfy { index, base in
                    words[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
                        == base.text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            for (index, segment) in segments.enumerated() {
                let owner = pairsByOrder ? bases[index] : bases.first {
                    words[$0].end > segment.begin && words[$0].begin < segment.end
                } ?? bases.first
                guard let owner else { continue }
                words[owner].rubySegments.append(segment)
                words[owner].ruby = (words[owner].ruby ?? "") + segment.text
            }
        }
        return words
    }

    private static func collapsingWhitespace(in text: String) -> String {
        var isInWhitespace = false
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                if !isInWhitespace { result.append(" ") }
                isInWhitespace = true
            } else {
                result.append(scalar)
                isInWhitespace = false
            }
        }
        return String(result)
    }

    private func rubySegments(in node: TTMLNode, bounds: Range) -> [LyricWord.RubySegment] {
        var segments: [LyricWord.RubySegment] = []
        for child in node.children where child.ruby != "delimiter" && child.ruby != "container" {
            let window = range(child, inherited: bounds)
            if child.ruby == "text" {
                let text = child.text
                let begin = window.begin ?? bounds.begin ?? 0
                let end = window.end ?? bounds.end ?? begin
                if !text.isEmpty, end >= begin {
                    segments.append(.init(text: text, begin: begin, end: end))
                }
            } else {
                segments.append(contentsOf: rubySegments(in: child, bounds: window))
            }
        }
        return segments
    }

    private func translation(
        _ words: [LyricWord],
        automaticallyCreated: Bool = false
    ) -> LyricTranslation {
        let background = words.filter(\.role.isBackground)
        let timed = background.filter { $0.end > $0.begin }
        return LyricTranslation(
            main: words.filter { !$0.role.isBackground }.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines),
            background: background.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines),
            backgroundBegin: timed.map(\.begin).min(),
            backgroundEnd: timed.map(\.end).max(),
            automaticallyCreated: automaticallyCreated
        )
    }
}
