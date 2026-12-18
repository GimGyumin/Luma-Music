// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import Luma

@Suite("Apple Music static image loading")
struct AppleArtworkLoadingTests {
    init() { enableAppleLookupForTests() }

    @Test func decodedImagesAreReusedInMemoryAndAcrossSizesOffline() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let square = fixture.resource(.albumSquare)
        let loader = fixture.loader
        let downloaded = try #require(await load(square, from: loader, width: 500))
        #expect(downloaded.cacheState == .downloaded)
        #expect(downloaded.pixelWidth == 48)
        let memory = try #require(await load(square, from: loader, width: 500))
        #expect(memory.cacheState == .memory)
        await loader.clearMemory()
        let disk = try #require(await load(square, from: fixture.newLoader(), width: 230, online: false))
        #expect(disk.cacheState == .disk)
        #expect(disk.verifiedAt.timeIntervalSince(downloaded.verifiedAt).magnitude < 2)
        #expect(fixture.requests == 1)
    }

    @Test func tallCoverSamplesTheTopPixelsInsteadOfTheCatalogBackground() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let resource = fixture.resource(.albumTall, response: .brightTop)
        let cover = try #require(await load(resource, from: fixture.loader, width: 400))
        #expect(cover.topBackground == AppleArtworkColor(hex: "ffffff"))
        await fixture.loader.clearMemory()
        let disk = try #require(await load(resource, from: fixture.newLoader(), width: 400, online: false))
        #expect(disk.topBackground == cover.topBackground)
    }

    @Test func allAlbumPoliciesAndDecodeFallback() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let square = fixture.resource(.albumSquare)
        let tall = fixture.resource(.albumTall)
        let staticTall = fixture.resource(.albumStaticTall)
        let invalidTall = fixture.resource(.albumTall, response: .corruptImage)
        let standard = fixture.resource(.albumStandard)
        let rows: [(Bool, [AppleArtworkResource], AppleArtworkKind?)] = [
            (false, [tall, square], .albumTall),
            (false, [tall, staticTall], .albumTall),
            (false, [staticTall, square], .albumStaticTall),
            (false, [invalidTall, staticTall], .albumStaticTall),
            (true, [tall], .albumTall),
            (false, [tall], .albumTall),
            (true, [square], .albumSquare),
            (false, [square], nil),
            (true, [standard], nil),
            (false, [standard], nil),
            (true, [invalidTall, square], .albumSquare),
            (false, [invalidTall, square], nil),
        ]
        for (force, resources, expected) in rows {
            // Each policy case starts without an independently verified earlier version.
            await fixture.loader.clearDiskCache()
            let entry = AppleArtworkCatalogEntry(resources: Dictionary(uniqueKeysWithValues: resources.map { ($0.kind, $0) }))
            let hero = await fixture.loader.firstImage(in: entry, order: AppleArtworkKind.albumHeroOrder(force: force),
                                                       displayWidth: 400, scale: 2, allowNetwork: true) { nil }
            #expect(hero?.resource.kind == expected)
        }
        await fixture.loader.clearMemory()
        #expect(await load(invalidTall, from: fixture.newLoader(), width: 500, online: false) == nil)
    }

    @Test func artistBackdropSkipsMotionFramesEvenWhenTheStaticPortraitIsMissing() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let previews = [
            AppleArtworkKind.artistSquare: fixture.resource(.artistSquare),
            .artistWide: fixture.resource(.artistWide),
            .artistFullscreen: fixture.resource(.artistFullscreen)
        ]
        let order = AppleArtworkKind.artistBackdropOrder
        let missing = await fixture.loader.firstImage(in: .init(resources: previews), order: order,
                                                      displayWidth: 400, scale: 2, allowNetwork: true) { nil }
        #expect(missing == nil)
        #expect(fixture.requests == 0)

        let portrait = fixture.resource(.artistStandard)
        var available = previews
        available[.artistStandard] = portrait
        let result = await fixture.loader.firstImage(in: .init(resources: available), order: order,
                                                     displayWidth: 400, scale: 2, allowNetwork: true) { nil }
        #expect(result?.resource == portrait)
        #expect(fixture.requests == 1)
    }

    @Test func missingCDNImageRefreshesMetadataAndThenUsesReplacement() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let expired = fixture.resource(.albumTall, response: .missing)
        let fresh = fixture.resource(.albumTall)
        let hero = await fixture.loader.firstImage(in: .init(resources: [.albumTall: expired]), order: [.albumTall],
                                                   displayWidth: 400, scale: 2, allowNetwork: true) {
            .init(resources: [.albumTall: fresh])
        }
        #expect(hero?.resource == fresh)
        #expect(abs((hero?.heightRatio ?? 0) - CGFloat(4) / 3) < 0.0001)
        #expect(fixture.requests == 2)
    }

    @Test func serverErrorsBackOffAndOfflineMissDoesNotFetch() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let failed = fixture.resource(.albumSquare, response: .serverError)
        #expect(await load(failed, from: fixture.loader, width: 500, online: false) == nil)
        #expect(fixture.requests == 0)
        #expect(await load(failed, from: fixture.loader, width: 500) == nil)
        #expect(await load(failed, from: fixture.loader, width: 500) == nil)
        #expect(fixture.requests == 1)
    }

    @Test func slowDownloadIsSharedAndSurvivesOneCallerLeaving() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let square = fixture.resource(.albumSquare, response: .slow)
        let first = Task { await load(square, from: fixture.loader, width: 500) }
        let second = Task { await load(square, from: fixture.loader, width: 500) }
        try await Task.sleep(for: .milliseconds(80))
        first.cancel()
        #expect(await first.value == nil)
        #expect(await second.value != nil)
        #expect(fixture.requests == 1)
    }

    @Test func lastCallerCancelsAndSameURLCanBeRequestedAgain() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let square = fixture.resource(.albumSquare, response: .slow)
        let abandoned = Task { await load(square, from: fixture.loader, width: 500) }
        try await Task.sleep(for: .milliseconds(80))
        abandoned.cancel()
        #expect(await abandoned.value == nil)
        #expect(await load(square, from: fixture.loader, width: 500) != nil)
        #expect(fixture.requests == 2)
    }

    @Test func identicalURLDoesNotMergeDifferentKinds() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let standard = fixture.resource(.artistStandard)
        let backdrop = AppleArtworkResource(kind: .artistColorBackdrop, catalogID: standard.catalogID,
            storefront: standard.storefront, frame: standard.frame, cropStyle: standard.cropStyle,
            metadataFetchedAt: standard.metadataFetchedAt)
        #expect(await load(standard, from: fixture.loader, width: 500)?.resource.kind == .artistStandard)
        #expect(await load(backdrop, from: fixture.loader, width: 500)?.resource.kind == .artistColorBackdrop)
        #expect(fixture.requests == 2)
    }

    @Test func standaloneTallReusesLegacyDiskBytesWithItsOwnPalette() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let old = fixture.resource(.albumTall)
        _ = try #require(await load(old, from: fixture.loader, width: 500))
        let updatedFrame = AppleArtworkFrame(template: old.frame.template, width: old.frame.width,
                                             height: old.frame.height, background: AppleArtworkColor(hex: "ffffff"),
                                             textColors: [], hasP3: false)
        let standalone = AppleArtworkResource(kind: .albumStaticTall, catalogID: old.catalogID,
            storefront: old.storefront, frame: updatedFrame, cropStyle: old.cropStyle, metadataFetchedAt: .now)
        let cached = try #require(await load(standalone, from: fixture.newLoader(), width: 500, online: false))
        #expect(cached.cacheState == .disk)
        #expect(cached.resource == standalone)
        #expect(fixture.requests == 1)
    }

    @Test func hostAndSigningChangesReuseBytesButImageVersionsRemainDistinct() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let original = fixture.resource(.albumTall, query: "?token=first&v=1")
        _ = try #require(await load(original, from: fixture.loader, width: 500))
        let rotated = fixture.resource(.albumTall, host: "is2-ssl.mzstatic.com", query: "?token=second&v=1")
        let reused = try #require(await load(rotated, from: fixture.newLoader(), width: 500, online: false))
        #expect(reused.resource == rotated)
        #expect(reused.cacheState == .disk)
        #expect(fixture.requests == 1)
        let versioned = fixture.resource(.albumTall, query: "?token=second&v=2")
        #expect(await load(versioned, from: fixture.newLoader(), width: 500, online: false) == nil)
        #expect(await load(versioned, from: fixture.newLoader(), width: 500) != nil)
        #expect(fixture.requests == 2)
    }

    @Test func aCorruptReplacementDoesNotReplaceTheLastVerifiedImage() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let old = fixture.resource(.albumTall)
        _ = try #require(await load(old, from: fixture.loader, width: 500))
        let broken = fixture.resource(.albumTall, response: .corruptImage)
        let newLoader = fixture.newLoader()
        let retained = await newLoader.firstImage(in: .init(resources: [.albumTall: broken]), order: [.albumTall],
                                                   displayWidth: 500, scale: 2, allowNetwork: true) { nil }
        #expect(retained?.resource == old)
        let updated = fixture.resource(.albumTall, response: .brightTop)
        let replacement = await newLoader.firstImage(in: .init(resources: [.albumTall: updated]), order: [.albumTall],
                                                      displayWidth: 500, scale: 2, allowNetwork: true) { nil }
        #expect(replacement?.resource == updated)
        #expect(replacement?.topBackground == AppleArtworkColor(hex: "ffffff"))
        let offline = await fixture.newLoader().firstImage(in: .init(resources: [.albumTall: broken]), order: [.albumTall],
                                                           displayWidth: 500, scale: 2, allowNetwork: false) { nil }
        #expect(offline?.resource == updated)
        #expect(fixture.requests == 3)
    }

    @Test func refreshedMetadataUsesTheValidatorAndRetainsBytesOnNotModified() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let original = fixture.resource(.albumTall, response: .revalidate)
        let downloaded = try #require(await load(original, from: fixture.loader, width: 500))
        let refreshed = fixture.resource(.albumTall, response: .revalidate)
        let revalidated = try #require(await load(refreshed, from: fixture.newLoader(), width: 500))
        #expect(revalidated.cacheState == .disk)
        #expect(revalidated.verifiedAt.timeIntervalSince(downloaded.verifiedAt).magnitude < 2)
        #expect(fixture.requests == 2)
        #expect(await load(refreshed, from: fixture.newLoader(), width: 500) != nil)
        #expect(fixture.requests == 2)
    }

    @Test func clearingArtworkDoesNotLetAnEarlierDownloadRepopulateIt() async throws {
        let fixture = try ArtworkFixture()
        defer { fixture.remove() }
        let old = fixture.resource(.artistStandard)
        _ = try #require(await load(old, from: fixture.loader, width: 500))
        #expect(await fixture.loader.diskBytes() > 0)
        let slow = fixture.resource(.artistSquare, response: .slow)
        let downloading = Task { await load(slow, from: fixture.loader, width: 500) }
        try await Task.sleep(for: .milliseconds(80))
        await fixture.loader.clearDiskCache()
        #expect(await downloading.value == nil)
        #expect(await fixture.loader.diskBytes() == 0)
        #expect(await load(old, from: fixture.loader, width: 500, online: false) == nil)
    }

    private nonisolated func load(_ resource: AppleArtworkResource, from loader: AppleImmersiveImageLoader,
                                  width: CGFloat, online: Bool = true) async -> LoadedAppleArtwork? {
        if case .image(let image) = await loader.image(for: resource, displayWidth: width, scale: 2, allowNetwork: online) {
            return image
        }
        return nil
    }
}

