// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - normalizeArtistName

/// Artist names are folded into a comparison key: trimmed, lowercased and
/// stripped of diacritics. Each case below feeds a raw name in and checks the key.
@Suite("LibraryService — normalizeArtistName")
struct LibraryServiceNormalizationTests {

    private func key(for rawName: String) -> String {
        LibraryService.normalizeArtistName(rawName)
    }

    @Test("strips leading and trailing whitespace")
    func stripsWhitespace() {
        #expect(key(for: "  Beatles  ") == "beatles")
    }

    @Test("lowercases ASCII")
    func lowercases() {
        #expect(key(for: "JAY-Z") == "jay-z")
    }

    @Test("folds diacritics", arguments: [
        ("Stromaë", "stromae"),
        ("Sigur Rós", "sigur ros"),
    ])
    func foldsDiacritics(_ rawName: String, _ folded: String) {
        #expect(key(for: rawName) == folded)
    }

    @Test("combines lowercasing, diacritics folding and trimming", arguments: [
        (" Sigur Rós ", "sigur ros"),
        ("  Björk  ", "bjork"),
    ])
    func combined(_ rawName: String, _ folded: String) {
        #expect(key(for: rawName) == folded)
    }

    @Test("already-normalized string is unchanged")
    func idempotent() {
        let alreadyFolded = "the beatles"
        #expect(key(for: alreadyFolded) == alreadyFolded)
    }
}
