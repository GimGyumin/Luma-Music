// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
// Independent implementation from docs/clean-room/LYRIC_MOTION_SPEC.md.

import Foundation

/// Splits timed words into animatable atoms and groups them into words.
nonisolated enum LyricTokenizer {

    nonisolated struct TimedWord: Equatable, Sendable {
        let text: String
        let start: Double
        let end: Double

        init(text: String, start: Double, end: Double) {
            self.text = text
            self.start = start
            self.end = end
        }
    }

    /// One animatable atom. `word` is the atom's own text and time range.
    nonisolated struct Token: Equatable, Sendable {
        let word: TimedWord
        let group: Int
        var groupStart: Double
        var groupEnd: Double
        var emphasized = false
        var isLastWord = false
    }

    private nonisolated enum AtomKind: Equatable, Sendable {
        case whitespace
        case cjk
        case other
    }

    private nonisolated struct Atom: Equatable, Sendable {
        let word: TimedWord
        let kind: AtomKind
    }

    static func tokenize(_ words: [TimedWord]) -> [Token] {
        var atoms: [Atom] = []
        for word in words {
            appendAtoms(of: word, to: &atoms)
        }
        guard !atoms.isEmpty else { return [] }

        // Whitespace and CJK atoms stand alone; runs of other atoms form one group.
        var groups: [Range<Int>] = []
        var openStart: Int?
        for (index, atom) in atoms.enumerated() {
            switch atom.kind {
            case .other:
                if openStart == nil { openStart = index }
            case .whitespace, .cjk:
                if let start = openStart {
                    groups.append(start..<index)
                    openStart = nil
                }
                groups.append(index..<(index + 1))
            }
        }
        if let start = openStart { groups.append(start..<atoms.count) }

        let lastWordGroup = groups.lastIndex { range in
            atoms[range].contains { !$0.word.text.allSatisfy(\.isWhitespace) }
        }

        var tokens: [Token] = []
        tokens.reserveCapacity(atoms.count)
        for (groupIndex, range) in groups.enumerated() {
            let members = atoms[range]
            let groupStart = members.map(\.word.start).min() ?? 0
            let groupEnd = members.map(\.word.end).max() ?? 0
            let isCJKGroup = members.count == 1 && members.first?.kind == .cjk

            var emphasized = members.contains {
                LyricGlyphMotion.qualifiesForEmphasis(text: $0.word.text, duration: $0.word.end - $0.word.start)
            }
            if !emphasized, !isCJKGroup {
                let text = members.map(\.word.text).joined()
                emphasized = LyricGlyphMotion.qualifiesForEmphasis(text: text, duration: groupEnd - groupStart)
            }

            for atom in members {
                tokens.append(Token(
                    word: atom.word,
                    group: groupIndex,
                    groupStart: groupStart,
                    groupEnd: groupEnd,
                    emphasized: emphasized,
                    isLastWord: groupIndex == lastWordGroup
                ))
            }
        }
        return tokens
    }

    /// Splits one word into whitespace and non-whitespace runs, spreading its time
    /// evenly over its non-whitespace characters.
    private static func appendAtoms(of word: TimedWord, to atoms: inout [Atom]) {
        let characters = Array(word.text)
        let visibleCount = characters.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) }
        let perCharacter = visibleCount > 0 ? (word.end - word.start) / Double(visibleCount) : 0

        func time(at offset: Int) -> Double {
            offset >= visibleCount && visibleCount > 0
                ? word.end
                : word.start + Double(offset) * perCharacter
        }

        var consumed = 0
        var index = 0
        while index < characters.count {
            let isSpace = characters[index].isWhitespace
            var runEnd = index
            while runEnd < characters.count, characters[runEnd].isWhitespace == isSpace {
                runEnd += 1
            }
            let run = characters[index..<runEnd]
            let runText = String(run)

            if isSpace {
                let at = time(at: consumed)
                atoms.append(Atom(word: TimedWord(text: runText, start: at, end: at), kind: .whitespace))
            } else if LyricGlyphMotion.containsCJK(runText) {
                for (offset, character) in run.enumerated() {
                    let text = String(character)
                    atoms.append(Atom(
                        word: TimedWord(
                            text: text,
                            start: time(at: consumed + offset),
                            end: time(at: consumed + offset + 1)
                        ),
                        kind: LyricGlyphMotion.containsCJK(text) ? .cjk : .other
                    ))
                }
                consumed += run.count
            } else {
                atoms.append(Atom(
                    word: TimedWord(text: runText, start: time(at: consumed), end: time(at: consumed + run.count)),
                    kind: .other
                ))
                consumed += run.count
            }
            index = runEnd
        }
    }
}
