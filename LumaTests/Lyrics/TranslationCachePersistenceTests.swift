// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Translation cache persistence")
@MainActor
struct TranslationCachePersistenceTests {
    @Test func translationSurvivesNewCacheInstanceForBothProviders() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let rows = [
            TranslatedLyric(time: 1, originalText: "Hello", translatedText: "안녕", isBlank: false),
            TranslatedLyric(time: 2, originalText: "(Oh)", translatedText: "", isBlank: false)
        ]
        let songID = String(repeating: "한글-song/", count: 100)
        for provider in [TranslationProvider.apple, .openAI] {
            TranslationCache(directory: directory).set(rows, songID: songID, sourceLang: "en", targetLang: "ko", provider: provider)
            let cache = TranslationCache(directory: directory)
            let restored = cache.get(songID: songID, sourceLang: "en", targetLang: "ko", provider: provider, originalLines: rows.map(\.originalText))
            #expect(restored == rows)
            #expect(cache.get(songID: songID, sourceLang: "en", targetLang: "ko", provider: provider, originalLines: ["Changed"]) == nil)
            #expect(cache.get(songID: songID, sourceLang: "en", targetLang: "ja", provider: provider, originalLines: rows.map(\.originalText)) == nil)
        }
    }
}
