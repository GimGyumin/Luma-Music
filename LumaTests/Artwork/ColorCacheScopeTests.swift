// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftUI
import Testing
@testable import Luma

@Suite("Account-scoped colour cache")
@MainActor
struct ColorCacheScopeTests {
    private func palette(_ packed: Int) -> ArtworkPalette {
        ArtworkPalette(
            background: Color(red: Double((packed >> 16) & 0xFF) / 255,
                              green: Double((packed >> 8) & 0xFF) / 255,
                              blue: Double(packed & 0xFF) / 255),
            text1: .white, text2: .white, text3: .white, text4: .white,
            packedBackground: packed
        )
    }

    @Test func paletteKeysDoNotCollideAcrossAccounts() {
        let id = "scope-cover-\(UUID())"
        let first = palette(0xAA3311)
        let second = palette(0x1133AA)
        ColorCache.store(first, for: id, scope: "server-a")
        ColorCache.store(second, for: id, scope: "server-b")
        #expect(ColorCache.palette(for: id, scope: "server-a")?.packedBackground == 0xAA3311)
        #expect(ColorCache.palette(for: id, scope: "server-b")?.packedBackground == 0x1133AA)
        ColorCache.remove(for: id, scope: "server-a")
        ColorCache.remove(for: id, scope: "server-b")
    }

    @Test func lateAnalysisUsesTheScopeCapturedAtRequestStart() {
        let extractor = DominantColorExtractor()
        let id = "late-cover-\(UUID())"
        let first = UUID()
        let second = UUID()
        extractor.setAccountScope(first)
        _ = extractor.storeColor(packed: 0xAA3311, for: id, scope: first.uuidString)
        // The account changes while the first account's analysis is still in flight. The
        // late result carries its original scope and must not overwrite the new account.
        extractor.setAccountScope(second)
        _ = extractor.storeColor(packed: 0x1133AA, for: id, scope: second.uuidString)
        _ = extractor.storeColor(packed: 0xAA3311, for: id, scope: first.uuidString)
        #expect(extractor.cachedColor(for: id) == DominantColorExtractor.unpack(0x1133AA))
        extractor.setAccountScope(first)
        #expect(extractor.cachedColor(for: id) == DominantColorExtractor.unpack(0xAA3311))
        extractor.setAccountScope(second)
        extractor.invalidate(for: id)
        extractor.setAccountScope(first)
        extractor.invalidate(for: id)
    }

    @Test func dominantColorExtractorKeepsEachAccountsMemorySeparate() {
        let extractor = DominantColorExtractor()
        let id = "extractor-cover-\(UUID())"
        let first = UUID()
        let second = UUID()
        extractor.setAccountScope(first)
        _ = extractor.storeColor(packed: 0xAA3311, for: id)
        extractor.setAccountScope(second)
        _ = extractor.storeColor(packed: 0x1133AA, for: id)
        #expect(extractor.cachedColor(for: id) == DominantColorExtractor.unpack(0x1133AA))
        extractor.setAccountScope(first)
        #expect(extractor.cachedColor(for: id) == DominantColorExtractor.unpack(0xAA3311))
        #expect(extractor.cachedColors()[id] == 0xAA3311)
        extractor.invalidate(for: id)
        extractor.setAccountScope(second)
        extractor.invalidate(for: id)
        extractor.setAccountScope(nil)
    }
}
