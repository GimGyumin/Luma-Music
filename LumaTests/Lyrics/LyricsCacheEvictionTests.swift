// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import Testing
@testable import Luma

@Suite("Cached lyrics eviction")
struct LyricsCacheEvictionTests {
    @Test func oldestRowsAreDroppedAtTheCap() throws {
        let container = try ModelContainer(
            for: Schema([CachedLyrics.self]),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let sid = UUID()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for index in 0..<5 {
            let row = CachedLyrics(songId: "song-\(index)", serverId: sid,
                                   jsonPayload: Data("payload-\(index)".utf8))
            row.fetchedAt = base.addingTimeInterval(Double(index))
            context.insert(row)
        }
        try context.save()

        LyricsService.pruneLyricsCache(in: container, maxEntries: 3)

        let remaining = try ModelContext(container).fetch(FetchDescriptor<CachedLyrics>())
        #expect(remaining.count == 3)
        #expect(!remaining.contains { $0.songId == "song-0" })
        #expect(!remaining.contains { $0.songId == "song-1" })
        #expect(remaining.contains { $0.songId == "song-4" })
    }

    @Test func underTheCapNothingIsDeleted() throws {
        let container = try ModelContainer(
            for: Schema([CachedLyrics.self]),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let sid = UUID()
        for index in 0..<3 {
            context.insert(CachedLyrics(songId: "song-\(index)", serverId: sid,
                                        jsonPayload: Data("payload".utf8)))
        }
        try context.save()
        LyricsService.pruneLyricsCache(in: container, maxEntries: 10)
        let count = try ModelContext(container).fetchCount(FetchDescriptor<CachedLyrics>())
        #expect(count == 3)
    }
}
