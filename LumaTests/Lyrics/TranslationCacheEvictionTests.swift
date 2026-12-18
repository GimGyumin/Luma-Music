// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Testing
@testable import Luma

/// The translation store lives in Application Support (it must survive system cache
/// purges), so it has to bound itself: expired entries first, then the oldest above cap.
@Suite("TranslationCache eviction")
struct TranslationCacheEvictionTests {
    private func makeDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-translation-cache-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func rows(_ text: String) -> [TranslatedLyric] {
        [TranslatedLyric(
            time: 0,
            originalText: text,
            translatedText: "번역 \(text)",
            isBlank: false,
            translationSource: .openAI
        )]
    }

    private func storedFileCount(in directory: URL) -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.count ?? 0
    }

    @Test func keepsTheNewestEntriesWhenOverCapacity() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let cache = TranslationCache(directory: directory, maximumStoredEntries: 3)
        for index in 0..<6 {
            cache.set(rows("line \(index)"), songID: "song-\(index)", sourceLang: "en", targetLang: "ko", provider: .openAI)
        }

        #expect(storedFileCount(in: directory) == 3)
        // The most recent write must still be readable.
        #expect(cache.get(songID: "song-5", sourceLang: "en", targetLang: "ko", provider: .openAI,
                           originalLines: ["line 5"]) != nil)
    }

    @Test func expiredEntriesAreRemovedOnOpen() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        // Age pruning is disabled for this instance so the file stays put.
        let writer = TranslationCache(directory: directory, maximumStoredAge: 0)
        writer.set(rows("old line"), songID: "old", sourceLang: "en", targetLang: "ko", provider: .openAI)
        let file = try #require(try FileManager.default.contentsOfDirectory(atPath: directory.path).first)
        #expect(storedFileCount(in: directory) == 1)

        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3_600)],
            ofItemAtPath: directory.appendingPathComponent(file).path
        )

        // Opening the store with a one-minute maximum age drops the stale entry.
        _ = TranslationCache(directory: directory, maximumStoredAge: 60)
        #expect(storedFileCount(in: directory) == 0)
    }
}
