// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Synchronization
import Testing
@testable import Luma

@Suite("Verified Apple Music artist identity")
struct AppleArtistMatchTests {
    init() { enableAppleLookupForTests() }

    @Test func releaseEvidenceRequiresTheRightArtistEditionAndDate() {
        let local = AppleAlbumMatch(title: "Second Album", artist: "소연", edition: "Deluxe", year: 2020, trackCount: 10)
        let candidates: [AppleMusicArtworkProvider.AlbumCandidate] = [
            .init(collectionId: 100, collectionName: "Second Album (Deluxe)", artistName: "Soyeon",
                  trackCount: 10, releaseDate: "2020-01-01", artistId: 10),
            .init(collectionId: 200, collectionName: "Second Album (Deluxe)", artistName: "Soyeon",
                  trackCount: 10, releaseDate: "2009-01-01", artistId: 20),
            .init(collectionId: 300, collectionName: "Second Album", artistName: "Soyeon",
                  trackCount: 10, releaseDate: "2020-01-01", artistId: 30),
            .init(collectionId: 400, collectionName: "Second Album (Deluxe)", artistName: "Somebody Else",
                  trackCount: 10, releaseDate: "2020-01-01", artistId: 40),
        ]
        let matches = AppleMusicArtworkProvider.artistReleaseEvidence(local, names: ["소연", "soyeon"], candidates: candidates)
        #expect(matches.map(\.id) == ["10"])
    }

    @Test func chartEvidenceChecksDurationAndTheSameRelease() {
        let chart = AppleArtworkCatalogEntry.ChartTrack(title: "First Track", album: "Debut", durationMS: 180_000, position: 1)
        #expect(AppleArtistMatch.matchedChartTrack(.init(title: "First Track", album: "Debut", durationMS: 180_500), chart: chart))
        #expect(!AppleArtistMatch.matchedChartTrack(.init(title: "First Track", album: "Debut (Live)", durationMS: 180_500), chart: chart))
        #expect(!AppleArtistMatch.matchedChartTrack(.init(title: "First Track", album: "Debut", durationMS: 181_000), chart: chart))
    }

    @Test func appleLinkMustIdentifyAnArtistOnTheUsableStorefrontHost() throws {
        let artistID = AppleArtistMatch.MusicBrainzEvidence.artistID
        #expect(artistID(try #require(URL(string: "https://music.apple.com/us/artist/artist-name/10"))) == "10")
        #expect(artistID(try #require(URL(string: "https://music.apple.com/kr/artist/10"))) == "10")
        #expect(artistID(try #require(URL(string: "https://music.apple.com/us/album/title/10"))) == nil)
        #expect(artistID(try #require(URL(string: "https://music.apple.com.example.org/us/artist/10"))) == nil)
    }

    @Test func nameOnlyAndIndistinguishableReleasesDoNotBind() async {
        let fixture = ArtistLookupFixture(mode: "ambiguous")
        defer { fixture.remove() }
        let provider = fixture.provider()
        var match = fixture.match
        match.albums = []
        #expect(await provider.artistArtwork(match: match, allowNetwork: true) { _ in nil } == nil)
        #expect(fixture.paths.isEmpty)
        #expect(await provider.artistArtwork(match: fixture.match, allowNetwork: true) { _ in nil } == nil)
        #expect(fixture.paths == ["/search", "/search"])
        #expect(await fixture.provider().artistArtwork(match: fixture.match, allowNetwork: false) { _ in nil } == nil)
    }

    @Test func matchedIdentitySurvivesNewProviderAndIsScopedToTheLocalArtist() async throws {
        let fixture = ArtistLookupFixture(mode: "matched")
        defer { fixture.remove() }
        let match = fixture.match
        let resolved = try #require(await fixture.provider().artistArtwork(match: match, allowNetwork: true) { _ in nil })
        #expect(resolved[.artistStandard]?.catalogID == "10")
        #expect(fixture.paths == ["/search", "/search", "/\(fixture.storefront)/artist/10"])
        let cachedProvider = fixture.provider()
        let offline = await cachedProvider.artistArtwork(match: match, allowNetwork: false) { _ in nil }
        #expect(offline == resolved)
        let forced = await cachedProvider.artistArtwork(match: match, allowNetwork: true, forceRefresh: true) { _ in nil }
        #expect(forced?[.artistStandard]?.catalogID == "10")
        #expect(fixture.paths.filter { $0 == "/search" }.count == 2)
        let sameName = AppleArtistMatch(localIdentity: "another-server|artist", name: match.name, albums: [], tracks: [])
        #expect(await cachedProvider.artistArtwork(match: sameName, allowNetwork: false) { _ in nil } == nil)
        var differentBrainzIdentity = match
        differentBrainzIdentity.musicBrainzID = UUID()
        #expect(await cachedProvider.artistArtwork(match: differentBrainzIdentity, allowNetwork: false) { _ in nil } == nil)
    }

