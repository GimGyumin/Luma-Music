// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreGraphics
import CryptoKit
import Foundation
import Testing
@testable import Luma

@Suite("Apple Music immersive artwork")
struct AppleImmersiveArtworkTests {
    @Test func editorialPrefersTheMatchingLanguageAndKeepsEnglishForTranslation() async throws {
        let korean = "이 앨범은 밴드의 초기 녹음을 한데 모았으며, 새롭게 편곡한 곡들도 함께 들려준다."
        let english = "This album collects the band's earliest recordings and includes several new arrangements."
        let html = try pageHTML(pages: [
            page(kind: "album", id: "111", item: ["modalPresentationDescriptor": ["paragraphText": english]]),
            page(kind: "album", id: "222", item: ["modalPresentationDescriptor": ["paragraphText": "<p>\(korean)</p>"]]),
        ])
        let catalog = try AppleMusicArtworkParser.album(fromHTML: html, expectedID: "222", storefront: "kr")
        let localized = await AppleAlbumEditorial.resolve(
            catalog: catalog, cachedEnglish: english, language: .korean, allowNetwork: false)
        #expect(localized?.language == .korean)
        #expect(localized?.text == korean)

        let fallback = await AppleAlbumEditorial.resolve(
            catalog: nil, cachedEnglish: english, language: .korean, allowNetwork: false)
        #expect(fallback?.language == .english)
        #expect(fallback?.text == english)
    }

    @Test func appleEditorialCacheKeepsLanguagesSeparate() async {
        let identity = UUID().uuidString
        await DescriptionCache.shared.storeAppleEditorial("English notes", albumIdentity: identity, language: .english)
        #expect(await DescriptionCache.shared.appleEditorial(albumIdentity: identity, language: .korean) == nil)
        await DescriptionCache.shared.storeAppleEditorial("한국어 설명", albumIdentity: identity, language: .korean)
        #expect(await DescriptionCache.shared.appleEditorial(albumIdentity: identity, language: .english)?.text == "English notes")
        #expect(await DescriptionCache.shared.appleEditorial(albumIdentity: identity, language: .korean)?.text == "한국어 설명")
    }

    @Test func albumParserSelectsTheRequestedPageNotRelatedArtwork() throws {
        let html = try pageHTML(pages: [
            page(kind: "album", id: "111", item: artworkItem(tall: frame(width: 1000, height: 1000, background: "ffffff"))),
            page(kind: "album", id: "222", item: artworkItem(
                square: frame(width: 3840, height: 3840, background: "eef2db"),
                tall: frame(width: 2048, height: 2732, background: "0a141d"))),
        ])
        let artwork = try AppleMusicArtworkParser.album(fromHTML: html, expectedID: "222")
        #expect(artwork[.albumTall]?.catalogID == "222")
        #expect(artwork[.albumTall]?.frame.width == 2048)
        #expect(artwork[.albumTall]?.frame.height == 2732)
        #expect(artwork[.albumTall]?.frame.background == AppleArtworkColor(hex: "0a141d"))
        #expect(artwork[.albumSquare]?.frame.width == 3840)
        #expect(artwork[.albumTall]?.cropStyle == "cc")
    }

    @Test func squareOnlyIsNotTallImmersiveArtwork() throws {
        let html = try pageHTML(pages: [
            page(kind: "album", id: "333", item: artworkItem(square: frame(width: 3000, height: 3000))),
        ])
        let artwork = try AppleMusicArtworkParser.album(fromHTML: html, expectedID: "333")
        #expect(artwork[.albumSquare] != nil)
        #expect(artwork[.albumTall] == nil)
    }

