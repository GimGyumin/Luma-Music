// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Translation is stored per *display row*, never per source line.
///
/// A TTML document or a duet/backing-vocal JSON payload can produce more display
/// rows than `StructuredLyrics.line` entries (one source line can split into a
/// lead row plus secondary-agent rows), and a TTML-backed document has its own
/// line order. `LyricDisplayRow.sourceLineIndex` therefore cannot index a
/// translation request or a translation result array. Every client translation
/// path indexes by display row, and the same canonical text is used for the
/// request, the stored `TranslatedLyric.originalText`, and the cache fingerprint.
nonisolated enum LyricTranslationRowMap {
    /// Text that identifies a display row for translation and cache purposes.
    /// Background-only secondary rows carry no main text, so their chorus text is
    /// used — this matches the text the seed pass stores in `originalText`.
    static func sourceLines(for rows: [LyricDisplayRow]) -> [String] {
        rows.map { row in
            if row.isSecondaryAgent,
               row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !row.backgroundWords.isEmpty {
                return LyricKaraokeText.chorusText(from: row.backgroundWords)
            }
            return row.text
        }
    }

    /// One request entry per display row. Rows already in the target language, and
    /// secondary-agent rows (their translation layer is never rendered), are blank
    /// so the provider returns a placeholder line instead of duplicated text.
    static func requestLines(for rows: [LyricDisplayRow], targetCode: String) -> [String] {
        zip(rows, sourceLines(for: rows)).map { row, text in
            guard !row.isSecondaryAgent,
                  LyricsLanguage.shouldTranslateRow(text, targetCode: targetCode) else { return "" }
            return text
        }
    }

    /// Maps the provider's per-row response back onto display rows.
    static func translations(from translated: [String], for rows: [LyricDisplayRow]) -> [String] {
        rows.indices.map { index in
            guard !rows[index].isSecondaryAgent, index < translated.count else { return "" }
            return translated[index]
        }
    }
}
