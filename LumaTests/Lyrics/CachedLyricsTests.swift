// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
import SwiftSonic
@testable import Luma

@Suite("CachedLyrics")
struct CachedLyricsTests {

    /// A throwaway SwiftData store that only knows about `CachedLyrics`.
    private func makeInMemoryContext() throws -> ModelContext {
        let inMemory = ModelConfiguration(isStoredInMemoryOnly: true)
        let store = try ModelContainer(for: Schema([CachedLyrics.self]), configurations: inMemory)
        return ModelContext(store)
    }

    @Test func insertAndFetchByCompositeKey() throws {
        let context = try makeInMemoryContext()
        let owningServer = UUID()
        let trackId = "song-abc"

        let row = CachedLyrics(songId: trackId, serverId: owningServer, jsonPayload: Data("{}".utf8))
        context.insert(row)
        try context.save()

        // The unique key is "<server uuid>:<song id>".
        let lookupKey = owningServer.uuidString + ":" + trackId
        let matches = try context.fetch(
            FetchDescriptor<CachedLyrics>(predicate: #Predicate { entry in entry.compositeKey == lookupKey })
        )
        #expect(matches.count == 1)
        let match = matches.first
        #expect(match?.songId == trackId)
        #expect(match?.serverId == owningServer)
    }

    @Test func lyricsListRoundTrip() throws {
        let timedEnglish = StructuredLyrics(
            lang: "en",
            synced: true,
            line: [
                Line(value: "Hello world", start: 1000),
                Line(value: "Goodbye", start: 5000)
            ],
            displayArtist: "Test Artist",
            displayTitle: "Test Song",
            offset: 100
        )
        let untimedFrench = StructuredLyrics(lang: "fr", synced: false, line: [Line(value: "Bonjour")])
        let payload = LyricsList(structuredLyrics: [timedEnglish, untimedFrench])

        let encoded = try JSONEncoder().encode(payload)
        let restored = try JSONDecoder().decode(LyricsList.self, from: encoded)
        #expect(restored == payload)
    }
}
