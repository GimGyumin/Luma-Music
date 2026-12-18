// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Synchronization
import Testing
@testable import Luma

@Suite("Artwork palette cache")
struct ArtworkPaletteCacheTests {
    @Test func palettePersistenceObserversCanReadAndUpdateTheCache() async throws {
        let cacheRef = Mutex<ArtworkPaletteCache?>(nil)
        let observerReadSucceeded = Mutex(false)
        let writes = Mutex<[[String: Data]]>([])
        let palette = Self.palette(0x123456)
        let changed = Self.palette(0x654321)
        let cache = ArtworkPaletteCache(load: { [:] }, persist: { snapshot in
            writes.withLock { $0.append(snapshot) }
            // Model an observer waiting for another thread (e.g. SwiftUI) to
            // read the cache before UserDefaults.set returns. Bound the wait so
            // a lock regression reports a failure instead of hanging the suite.
            if writes.withLock({ $0.count }) == 1 {
                let readFinished = DispatchSemaphore(value: 0)
                DispatchQueue.global().async {
                    let cache = cacheRef.withLock { $0 }
                    observerReadSucceeded.withLock { $0 = cache?.palette(for: "cover") == palette }
                    cache?.store(changed, for: "cover")
                    readFinished.signal()
                }
                #expect(readFinished.wait(timeout: .now() + 2) == .success)
            }
        })
        cacheRef.withLock { $0 = cache }
        defer { cacheRef.withLock { $0 = nil } }
        cache.store(palette, for: "cover")
        await cache.flush()
        #expect(observerReadSucceeded.withLock { $0 })
        await cache.flush()
        let snapshots = writes.withLock { $0 }
        #expect(snapshots.count == 2)
        let data = try #require(snapshots.last?["cover"])
        #expect(try JSONDecoder().decode(ColorCache.CachedPalette.self, from: data) == changed)
        // A clean flush and storing the same palette cause no additional writes.
        cache.store(changed, for: "cover")
        await cache.flush()
        #expect(writes.withLock { $0.count } == 2)
    }

    @Test func coldHydrationDoesNotHoldTheCacheLockOrUndoAClear() throws {
        let cacheRef = Mutex<ArtworkPaletteCache?>(nil)
        let data = try JSONEncoder().encode(Self.palette(0x123456))
        let cache = ArtworkPaletteCache(load: {
            let readFinished = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                cacheRef.withLock { $0 }?.clear()
                readFinished.signal()
            }
            #expect(readFinished.wait(timeout: .now() + 2) == .success)
            return ["old": data]
        }, persist: { _ in })
        cacheRef.withLock { $0 = cache }
        defer { cacheRef.withLock { $0 = nil } }
        #expect(cache.palette(for: "old") == nil)
    }

    @Test func hydrationAndClearPreserveTheStoredFormatAndCoalesceWrites() async throws {
        let writes = Mutex<[[String: Data]]>([])
        let palette = Self.palette(0x123456)
        let data = try JSONEncoder().encode(palette)
        let cache = ArtworkPaletteCache(load: { ["cover": data] }, persist: { snapshot in
            writes.withLock { $0.append(snapshot) }
        })
        cache.store(palette, for: "cover")
        #expect(cache.palette(for: "cover") == palette)
        await cache.flush()
        #expect(writes.withLock { $0.isEmpty })
        for index in 0..<100 { cache.store(palette, for: "cover-\(index)") }
        cache.clear()
        await cache.flush()
        // A delayed snapshot runs the same step as flush, so a second flush proves nothing is left to write.
        await cache.flush()
        #expect(writes.withLock { $0.count } == 1)
        #expect(writes.withLock { $0.last?.isEmpty } == true)
        #expect(cache.palette(for: "cover") == nil)
    }

    private static func palette(_ background: Int) -> ColorCache.CachedPalette {
        .init(packedBackground: background, packedText1: 0xffffff,
              packedText2: 0xdddddd, packedText3: 0xbbbbbb, packedText4: 0x999999)
    }
}
