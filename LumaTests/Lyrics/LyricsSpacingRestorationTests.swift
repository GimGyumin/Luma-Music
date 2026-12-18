// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Lyrics spacing restoration")
@MainActor
struct LyricsSpacingRestorationTests {
    @Test func koreanAndEnglishSyllablesFollowSourceSpaces() {
        let tokens = ["너 ", "와 ", "나 ", "heart", "break", "er", " tonight"]
        let line = LyricLine(begin: 0, end: 7, key: nil, agentId: nil,
                             words: tokens.enumerated().map {
                                 LyricWord(text: $0.element, begin: Double($0.offset), end: Double($0.offset + 1), role: .main)
                             }, documentOrder: 0, sourceLineIndex: 0)
        let restored = StructuredLyricsAdapter.restoringSpacing(in: line, source: "너와 나 heartbreaker tonight")
        #expect(restored.displayText == "너와 나 heartbreaker tonight")
        #expect(restored.words.map(\.text).joined() == "너와 나 heartbreaker tonight")
        #expect(restored.words.map(\.begin) == line.words.map(\.begin))
        #expect(restored.preservesSourceSpacing)
    }

    @Test func doesNotRewriteDifferentCueText() {
        let line = LyricLine(begin: 0, end: 1, key: nil, agentId: nil,
                             words: [LyricWord(text: "다른 가사", begin: 0, end: 1, role: .main)],
                             documentOrder: 0, sourceLineIndex: 0)
        #expect(StructuredLyricsAdapter.restoringSpacing(in: line, source: "원래 가사") == line)
    }
}