    @Test func chartAndFeaturingStayInCatalogOrderAndIgnoreUnrelatedShelves() throws {
        let artistID = "42"
        let prefix = "artists_42_default.marker."
        let cover = ["dictionary": frame(width: 300, height: 300)]
        let track: [String: Any] = [
            "id": "99", "title": "Track A", "duration": 190_000,
            "subtitleLinks": [["title": "Album A · 2020"]], "artwork": cover,
            "contentDescriptor": ["kind": "song", "identifiers": ["storeAdamID": "99"],
                                  "url": "https://music.apple.com/us/album/album-a/55?i=99"],
        ]
        let release: [String: Any] = [
            "id": "77", "titleLinks": [["title": "Guest Release"]], "subtitleLinks": [["title": "Host"]],
            "artwork": cover, "contentDescriptor": ["kind": "album", "identifiers": ["storeAdamID": "77"],
                                                  "url": "https://music.apple.com/us/album/guest-release/77"],
        ]
        var fixture = page(kind: "artist", id: artistID, item: [:])
        fixture["data"] = ["sections": [
            ["items": [[String: Any]()]],
            ["items": [["tracksHeader": ["titleLink": ["url": "/collection/" + prefix + "TopSongs"]],
                         "tracks": [track]]]],
            ["id": "artists_23_default.marker.AppearsOn-SquareLockupSection", "items": [release]],
            ["id": prefix + "AppearsOn-SquareLockupSection", "items": [release]],
        ]]
        let html = try pageHTML(pages: [fixture])
        let entry = try AppleMusicArtworkParser.artist(fromHTML: html, expectedID: artistID)
        let popular = try #require(entry.chartTracks?.first)
        #expect(popular.title == "Track A")
        #expect(popular.year == 2020)
        #expect(popular.url?.query == "i=99")
        #expect(popular.artwork?.host == "is1-ssl.mzstatic.com")
        #expect(entry.artistShelves?[.featuring]?.map(\.title) == ["Guest Release"])
        #expect(entry.artistShelves?[.featuring]?.first?.subtitle == "Host")
    }

