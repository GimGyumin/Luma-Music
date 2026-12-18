// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

/// Regression tests for the display-row ↔ translation mapping.
///
/// `LyricDisplayRow.sourceLineIndex` indexes the source document's lines. TTML
/// duet/backing sources and karaoke JSON can produce several display rows for one
/// source line, and a TTML document has its own line order, so a client
/// translation must be indexed by display row instead.
@Suite("LyricTranslationRowMap")
struct LyricTranslationRowMapTests {
    private func lead(_ text: String, sourceLineIndex: Int) -> LyricDisplayRow {
        LyricDisplayRow(
            sourceLineIndex: sourceLineIndex,
            text: text,
            startMs: 0,
            endMs: 1000,
            cueLine: nil,
            isSecondaryAgent: false,
            speakerSide: .leading
        )
    }

    /// A background-only line: no main words, so `text` is empty on the display row.
    private func backgroundOnly(_ text: String, sourceLineIndex: Int) -> LyricDisplayRow {
        LyricDisplayRow(
            sourceLineIndex: sourceLineIndex,
            text: "",
            startMs: 0,
            endMs: 1000,
            cueLine: nil,
            isSecondaryAgent: true,
            speakerSide: .leading,
            words: [LyricDisplayWord(text: text, startMs: 0, endMs: 1000, role: .background)]
        )
    }

    @Test func mapsTranslationsByDisplayRowNotBySourceLine() {
        // Two duet rows share source line 0 — the shape produced when one parent
        // line splits into multiple singers.
        let rows = [lead("first voice", sourceLineIndex: 0), lead("second voice", sourceLineIndex: 0)]

        let translated = LyricTranslationRowMap.translations(from: ["첫 목소리", "둘째 목소리"], for: rows)
        #expect(translated == ["첫 목소리", "둘째 목소리"])
        // Indexing by sourceLineIndex would have returned the first translation twice.
        #expect(translated[1] != translated[0])
    }

    @Test func backgroundOnlyRowKeepsChorusTextInTheSourceLines() {
        let rows = [lead("chorus line", sourceLineIndex: 0), backgroundOnly("(echo)", sourceLineIndex: 1)]

        let sources = LyricTranslationRowMap.sourceLines(for: rows)
        #expect(sources == ["chorus line", "echo"])
        // Secondary rows never render a translation, but they still occupy a row so
        // the stored `originalText` (and therefore the cache fingerprint) matches.
        #expect(LyricTranslationRowMap.translations(from: ["후렴", "메아리"], for: rows) == ["후렴", ""])
    }

    @Test func requestLinesSkipSecondaryRowsAndTargetLanguageText() {
        let rows = [
            lead("translate me", sourceLineIndex: 0),
            lead("이미 한국어", sourceLineIndex: 1),
            backgroundOnly("(echo)", sourceLineIndex: 2),
            lead("123", sourceLineIndex: 3),
        ]
        #expect(
            LyricTranslationRowMap.requestLines(for: rows, targetCode: "ko")
                == ["translate me", "", "", ""]
        )
    }

    @Test func shortProviderResponseLeavesTrailingRowsUntranslated() {
        let rows = [lead("one", sourceLineIndex: 0), lead("two", sourceLineIndex: 1)]
        #expect(LyricTranslationRowMap.translations(from: ["하나"], for: rows) == ["하나", ""])
    }

    @Test func ttmlBackgroundRowIsOneDisplayRow() throws {
        let ttml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
            xmlns:ttm="http://www.w3.org/ns/ttml#metadata" itunes:timing="Word" xml:lang="en">
          <body>
            <div>
              <p begin="1.0" end="3.0" ttm:agent="v1">
                <span begin="1.0" end="2.0">lead line</span>
                <span ttm:role="x-bg">
                  <span begin="2.0" end="3.0">(echo)</span>
                </span>
              </p>
              <p begin="4.0" end="6.0" ttm:agent="v1">
                <span begin="4.0" end="6.0">next line</span>
              </p>
            </div>
          </body>
        </tt>
        """
        let document = try AppleLyricTTMLParser.parse(string: ttml)
        let rows = LyricDisplayBuilder.rows(from: document)
        #expect(rows.count == 2)

        let sources = LyricTranslationRowMap.sourceLines(for: rows)
        let translations = LyricTranslationRowMap.translations(from: ["첫 줄", "다음 줄"], for: rows)
        #expect(translations.count == sources.count)
        #expect(translations == ["첫 줄", "다음 줄"])
    }
}