private nonisolated final class ArtworkFixture: Sendable {
    enum Response: String { case valid, corruptImage, missing, serverError, slow, brightTop, revalidate }
    let directory: URL
    let id = UUID().uuidString
    let session: URLSession
    let loader: AppleImmersiveImageLoader

    init() throws {
        directory = URL.temporaryDirectory.appendingPathComponent("LumaAppleArtwork-\(id)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ArtworkFixtureProtocol.self]
        config.urlCache = nil
        session = URLSession(configuration: config)
        loader = AppleImmersiveImageLoader(session: session, directory: directory)
    }

    var requests: Int { ArtworkFixtureProtocol.requests.withLock { $0[id, default: 0] } }

    func newLoader() -> AppleImmersiveImageLoader {
        AppleImmersiveImageLoader(session: session, directory: directory)
    }

    func remove() {
        session.invalidateAndCancel()
        _ = ArtworkFixtureProtocol.requests.withLock { $0.removeValue(forKey: id) }
        try? FileManager.default.removeItem(at: directory)
    }

    func resource(_ kind: AppleArtworkKind, response: Response = .valid,
                  host: String = "is1-ssl.mzstatic.com", query: String = "") -> AppleArtworkResource {
        let tall = kind.isAlbumTall
        let dimensions = tall ? "tall" : "square"
        let url = "https://\(host)/image/thumb/\(id)/\(response.rawValue)/\(dimensions)/{w}x{h}bb.{f}\(query)"
        return .init(kind: kind, catalogID: "100", storefront: "us",
                     frame: .init(template: url, width: 48, height: tall ? 64 : 48,
                                  background: nil, textColors: [], hasP3: false),
                     cropStyle: nil, metadataFetchedAt: .now)
    }
}

private nonisolated final class ArtworkFixtureProtocol: URLProtocol, @unchecked Sendable {
    static let requests = Mutex<[String: Int]>([:])
    private let stopped = Mutex(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let path = url.pathComponents
        Self.requests.withLock { $0[path[3], default: 0] += 1 }
        let fixture = ArtworkFixture.Response(rawValue: path[4])
        let tag = "\"fixture-v1\""
        let notModified = fixture == .revalidate && request.value(forHTTPHeaderField: "If-None-Match") == tag
        DispatchQueue.global().asyncAfter(deadline: .now() + (fixture == .slow ? 0.35 : 0)) { [weak self] in
            guard let self, !stopped.withLock({ $0 }) else { return }
            let status = notModified ? 304 : (fixture == .missing ? 410 : (fixture == .serverError ? 503 : 200))
            let data = fixture == .corruptImage ? Data("bad png".utf8) : Self.image(tall: path[5] == "tall", brightTop: fixture == .brightTop)
            var headers = ["Content-Type": "image/png"]
            if fixture == .revalidate { headers["ETag"] = tag }
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                           headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !notModified { client?.urlProtocol(self, didLoad: data) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        stopped.withLock { $0 = true }
    }

    private static func image(tall: Bool, brightTop: Bool) -> Data {
        let context = CGContext(data: nil, width: 48, height: tall ? 64 : 48, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        if brightTop {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 48, width: 48, height: 16))
        }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}
