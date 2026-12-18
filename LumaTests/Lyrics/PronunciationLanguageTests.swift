// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import Testing
import SwiftSonic
@testable import Luma

@Suite("Pronunciation language")
struct PronunciationLanguageTests {
    private func list() throws -> (LyricsList, StructuredLyrics) {
        let json = """
        {"structuredLyrics":[
          {"lang":"ja","synced":true,"kind":"main","line":[{"start":0,"value":"夜"}]},
          {"lang":"ja-Latn","synced":true,"kind":"pronunciation","line":[{"start":0,"value":"yoru"}]},
          {"lang":"ko","synced":true,"kind":"pronunciation","line":[{"start":0,"value":"요루"}]}
        ]}
        """
        let list = try JSONDecoder().decode(LyricsList.self, from: Data(json.utf8))
        return (list, try #require(list.structuredLyrics.first))
    }

    @Test func theListenersLanguageThenALatinReading() throws {
        let (list, main) = try list()
        func pick(_ preferred: [String], selected: String? = nil) -> String? {
            LyricsLayerAligner.pronunciation(for: main, in: list, selected: selected, preferred: preferred)?.lang
        }
        #expect(pick(["ko-KR"]) == "ko")
        #expect(pick(["en-US"]) == "ja-Latn")
        #expect(pick(["ko-KR"], selected: "ja-latn") == "ja-Latn")
        // A stored choice the song does not have falls back to the normal order.
        #expect(pick(["ko-KR"], selected: "zh-latn") == "ko")
        #expect(LyricsLayerAligner.pronunciationTracks(in: list).count == 2)
    }
}