    @Test func aVerifiedMusicBrainzLinkCanBindAnArtistWithoutLocalReleaseEvidence() async throws {
        let fixture = ArtistLookupFixture(mode: "linked")
        defer { fixture.remove() }
        let mbid = UUID()
        let match = AppleArtistMatch(localIdentity: "server|artist", name: "소연", musicBrainzID: mbid, albums: [], tracks: [])
        let catalog = try #require(await fixture.provider().artistArtwork(match: match, allowNetwork: true) { id in
            guard id == mbid else { return nil }
            return .init(names: ["Soyeon"], appleArtistID: "10")
        })
        #expect(catalog[.artistStandard]?.catalogID == "10")
        #expect(fixture.paths == ["/\(fixture.storefront)/artist/10"])
    }

    @Test func motionSourcesReuseTheVerifiedPageAndRefreshAfterRestart() async throws {
        let fixture = ArtistLookupFixture(mode: "motion")
        defer { fixture.remove() }
        let provider = fixture.provider()
        let artistPath = "/\(fixture.storefront)/artist/10"
        let catalog = try #require(await provider.artistArtwork(match: fixture.match, allowNetwork: true) { _ in nil })
        let identity = try #require(catalog.motionCatalog)
        let phone = MotionArtworkSelection.artist(identity, wide: false)
        let landscape = MotionArtworkSelection.artist(identity, wide: true)
        #expect(await provider.motionURLs(for: phone).map(\.lastPathComponent) == ["full.m3u8", "wide.m3u8"])
        #expect(fixture.paths.filter { $0 == artistPath }.count == 1)

        let relaunched = fixture.provider()
        let offlineCatalog = await relaunched.artistArtwork(match: fixture.match, allowNetwork: false) { _ in nil }
        #expect(offlineCatalog?.motionURLs.isEmpty == true)
        #expect(fixture.paths.filter { $0 == artistPath }.count == 1)
        async let phoneURLs = relaunched.motionURLs(for: phone)
        async let landscapeURLs = relaunched.motionURLs(for: landscape)
        let (phoneResult, landscapeResult) = await (phoneURLs, landscapeURLs)
        #expect(phoneResult.map(\.lastPathComponent) == ["full.m3u8", "wide.m3u8"])
        #expect(landscapeResult.map(\.lastPathComponent) == ["wide.m3u8", "full.m3u8"])
        #expect(fixture.paths.filter { $0 == artistPath }.count == 2)
    }
}

private nonisolated struct ArtistLookupFixture {
    let storefront: String
    let directory: URL
    let session: URLSession

    init(mode: String) {
        storefront = mode + "-" + UUID().uuidString.lowercased()
        directory = URL.temporaryDirectory.appendingPathComponent("LumaArtist-" + storefront, isDirectory: true)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ArtistLookupProtocol.self]
        session = URLSession(configuration: config)
    }

    var paths: [String] { ArtistLookupProtocol.paths.withLock { $0[storefront, default: []] } }

    var match: AppleArtistMatch {
        .init(localIdentity: "server|artist", name: "Shared Name", albums: [
            .init(title: "First Album", artist: "Shared Name", year: 2018, trackCount: 10),
            .init(title: "Second Album", artist: "Shared Name", year: 2020, trackCount: 10),
        ], tracks: [])
    }

    func provider() -> AppleMusicArtworkProvider {
        .init(session: session, storefront: storefront, directory: directory)
    }

    func remove() {
        session.invalidateAndCancel()
        _ = ArtistLookupProtocol.paths.withLock { $0.removeValue(forKey: storefront) }
        try? FileManager.default.removeItem(at: directory)
    }
}

private nonisolated final class ArtistLookupProtocol: URLProtocol, @unchecked Sendable {
    static let paths = Mutex<[String: [String]]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let search = url.path == "/search"
        let storefront = items.first(where: { $0.name == "country" })?.value ?? url.pathComponents[1]
        Self.paths.withLock { $0[storefront, default: []].append(url.path) }
        let body: String
        if search {
            let first = items.first(where: { $0.name == "term" })?.value?.contains("First Album") == true
            let title = first ? "First Album" : "Second Album"
            let year = first ? 2018 : 2020
            let namesakeYear = storefront.hasPrefix("ambiguous") || first ? year : 1991
            body = """
            {"results":[
            {"collectionId":101,"collectionName":"\(title)","artistName":"Shared Name","trackCount":10,"releaseDate":"\(year)-01-01","artistId":10},
            {"collectionId":202,"collectionName":"\(title)","artistName":"Shared Name","trackCount":10,"releaseDate":"\(namesakeYear)-01-01","artistId":20}
            ]}
            """
        } else {
            let id = url.lastPathComponent
            body = """
            <script id="serialized-server-data">{"data":[{
            "intent":{"contentDescriptor":{"kind":"artist","identifiers":{"storeAdamID":\(id)}}},
            "data":{"sections":[{"items":[{
              "artwork":{"dictionary":{"width":48,"height":48,"url":"https://is1-ssl.mzstatic.com/image/thumb/artist/{w}x{h}bb.{f}"}},
              "wideVideoArtwork":{"dictionary":{
                "motionArtistFullscreen16x9":{"video":"https://mvod.itunes.apple.com/example/full.m3u8"},
                "motionArtistWide16x9":{"video":"https://mvod.itunes.apple.com/example/wide.m3u8"}
              }}
            }]}]}
            }]}</script>
            """
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