    @Test func motionMetadataDoesNotTurnTheReferenceIntoArtworkOrPersistTheURL() throws {
        let preview = frame(width: 500, height: 500)
        let video = "https://mvod.itunes.apple.com/itunes-assets/example/master.m3u8?token=temporary"
        let square = ["dictionary": ["motionDetailSquare": ["previewFrame": preview, "video": video]]]
        let tallOnly = ["dictionary": ["motionDetailTall": ["video": video]]]
        let html = try pageHTML(pages: [
            page(kind: "album", id: "1", item: ["videoArtwork": square, "tallVideoArtwork": tallOnly]),
        ])
        let catalog = try AppleMusicArtworkParser.album(fromHTML: html, expectedID: "1")
        #expect(catalog[.albumSquare] != nil)
        #expect(catalog[.albumTall] == nil)
        #expect(catalog.motionFormats == [.albumSquare: .hls, .albumTall: .hls])
        #expect(catalog.motionURLs == [.albumSquare: URL(string: video)!, .albumTall: URL(string: video)!])
        let encoded = try JSONEncoder().encode(catalog)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("temporary"))
        #expect(try JSONDecoder().decode(AppleArtworkCatalogEntry.self, from: encoded).motionURLs.isEmpty)
        #expect(AppleArtworkCatalogEntry.MotionFormat(url: URL(string: "https://example.org/master.m3u8")!) == nil)
    }

    @Test func artistBackdropOnlyUsesTheCatalogPortrait() throws {
        let wide = "https://mvod.itunes.apple.com/itunes-assets/example/wide.m3u8"
        let fullscreen = "https://mvod.itunes.apple.com/itunes-assets/example/full.m3u8"
        let motion: [String: Any] = [
            "motionArtistWide16x9": ["video": wide, "previewFrame": frame(width: 960, height: 540)],
            "motionArtistFullscreen16x9": ["video": fullscreen],
        ]
        let item = ["wideVideoArtwork": ["dictionary": motion]]
        let html = try pageHTML(pages: [page(kind: "artist", id: "42", item: item)])
        let catalog = try AppleMusicArtworkParser.artist(fromHTML: html, expectedID: "42")
        #expect(AppleArtworkKind.artistBackdropOrder == [.artistStandard])
        #expect(catalog[.artistStandard] == nil)
        #expect(catalog[.artistWide] != nil)
        #expect(catalog.motionURLs == [.artistWide: URL(string: wide)!, .artistFullscreen: URL(string: fullscreen)!])
        let identity = try #require(catalog.motionCatalog)
        #expect(MotionArtworkSelection.artist(identity, wide: true).order == [.artistWide, .artistFullscreen, .artistSquare])
        #expect(MotionArtworkSelection.artist(identity, wide: false).order == [.artistFullscreen, .artistWide, .artistSquare])
        #expect(MotionArtworkSelection.album(identity, immersive: false).order == [.albumSquare])
        #expect(MotionArtworkSelection.album(identity, immersive: true).order == [.albumTall, .albumSquare])
    }

    @Test func thriller40PreservesEachArtworkPalette() throws {
        let expected: [(AppleArtworkKind, String, [String])] = [
            (.albumStandard, "9C9C9C", ["130E0B", "0F1A1D", "2E2A28", "2B3436"]),
            (.albumSquare, "838384", ["00050A", "141516", "1A1E22", "2A2B2C"]),
            (.albumTall, "606060", ["04080C", "141517", "1C2023", "292A2C"]),
        ]
        let frames = expected.map { kind, background, colors in
            var data = frame(width: 2048, height: kind == .albumTall ? 2732 : 2048, background: background)
            for (index, color) in colors.enumerated() { data["textColor\(index + 1)"] = color }
            return data
        }
        var item = artworkItem(square: frames[1], tall: frames[2])
        item["artwork"] = ["dictionary": frames[0]]
        let id = "1641780996"
        let html = try pageHTML(pages: [page(kind: "album", id: id, item: item)])
        let catalog = try AppleMusicArtworkParser.album(fromHTML: html, expectedID: id)
        let restored = try JSONDecoder().decode(AppleArtworkCatalogEntry.self, from: JSONEncoder().encode(catalog))
        for (kind, background, colors) in expected {
            let artwork = try #require(restored[kind])
            #expect(artwork.frame.background == AppleArtworkColor(hex: background))
            #expect(artwork.frame.orderedTextColors == colors.map(AppleArtworkColor.init(hex:)))
        }
    }

    @Test func missingTextColorDoesNotShiftOtherRoles() throws {
        var tall = frame(width: 1536, height: 2048)
        tall.removeValue(forKey: "textColor2")
        let html = try pageHTML(pages: [page(kind: "album", id: "222", item: artworkItem(tall: tall))])
        let catalog = try AppleMusicArtworkParser.album(fromHTML: html, expectedID: "222")
        let frame = try #require(catalog[.albumTall]?.frame)
        #expect(frame.background == nil)
        #expect(frame.orderedTextColors == ["010202", nil, "31322d", "515550"].map {
            $0.flatMap(AppleArtworkColor.init(hex:))
        })
    }

    @Test func standaloneStaticTallArtworkIsAcceptedWhenMotionPreviewIsInvalid() throws {
        let first = frame(width: 1000, height: 1000)
        let tall = frame(width: 1500, height: 2000)
        var item = artworkItem(tall: first)
        item["tallArtwork"] = ["dictionary": tall]
        let html = try pageHTML(pages: [page(kind: "album", id: "333", item: item)])
        let catalog = try AppleMusicArtworkParser.album(fromHTML: html, expectedID: "333")
        #expect(catalog[.albumTall] == nil)
        #expect(catalog[.albumStaticTall]?.frame.width == 1500)
        #expect(catalog[.albumStaticTall]?.frame.height == 2000)
    }

    @Test func standaloneTallKeepsItsOwnPaletteAlongsideMotionTall() throws {
        var item = artworkItem(tall: frame(width: 1500, height: 2000, background: "606060"))
        item["tallArtwork"] = ["dictionary": frame(width: 1200, height: 1600, background: "ffffff")]
        let html = try pageHTML(pages: [page(kind: "album", id: "333", item: item)])
        let catalog = try AppleMusicArtworkParser.album(fromHTML: html, expectedID: "333")
        #expect(catalog[.albumTall]?.frame.background == AppleArtworkColor(hex: "606060"))
        #expect(catalog[.albumStaticTall]?.frame.background == AppleArtworkColor(hex: "ffffff"))
    }

    @Test func albumThemeUsesTheRenderedShapeAndPreservesGradientMetadataOnDisk() throws {
        var item = artworkItem(square: frame(width: 1000, height: 1000, background: "112233"),
            tall: frame(width: 1200, height: 1600, background: "334455"))
        var artwork = frame(width: 1000, height: 1000, background: "778899")
        item["modalPresentationDescriptor"] = ["paragraphText": "About this edition."]
        artwork["hasP3"] = true
        artwork["textGradient"] = ["000000", "ffffff"]
        item["artwork"] = ["dictionary": artwork]
        item["containerArtwork"] = ["dictionary": frame(width: 1000, height: 1000, background: "556677")]
        item["tallArtwork"] = ["dictionary": frame(width: 1200, height: 1600, background: "99aabb")]
        let html = try pageHTML(pages: [page(kind: "album", id: "444", item: item)])
        let catalog = try AppleMusicArtworkParser.album(fromHTML: html, expectedID: "444")
        let restored = try JSONDecoder().decode(AppleArtworkCatalogEntry.self, from: JSONEncoder().encode(catalog))
        #expect(restored.editorialNotes == "About this edition.")
        let tall = try #require(restored[.albumStaticTall])
        #expect(restored[.albumStandard]?.frame.textGradient == ["000000", "ffffff"])
        #expect(restored[.albumStandard]?.frame.hasP3 == true)
        #expect(restored.albumThemeResource(displayed: tall)?.kind == .albumTall)
        #expect(restored.albumThemeResource(displayed: nil)?.kind == .albumSquare)

        let stillOnly = AppleArtworkCatalogEntry(resources: restored.resources.filter { $0.key != .albumTall && $0.key != .albumSquare })
        #expect(stillOnly.albumThemeResource(displayed: tall)?.kind == .albumStaticTall)
        #expect(stillOnly.albumThemeResource(displayed: nil)?.kind == .albumContainer)
        let withoutTallColor = AppleArtworkResource(kind: .albumStaticTall, catalogID: tall.catalogID, storefront: tall.storefront,
            frame: .init(template: tall.frame.template, width: 1200, height: 1600, background: nil, textColors: [], hasP3: false),
            cropStyle: nil, metadataFetchedAt: tall.metadataFetchedAt)
        #expect(stillOnly.albumThemeResource(displayed: withoutTallColor)?.kind == .albumStaticTall)
        #expect(AppleArtworkCatalogEntry(resources: [:]).albumThemeResource(displayed: nil) == nil)
    }

    @Test func recordingMatchesLocalizedAlbumsAndRejectsAmbiguousEditions() throws {
        let codes = AppleAlbumMatch.normalizedRecordingCodes(["us-abc-22-00001", "USABC2200001", "invalid", "USABC2200002"])
        #expect(codes == ["USABC2200001", "USABC2200002"])
        let match = AppleAlbumMatch(title: "로컬 앨범명", artist: "아티스트", recordingCodes: codes)
        func song(_ code: String, album: String) throws -> AppleMusicSong {
            let json: [String: Any] = ["attributes": ["isrc": code, "albumName": "Other spelling"],
                                       "relationships": ["albums": ["data": [["id": album]]]]]
            return try JSONDecoder().decode(AppleMusicSong.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let first = try song(codes[0], album: "1")
        let reissue = try song(codes[0], album: "2")
        let second = try song(codes[1], album: "1")
        let unrelated = try song("USABC2200999", album: "2")
        #expect(AppleMusicCatalogService.recordingAlbumID(match, songs: [first, first, reissue]) == nil)
        #expect(AppleMusicCatalogService.recordingAlbumID(match, songs: [first, reissue, second, unrelated]) == "1")
    }

    @Test func offlineAlbumThemesAreScopedToTheCachedLibraryAlbumWithoutImages() async throws {
        struct CachedCatalog: Encodable {
            let catalog: AppleArtworkCatalogEntry
            let fetchedAt = Date()
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        for (local, id, hex) in [("account-a|album", "444", "112233"), ("account-b|album", "555", "556677")] {
            let item = artworkItem(square: frame(width: 1000, height: 1000, background: hex))
            let html = try pageHTML(pages: [page(kind: "album", id: id, item: item)])
            let catalog = try AppleMusicArtworkParser.album(fromHTML: html, expectedID: id)
            let key = SHA256.hash(data: Data("us|album|local|\(local)".utf8)).map { String(format: "%02x", $0) }.joined()
            try JSONEncoder().encode(CachedCatalog(catalog: catalog)).write(
                to: directory.appendingPathComponent(key).appendingPathExtension("json"))
        }
        let provider = AppleMusicArtworkProvider(directory: directory)
        let match = AppleAlbumMatch(title: "Same title", artist: "Same artist")
        async let first = provider.albumPageArtwork(match: match, localIdentity: "account-a|album",
            order: AppleArtworkKind.albumHeroOrder(force: false), displayWidth: 400, scale: 2, allowNetwork: false)
        async let second = provider.albumPageArtwork(match: match, localIdentity: "account-b|album",
            order: AppleArtworkKind.albumHeroOrder(force: false), displayWidth: 400, scale: 2, allowNetwork: false)
        let (a, b) = await (first, second)
        #expect(a.image == nil && b.image == nil)
        #expect(a.palette?.frame.background == AppleArtworkColor(hex: "112233"))
        #expect(b.palette?.frame.background == AppleArtworkColor(hex: "556677"))
        // Simulate a system cache purge followed by an app restart.
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where file.pathExtension == "json" {
            try FileManager.default.removeItem(at: file)
        }
        let relaunched = AppleMusicArtworkProvider(directory: directory)
        let persisted = await relaunched.albumPageArtwork(match: match, localIdentity: "account-a|album",
            order: [], displayWidth: 400, scale: 2, allowNetwork: false)
        #expect(persisted.palette?.frame.background == AppleArtworkColor(hex: "112233"))

        let missing = await provider.albumPageArtwork(match: match, localIdentity: "another-album",
            order: AppleArtworkKind.albumHeroOrder(force: false), displayWidth: 400, scale: 2, allowNetwork: false)
        #expect(missing.palette == nil && missing.image == nil)
    }

    @Test func emptyRefreshPreservesPaletteAndEditorialNotesForTheSameAlbum() throws {
        var header = artworkItem(square: frame(width: 1000, height: 1000, background: "944020"))
        header["modalPresentationDescriptor"] = ["paragraphText": "Verified album notes"]
        let original = try AppleMusicArtworkParser.album(
            fromHTML: pageHTML(pages: [page(kind: "album", id: "444", item: header)]), expectedID: "444")
        let incomplete = artworkItem(square: frame(width: 1000, height: 1000))
        var refreshed = try AppleMusicArtworkParser.album(
            fromHTML: pageHTML(pages: [page(kind: "album", id: "444", item: incomplete)]), expectedID: "444")
        let displayed = refreshed[.albumSquare]
        refreshed.retainAlbumMetadata(from: original)
        #expect(refreshed.albumThemeResource(displayed: displayed)?.frame.background == AppleArtworkColor(hex: "944020"))
        #expect(refreshed.editorialNotes == "Verified album notes")

        var other = try AppleMusicArtworkParser.album(
            fromHTML: pageHTML(pages: [page(kind: "album", id: "445", item: incomplete)]), expectedID: "445")
        other.retainAlbumMetadata(from: original)
        #expect(other.albumThemeResource(displayed: nil) == nil)
        #expect(other.editorialNotes == nil)
    }

    @Test func incompleteLocalAlbumUsesUniqueExactStorefrontRelease() {
        let match = AppleAlbumMatch(title: "Toystory3", artist: "릴러말즈 & TOIL", trackCount: 1)
        let release = AppleMusicArtworkProvider.AlbumCandidate(collectionId: 42, collectionName: "Toystory3",
            artistName: "릴러말즈 & TOIL", trackCount: 12, releaseDate: nil)
        let ambiguous = AppleMusicArtworkProvider.AlbumCandidate(collectionId: 43, collectionName: "Toystory3",
            artistName: "릴러말즈 & TOIL", trackCount: 13, releaseDate: nil)
        #expect(AppleMusicArtworkProvider.matchedAlbumID(match, candidates: [release], allowsPartialAlbum: true) == "42")
        #expect(AppleMusicArtworkProvider.matchedAlbumID(match, candidates: [release, ambiguous], allowsPartialAlbum: true) == nil)
    }

    @Test func artistParserHandlesMissingWideArtwork() throws {
        let html = try pageHTML(pages: [
            page(kind: "artist", id: "32940", item: [
                "videoArtwork": ["cropStyle": "sr", "dictionary": [
                    "motionArtistSquare1x1": ["previewFrame": frame(width: 3840, height: 3840, background: "e4b4a2")],
                ]],
                "wideArtwork": NSNull(),
                "wideVideoArtwork": NSNull(),
                "colorBackdropArtwork": ["cropStyle": "sr", "dictionary": [
                    "bgColor": "1e2843", "height": 2014,
                    "textColor1": "f0f7e3", "textColor2": "e8f2ee", "textColor3": "c6cdc3", "textColor4": "bfcacc",
                    "url": "https://is1-ssl.mzstatic.com/image/thumb/Artist/{w}x{h}{c}.{f}", "width": 2014,
                ]],
            ]),
        ])
        let artwork = try AppleMusicArtworkParser.artist(fromHTML: html, expectedID: "32940")
        #expect(artwork[.artistSquare]?.frame.width == 3840)
        #expect(artwork[.artistWide] == nil)
        #expect(artwork[.artistFullscreen] == nil)
        #expect(artwork[.artistColorBackdrop]?.frame.background == AppleArtworkColor(hex: "1e2843"))
    }

    @Test func urlBuilderCapsAtSourceAndRejectsUntrustedHosts() throws {
        let frame = AppleArtworkFrame(
            template: "https://is1-ssl.mzstatic.com/image/thumb/A/{w}x{h}bb.{f}",
            width: 3840, height: 3840, background: nil, textColors: [], hasP3: false
        )
        let small = try AppleArtworkURLBuilder.url(
            for: frame, target: AppleArtworkTarget(displayWidth: 400, displayHeight: 400, scale: 3),
            cropStyle: "cc")
        #expect(small.absoluteString.contains("/1200x1200bb.jpg"))
        let huge = try AppleArtworkURLBuilder.url(
            for: frame, target: AppleArtworkTarget(displayWidth: 4000, displayHeight: 4000, scale: 3),
            cropStyle: "cc")
        #expect(huge.absoluteString.contains("/3840x3840bb.jpg"))

        let cropFrame = AppleArtworkFrame(
            template: "https://is1-ssl.mzstatic.com/image/thumb/B/{w}x{h}{c}.{f}",
            width: 200, height: 200, background: nil, textColors: [], hasP3: false
        )
        let cropped = try AppleArtworkURLBuilder.url(
            for: cropFrame, target: AppleArtworkTarget(displayWidth: 100, displayHeight: 100, scale: 1),
            cropStyle: "va")
        #expect(cropped.absoluteString.contains("/100x100va.jpg"))

        let insecure = AppleArtworkFrame(template: "http://example.com/{w}x{h}.{f}",
                                         width: 200, height: 200, background: nil, textColors: [], hasP3: false)
        #expect(throws: AppleArtworkURLError.self) {
            _ = try AppleArtworkURLBuilder.url(for: insecure,
                target: AppleArtworkTarget(displayWidth: 100, displayHeight: 100, scale: 1), cropStyle: nil)
        }
    }

    @Test func aCropPlaceholderWithoutACropStyleFallsBackToTheAlbumCode() throws {
        // Apple's plain album artwork URL is `{w}x{h}bb.{f}`; a page that omits cropStyle should
        // still yield that image instead of losing the artwork.
        let frame = AppleArtworkFrame(
            template: "https://is1-ssl.mzstatic.com/image/thumb/Artist/{w}x{h}{c}.{f}",
            width: 2014, height: 2014, background: nil, textColors: [], hasP3: false
        )
        let url = try AppleArtworkURLBuilder.url(for: frame,
            target: AppleArtworkTarget(displayWidth: 200, displayHeight: 200, scale: 1), cropStyle: nil)
        #expect(url.lastPathComponent == "200x200bb.jpg")
        let invalid = try AppleArtworkURLBuilder.url(for: frame,
            target: AppleArtworkTarget(displayWidth: 200, displayHeight: 200, scale: 1), cropStyle: "c1")
        #expect(invalid.lastPathComponent == "200x200bb.jpg")
    }

    @Test func artworkColorsReadTheFormsApplePagesUse() {
        // Bare RRGGBB (serialized page data), #RRGGBB, #abc shorthand and rgb().
        #expect(AppleArtworkColor(hex: "ffffff") == AppleArtworkColor(hex: "#FFFFFF"))
        #expect(AppleArtworkColor(hex: "#fff") == AppleArtworkColor(hex: "ffffff"))
        #expect(AppleArtworkColor(hex: "rgb(255, 255, 255)") == AppleArtworkColor(hex: "ffffff"))
        #expect(AppleArtworkColor(hex: "rgb(0 128 255)") == AppleArtworkColor(hex: "0080ff"))
        #expect(AppleArtworkColor(hex: "#12345") == nil)
        #expect(AppleArtworkColor(hex: "rgb(300, 0, 0)") == nil)
    }

    @Test @MainActor func tallHeroReservesNativeHeightInsteadOfSquareCrop() {
        let tallRatio = CGFloat(2732) / CGFloat(2048)
        let tall = LumaAlbumLayout.fadedHeadingHeightFraction(
            externalArtworkHeightRatio: tallRatio,
            hasTopInset: true,
            treatment: .graphic
        )
        let expected = tallRatio
            - LumaAlbumLayout.fadedTallArtworkTitleOverlap
        #expect(abs(tall - expected) < 0.0001)
        #expect(tall > 1 && tall < tallRatio)

        let square = LumaAlbumLayout.fadedHeadingHeightFraction(
            externalArtworkHeightRatio: nil,
            hasTopInset: true,
            treatment: .textured
        )
        #expect(abs(square - 0.98) < 0.0001)
    }

    @Test @MainActor func tallHeroBlendsThroughMetadataAndProtectsTheTitleInHighContrast() {
        let width: CGFloat = 706
        let title = CGRect(x: 0, y: 766, width: width, height: 90)
        let metadata = CGRect(x: 0, y: 877, width: width, height: 76)
        let fade = LumaAlbumLayout.fadedTallArtworkFadeRange(
            width: width, artworkBottom: 1010, title: title, details: metadata, strongContrast: false
        )
        #expect(fade.lowerBound > 630 && fade.lowerBound < 705)
        #expect(abs(fade.upperBound - 970) < 2)

        let highContrast = LumaAlbumLayout.fadedTallArtworkFadeRange(
            width: width, artworkBottom: 1010, title: title, details: metadata, strongContrast: true
        )
        #expect(highContrast.upperBound == title.minY)
        #expect(highContrast.lowerBound < fade.lowerBound)

        let shortArtwork = LumaAlbumLayout.fadedTallArtworkFadeRange(
            width: width, artworkBottom: 900, title: title, details: metadata, strongContrast: false
        )
        #expect(shortArtwork.upperBound == 900)
    }

    @Test func forceImmersiveMigrationPreservesOnlyExplicitLegacyChoices() {
        for (legacy, expected) in [(true, true), (false, false), (nil, false)] {
            let suite = "LumaImmersiveMigration.\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            if let legacy { defaults.set(legacy, forKey: ImmersiveArtworkSettings.legacyKey) }
            ImmersiveArtworkSettings.migrateIfNeeded(defaults: defaults)
            #expect(ImmersiveArtworkSettings.isForced(defaults: defaults) == expected)
            defaults.set(true, forKey: ImmersiveArtworkSettings.legacyKey)
            defaults.set(false, forKey: ImmersiveArtworkSettings.forceKey)
            ImmersiveArtworkSettings.migrateIfNeeded(defaults: defaults)
            #expect(!ImmersiveArtworkSettings.isForced(defaults: defaults))
            defaults.removePersistentDomain(forName: suite)
        }
    }

    @Test func nativeVariantsAreIndependentlyAddressed() throws {
        let now = Date(timeIntervalSince1970: 100)
        let wide = ["previewFrame": frame(width: 3840, height: 2160)]
        let html = try pageHTML(pages: [
            page(kind: "artist", id: "32940", item: [
                "artwork": ["dictionary": frame(width: 2014, height: 2014)],
                "wideVideoArtwork": ["cropStyle": "sr", "dictionary": [
                    "motionArtistWide16x9": wide, "motionArtistFullscreen16x9": wide,
                ]],
            ]),
        ])
        let artwork = try AppleMusicArtworkParser.artist(fromHTML: html, expectedID: "32940", storefront: "kr", now: now)
        let standard = try #require(artwork[.artistStandard])
        let result = try #require(artwork[.artistWide])
        #expect(standard.frame.width == 2014)
        #expect(result.storefront == "kr")
        #expect(result.metadataFetchedAt == now)
        #expect(result != artwork[.artistFullscreen])
        #expect(result.kind == .artistWide)
    }

    @Test func videoOnlyEntriesAndMissingFieldsAreAnEmptyCatalog() throws {
        let html = try pageHTML(pages: [
            page(kind: "album", id: "333", item: [
                "videoArtwork": ["dictionary": ["motionDetailSquare": ["video": "https://example.com/playlist.m3u8"]]],
                "tallVideoArtwork": NSNull(),
            ]),
        ])
        #expect(try AppleMusicArtworkParser.album(fromHTML: html, expectedID: "333").resources.isEmpty)
    }

    @Test func targetingPreservesNativeTallAspectRatio() throws {
        let source = AppleArtworkFrame(
            template: "https://is1-ssl.mzstatic.com/image/thumb/Test/{w}x{h}bb.{f}",
            width: 2048, height: 2732, background: nil, textColors: [], hasP3: false
        )
        let url = try AppleArtworkURLBuilder.url(for: source,
            target: .init(displayWidth: 800, displayHeight: 600, scale: 1), cropStyle: nil)
        #expect(url.lastPathComponent == "450x600bb.jpg")
    }

    @Test func matcherRejectsOriginalConflictsAndAmbiguity() {
        let release = AppleAlbumMatch(title: "Thriller 40", artist: "Michael Jackson", year: 2022, trackCount: 34)
        let original = candidate(1, "Thriller", year: 1982, tracks: 9)
        let anniversary = candidate(2, "Thriller 40", year: 2022, tracks: 34)
        let mismatch = candidate(3, "Thriller 40", year: 2022, tracks: 9)
        let duplicate = candidate(4, "Thriller 40", year: 2022, tracks: 34)
        #expect(AppleMusicArtworkProvider.matchedAlbumID(release, candidates: [original, mismatch]) == nil)
        #expect(AppleMusicArtworkProvider.matchedAlbumID(release, candidates: [original, mismatch, anniversary]) == "2")
        #expect(AppleMusicArtworkProvider.matchedAlbumID(release, candidates: [anniversary, duplicate]) == nil)

        let remix = AppleAlbumMatch(title: "Thriller", artist: "Michael Jackson", edition: "Deluxe Edition", year: 1982)
        #expect(AppleMusicArtworkProvider.matchedAlbumID(remix, candidates: [original, anniversary]) == nil)
        #expect(AppleMusicArtworkProvider.matchedAlbumID(remix,
                    candidates: [original, candidate(5, "Thriller (Deluxe Edition)", year: 1982, tracks: 34)]) == "5")
        #expect(AppleMusicArtworkProvider.matchedAlbumID(.init(title: "Thriller 40", artist: "Michael Jackson"),
                    candidates: [anniversary]) == nil)
    }

    @Test func matcherAcceptsOriginalYearAndMasteringLabelWithoutMixingEditions() {
        let original = candidate(1, "Thriller", year: 1982, tracks: 9)
        let explicitMaster = candidate(2, "Thriller (2015 Remastered)", year: 1982, tracks: 9)
        let otherMaster = candidate(3, "Thriller (2010 Remaster)", year: 1982, tracks: 9)
        let anniversary = candidate(4, "Thriller 40", year: 2022, tracks: 34)
        let remaster = AppleAlbumMatch(title: "Thriller (2015 Remastered)", artist: "Michael Jackson",
                                      year: 2015, originalYear: 1982, trackCount: 10)
        #expect(AppleMusicArtworkProvider.matchedAlbumID(remaster, candidates: [otherMaster, anniversary]) == nil)
        #expect(AppleMusicArtworkProvider.matchedAlbumID(remaster, candidates: [original, anniversary]) == "1")
        #expect(AppleMusicArtworkProvider.matchedAlbumID(remaster, candidates: [original, explicitMaster]) == "2")
        let plain = AppleAlbumMatch(title: "Thriller", artist: "Michael Jackson", year: 1982, trackCount: 9)
        #expect(AppleMusicArtworkProvider.matchedAlbumID(plain, candidates: [explicitMaster]) == "2")
    }

    private func candidate(_ id: Int, _ title: String, year: Int, tracks: Int) -> AppleMusicArtworkProvider.AlbumCandidate {
        .init(collectionId: id, collectionName: title, artistName: "Michael Jackson",
              trackCount: tracks, releaseDate: "\(year)-01-01T00:00:00Z")
    }

    // MARK: - Synthetic fixtures (no Apple artwork content)

    private func frame(width: Int, height: Int, background: String? = nil) -> [String: Any] {
        var value: [String: Any] = [
            "url": "https://is1-ssl.mzstatic.com/image/thumb/Test/{w}x{h}bb.{f}",
            "width": width, "height": height, "hasP3": false,
            "textColor1": "010202", "textColor2": "292e2d", "textColor3": "31322d", "textColor4": "515550",
        ]
        if let background { value["bgColor"] = background }
        return value
    }

    private func artworkItem(square: [String: Any]? = nil, tall: [String: Any]? = nil) -> [String: Any] {
        var item: [String: Any] = [:]
        if let square {
            item["videoArtwork"] = ["cropStyle": "cc", "dictionary": [
                "motionDetailSquare": ["previewFrame": square],
            ]]
        }
        if let tall {
            item["tallVideoArtwork"] = ["cropStyle": "cc", "dictionary": [
                "motionDetailTall": ["previewFrame": tall],
            ]]
        }
        return item
    }

    private func page(kind: String, id: String, item: [String: Any]) -> [String: Any] {
        [
            "intent": ["contentDescriptor": ["kind": kind, "identifiers": ["storeAdamID": id]]],
            "data": ["sections": [["items": [item]]]],
        ]
    }

    private func pageHTML(pages: [[String: Any]]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: ["data": pages, "userTokenHash": NSNull()])
        let json = String(decoding: data, as: UTF8.self)
        return "<html><script type=\"application/json\" id=\"serialized-server-data\">\(json)</script></html>"
    }
}
