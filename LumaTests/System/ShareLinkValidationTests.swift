// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
import Foundation
import SwiftSonic
@testable import Luma

struct ShareLinkValidationTests {
    @Test @MainActor func dragSuppliesALoadableURL() async throws {
        let expected = URL(string: "https://music.example/share/123")!
        let provider = MusicShareDragProvider.make(title: "Song") { expected }
        #expect(provider.canLoadObject(ofClass: NSURL.self))
        let received: NSURL = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadObject(ofClass: NSURL.self) { object, error in
                if let object = object as? NSURL { continuation.resume(returning: object) }
                else { continuation.resume(throwing: error ?? ShareError.invalidShareURL) }
            }
        }
        #expect(received as URL == expected)
    }

    @Test func choicesOnlyNavidromeCanHonourAreMarked() {
        #expect(!ShareOptions().requiresNativeShare)
        #expect(ShareOptions(allowDownloads: true).requiresNativeShare)
        #expect(ShareOptions(quality: .kbps192).requiresNativeShare)
        #expect(ShareQuality.original.format == "raw")
        #expect(ShareQuality.original.maxBitRate == 0)
        #expect(ShareQuality.kbps192.format == "mp3")
        #expect(ShareQuality.kbps192.maxBitRate == 192)
    }

    @Test func onlyWebLinksAreShareable() {
        #expect(ShareService.validatedPublicURL("https://music.example/share/123") != nil)
        #expect(ShareService.validatedPublicURL("Song — Artist") == nil)
        #expect(ShareService.validatedPublicURL("/share/123") == nil)
        #expect(ShareService.validatedPublicURL("file:///private/song.flac") == nil)
        #expect(ShareService.validatedPublicURL(nil) == nil)
    }

    @Test func sharesOpenOnTheSharePageWithTheServerInTheFragment() throws {
        let server = try #require(URL(string: "https://music.example/share/a1?x=1"))
        let page = ShareService.pageURL(for: server, title: nil)

        #expect(page.host == "gimgyumin.github.io")
        #expect(page.query == nil)
        #expect(page.fragment(percentEncoded: true) == "u=https%3A%2F%2Fmusic%2Eexample%2Fshare%2Fa1%3Fx%3D1")
    }

    @Test func httpSharesUseThePageTooAndCarryTheirTitle() throws {
        let server = try #require(URL(string: "http://192.168.0.2:4533/share/a1"))
        let page = ShareService.pageURL(for: server, title: "A & B")

        #expect(page.host == "gimgyumin.github.io")
        #expect(page.fragment(percentEncoded: true)
            == "u=http%3A%2F%2F192%2E168%2E0%2E2%3A4533%2Fshare%2Fa1&t=A%20%26%20B")
    }

    private func unpack(_ page: URL) throws -> [String: Any] {
        let fragment = try #require(page.fragment(percentEncoded: true))
        let packed = try #require(fragment.split(separator: "&").first { $0.hasPrefix("z=") }?.dropFirst(2))
        var base64 = packed.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        let data = try #require(Data(base64Encoded: base64))
        let json = try (data as NSData).decompressed(using: .zlib) as Data
        return try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
    }

    @Test func albumSharesCarryEverySongsCredits() throws {
        let server = try #require(URL(string: "https://music.example/share/a1"))
        let songs = [Song(id: "1", title: "하나", year: 2020, displayComposer: "Composer"), Song(id: "2", title: "둘")]
        let page = ShareService.pageURL(for: server, title: nil, extras: SharePageExtras(songs: songs, quality: .original))
        let entries = try #require(unpack(page)["k"] as? [[String: Any]])
        #expect(entries.map { $0["t"] as? String } == ["하나", "둘"])
        #expect(entries[0]["c"] as? [[String]] == [["composer", "Composer"]])
        #expect(SharePageExtras(songs: [], quality: .original) == nil)
    }

    @Test func songSharesCarryTheServersLyricsWithTheirOffset() throws {
        let server = try #require(URL(string: "https://music.example/share/a1"))
        let list = LyricsList(structuredLyrics: [StructuredLyrics(synced: true, line: [
            Line(value: "두 번째", start: 3_000), Line(value: "첫 번째", start: 1_000)], offset: 200)])
        let page = ShareService.pageURL(for: server, title: nil, extras: SharePageExtras(l: try #require(ShareLyrics(list))))
        let lyrics = try #require(unpack(page)["l"] as? [String: Any])
        let lines = try #require(lyrics["x"] as? [[Any]])
        #expect(lines.map { $0[0] as? Int } == [800, 2_800])
        #expect(lines.map { $0[1] as? String } == ["첫 번째", "두 번째"])
        #expect(ShareLyrics(LyricsList(structuredLyrics: [])) == nil)
    }

    @Test func extrasThatWouldBreakTheLinkAreLeftOut() throws {
        let server = try #require(URL(string: "https://music.example/share/a1"))
        let songs = (0..<2_000).map { Song(id: "\($0)", title: UUID().uuidString) }
        let page = ShareService.pageURL(for: server, title: nil, extras: SharePageExtras(songs: songs, quality: .original))
        #expect(page.absoluteString.count < 200)
    }
}
