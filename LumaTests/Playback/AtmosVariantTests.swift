// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import SwiftSonic
import Testing
@testable import Luma

@Suite("Logical Atmos albums and playback identities", .serialized)
@MainActor
struct AtmosVariantTests {
    private func song(_ id: String, title: String = "Billie Jean", album: String = "Thriller",
                      albumID: String = "stereo", artist: String = "Michael Jackson", duration: Double = 294,
                      mbid: String? = nil, artistID: String? = nil, comment: String? = nil,
                      isOriginalAudio: Bool? = nil) -> DisplayableSong {
        DisplayableSong(id: id, title: title, artist: artist, albumId: albumID, albumName: album,
                        artistId: artistID ?? artist, duration: duration, trackNumber: 1, coverArtId: "cover-" + albumID,
                        audioFormat: "M4A", contentType: "audio/mp4", channelCount: 2,
                        comment: comment, musicBrainzRecordingID: mbid, isOriginalAudio: isOriginalAudio)
    }
    private func album(_ id: String, name: String, artist: String = "Michael Jackson", songs: [DisplayableSong] = []) -> AlbumID3 {
        AlbumID3(id: id, name: name, songCount: songs.count, duration: 294, artist: artist,
                 artistId: artist, coverArt: "cover-" + id, song: songs.map { $0.asSong() })
    }

    @Test func sameAlbumFormatsShareOneRowButKeepTheirPlaybackIDs() {
        let title = "We Are The World (feat. Al Jarreau, Anita Pointer)"
        let original = song("stereo", title: title, album: "We Are The World - Single", albumID: "single", artist: "U.S.A. for Africa", duration: 420)
        let alternate = song("spatial", title: title, album: "We Are The World - Single", albumID: "single", artist: "USA for Africa", duration: 420, comment: "Dolby Atmos")
        let duplicate = song("spatial-copy", title: title, album: "We Are The World - Single", albumID: "single", artist: "USA for Africa", duration: 420, comment: "Dolby Atmos")
        let catalogue = AtmosVariantCatalogue(songs: [alternate, original, duplicate])
        #expect(catalogue.preferred(for: original)?.id == "spatial")
        #expect(AtmosVariantCatalogue.presentedSongs([alternate, original, duplicate, original]).map(\.id) == [original.id])
        #expect(catalogue.songsByID.count == 3)
    }

    @Test func repeatedAlbumOccurrencesAndDifferentVersionsKeepTheirRows() {
        let original = song("s")
        let repeated = DisplayableSong(id: "a", title: original.title, artist: original.artist,
            albumId: original.albumId, albumName: original.albumName, duration: original.duration,
            trackNumber: 2, audioFormat: "m4a", contentType: "audio/mp4", comment: "Dolby Atmos")
        let live = song("live", title: "Billie Jean (Live)", comment: "Dolby Atmos")
        let otherArtist = DisplayableSong(id: "other", title: original.title, artist: "Other Artist",
            albumId: original.albumId, albumName: original.albumName, duration: original.duration,
            audioFormat: "m4a", contentType: "audio/mp4", comment: "Dolby Atmos")
        #expect(AtmosVariantCatalogue.presentedSongs([original, repeated, live, otherArtist]).map(\.id) == ["s", "a", "live", "other"])
    }

    @Test func pairsOnlyExactSuffixSameArtistAndUniqueBase() {
        let base = album("s", name: "Dangerous")
        let atmos = album("a", name: "Dangerous (dOlBy AtMoS)  ")
        let foreign = album("other", name: "Dangerous (Dolby Atmos)", artist: "Other Artist")
        let only = album("only", name: "HIStory (Dolby Atmos)")
        let remaster = album("remaster", name: "Dangerous (Remastered)")
        #expect(AtmosAlbumPolicy.presented([atmos, base, foreign, only, remaster]).map(\.id) == ["s", "other", "only", "remaster"])
        #expect(AtmosAlbumPolicy.presented([atmos]).map(\.id) == ["a"])
        #expect(AtmosAlbumPolicy.presented([atmos], catalog: [base]).first?.id == "s")
        #expect(AtmosAlbumPolicy.presented([base, album("s2", name: "Dangerous"), atmos]).count == 3)
        #expect(AtmosAlbumPolicy.baseName("Dangerous (Dolby Atmos) Bonus") == "Dangerous (Dolby Atmos) Bonus")
    }

    @Test(arguments: ["Michael Jackson's The Dolby Atmos", "Michael Jackson's The Dolby Atmos Collection",
                      "The Essential [DOLBY ATMOS]", "The Essential - Dolby Atmos"])
    func dedicatedAtmosCollectionsSupplyAudioWithoutMergingAlbums(_ name: String) {
        let original = song("s")
        let alternate = song("a", album: name, albumID: "collection")
        let albums = [album("stereo", name: "Thriller"), album("collection", name: name)]
        #expect(AtmosAlbumPolicy.isAtmos(name))
        #expect(AtmosVariantCatalogue(songs: [original, alternate], albums: albums).preferred(for: original) == alternate)
        #expect(AtmosAlbumPolicy.presented(albums).map(\.id) == ["stereo", "collection"])
        #expect(AudioQualityClassifier.requiresSystemPlayer(alternate))
        #expect(AudioQualityClassifier.shouldSkipTranscoding(alternate))
    }

    @Test func duplicateCollectionsMatchDeterministicallyWithoutMixingOtherVersions() {
        let name = "Michael Jackson's The Dolby Atmos"
        let original = song("s")
        let alternate = song("a", album: name, albumID: "collection")
        let duplicate = song("b", album: "Michael Jackson's The Dolby Atmos Collection", albumID: "other")
        #expect(AtmosVariantCatalogue(songs: [original, alternate, duplicate]).preferred(for: original) == alternate)
        #expect(AtmosVariantCatalogue(songs: [duplicate, alternate, original]).preferred(for: original) == alternate)
        #expect(!AtmosVariantCatalogue.compatible(original, song("a", title: "Billie Jean (Live)", album: name)))
        #expect(!AtmosVariantCatalogue.compatible(original, song("a", album: name, artist: "Other Artist")))
        #expect(!AtmosAlbumPolicy.isAtmos("Dolby Atmosphere"))
        #expect(!AtmosAlbumPolicy.isAtmos("NotDolby Atmos"))
    }

    @Test func prefersSameAlbumBeforeRecordingIDOnACompilation() {
        let original = song("s", mbid: "recording")
        let paired = song("a", album: "Thriller (Dolby Atmos)", albumID: "atmos")
        let compilation = song("c", album: "The Essential (Dolby Atmos)", albumID: "comp", mbid: "recording")
        let catalog = AtmosVariantCatalogue(songs: [original, paired, compilation], albums: [
            album("stereo", name: "Thriller"), album("atmos", name: "Thriller (Dolby Atmos)")
        ])
        #expect(catalog.preferred(for: original)?.id == "a")
    }

    @Test func compilationMatchingPrefersRecordingIdentityButDoesNotRequireIt() {
        let original = song("s", mbid: "r")
        let exact = song("a", album: "The Essential (Dolby Atmos)", mbid: "r")
        let unknown = song("b", album: "HIStory (Dolby Atmos)")
        #expect(AtmosVariantCatalogue(songs: [original, exact, unknown]).preferred(for: original)?.id == "a")
        let originalWithoutID = song("s")
        #expect(AtmosVariantCatalogue(songs: [originalWithoutID, exact, unknown]).preferred(for: originalWithoutID)?.id == "a")
        #expect(AtmosVariantCatalogue(songs: [original, song("different-mix", album: "The Essential (Dolby Atmos)", mbid: "different")]).preferred(for: original)?.id == "different-mix")
    }

    @Test func sameNamedArtistMatchesDespiteSeparateArtistAndMixRecordingIDs() {
        let original = song("s", mbid: "stereo-recording", artistID: "artist-stereo")
        let spatial = song("a", artist: " MICHAEL  JACKSON ", duration: 298,
                           mbid: "atmos-recording", artistID: "artist-atmos", comment: "Dolby Atmos")
        #expect(AtmosVariantCatalogue.compatible(original, spatial))
        #expect(AtmosVariantCatalogue(songs: [original, spatial]).preferred(for: original) == spatial)
        #expect(!AtmosVariantCatalogue.isAtmos(song("converted", comment: "Dolby Atmos", isOriginalAudio: false)))
    }

    @Test(arguments: ["Billie Jean (Dolby Atmos)", "Billie Jean [Dolby Atmos]", "Billie Jean (Atmos Mix)",
                      "Billie Jean - Dolby Atmos", "Billie Jean — Atmos Version"])
    func trackDeliveryLabelsMatchWithoutAnAtmosAlbumName(_ title: String) {
        let original = song("s")
        let spatial = song("a", title: title)
        #expect(AtmosVariantCatalogue(songs: [original, spatial]).preferred(for: original) == spatial)
    }

    @Test func closestDurationWinsAndDownloadedDuplicatesRemainStable() {
        let original = song("s")
        let farther = song("a", album: "The Essential (Dolby Atmos)", duration: 298)
        let closer = song("z", album: "HIStory (Dolby Atmos)", duration: 294.25)
        #expect(AtmosVariantCatalogue(songs: [original, farther, closer]).preferred(for: original) == closer)
        var local = song("z", album: "Thriller (Dolby Atmos)")
        local.isDownloaded = true
        let remote = song("a", album: "Thriller (Dolby Atmos)")
        #expect(AtmosVariantCatalogue(songs: [remote, original, local]).preferred(for: original) == local)
    }

    /// ±5 s of the stereo length (294 s); an unknown length does not match.
    @Test(arguments: [(289.0, true), (294.0, true), (299.0, true), (299.5, false),
                      (288.5, false), (330.0, false), (0.0, false)])
    func lengthDecidesAMatch(_ duration: Double, _ matches: Bool) {
        let candidate = song("a", album: "The Essential (Dolby Atmos)", duration: duration)
        #expect(AtmosVariantCatalogue.compatible(song("s"), candidate) == matches)
    }

    @Test(arguments: ["Billie Jean (Live)", "Billie Jean (Radio Edit)", "Billie Jean (Remix)", "Billie Jean (Instrumental)", "Billie Jean - Single Version"])
    func neverStripsRecordingVersions(_ title: String) {
        #expect(!AtmosVariantCatalogue.compatible(song("s"), song("a", title: title, album: "The Essential (Dolby Atmos)")))
    }

    @Test func differentPerformancesCannotMatchByTitleAndDurationAlone() {
        #expect(!AtmosVariantCatalogue.compatible(song("s"), song("a", album: "The Essential (Dolby Atmos)", artist: "Other Artist")))
        #expect(!AtmosVariantCatalogue.compatible(song("s", album: "Live at Wembley"), song("a", album: "The Essential (Dolby Atmos)")))
        #expect(!AtmosVariantCatalogue.compatible(song("s"), song("a", album: "The Remixes (Dolby Atmos)")))
        let live = song("live", album: "Live at Wembley")
        let studio = song("studio", album: "The Essential (Dolby Atmos)")
        let concert = song("concert", album: "Live at Wembley (Dolby Atmos)")
        #expect(AtmosVariantCatalogue(songs: [live, studio, concert]).preferred(for: live) == concert)
        #expect(AtmosVariantCatalogue(songs: [live, studio], storedMatches: [live.id: studio.id]).preferred(for: live) == nil)
        let original = song("s")
        let contextMatch = song("z", album: "The Essential (Dolby Atmos)")
        let differentContext = song("a", album: "The Remixes (Dolby Atmos)")
        #expect(AtmosVariantCatalogue(songs: [original, differentContext, contextMatch]).preferred(for: original) == contextMatch)
    }

    private struct Fixture {
        let root: URL
        let defaults: UserDefaults
        let suite: String
        let model: ModelContainer
        let server: MockServerService
        let downloads: DownloadService
        let index: LibraryIndexService
        let settings: StreamingSettings
        let resolver: MediaResolver
        let sid: UUID
        func clean() { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    }
    private func fixture(atmosAlbumName: String = "Thriller (Dolby Atmos)",
                         persistedMatchingVersion: Int? = nil, alternateDuration: Double = 294) async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("downloads"), withIntermediateDirectories: true)
        let suite = "Luma.AtmosTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let model = try ModelContainer.luma(inMemory: true)
        let server = MockServerService()
        server.state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Test", baseURL: "https://music.example.invalid", username: "u"))
        let sid = try #require(server.state.activeServer?.id)
        server.credentials = ServerCredentials(password: "p", customHeaders: ["X-Test": "original-pair"])
        server.musicClient = SwiftSonicClient(configuration: ServerConfiguration(serverURL: URL(string: "https://music.example.invalid")!, username: "u", password: "p"),
            transport: StubHTTPTransport(outcome: .urlError(.unsupportedURL)), retryPolicy: .none)
        let downloads = DownloadService(serverService: server, modelContainer: model, toastService: ToastService(),
            journal: BackgroundDownloadJournal(directory: root.appendingPathComponent("journal")), storageDirectory: root)
        let index = LibraryIndexService(serverID: { server.state.activeServer?.id }, networkAvailable: { false }, directory: root, defaults: defaults)
        let original = song("s"), alternate = song("a", album: atmosAlbumName, albumID: "atmos", duration: alternateDuration)
        let albums = [album("stereo", name: "Thriller", songs: [original]), album("atmos", name: atmosAlbumName, songs: [alternate])]
        let snapshot = LibraryIndexService.Snapshot(artists: [], albums: albums.map {
            .init(id: $0.id, name: $0.name, artist: $0.artist, coverArtId: $0.coverArt)
        }, playlists: [], songs: [original, alternate], date: Date(), albumCatalog: albums,
            atmosMatches: persistedMatchingVersion.map { _ in [:] }, atmosMatchingVersion: persistedMatchingVersion)
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("\(sid).json"))
        #expect(await index.ensureIndexedAndWait(using: SearchLibraryStub()))
        let settings = StreamingSettings(defaults: defaults)
        let resolver = MediaResolver(downloadService: downloads, cacheService: MockCacheService(), serverService: server,
            serverState: server.state, streamingSettings: settings, libraryIndex: index)
        return Fixture(root: root, defaults: defaults, suite: suite, model: model, server: server,
                       downloads: downloads, index: index, settings: settings, resolver: resolver, sid: sid)
    }

    @Test func albumBadgeIgnoresPlaybackToggleAndRespectsSourceAvailability() async throws {
        let f = try await fixture(); defer { f.clean() }
        let vm = AlbumDetailViewModel(albumId: "stereo", libraryService: SearchLibraryStub(),
            downloadService: f.downloads, toastService: ToastService(), serverState: f.server.state,
            libraryIndex: f.index, streamingSettings: f.settings)
        let original = song("s")
        vm.songs = [original]
        f.settings.preferDolbyAtmos = false
        #expect(vm.audioQualities.contains(.dolbyAtmos))
        #expect(vm.atmosAlternativeIDs(for: [original]) == ["a"])
        let stereoSource = try await f.resolver.resolve(songId: original.id, serverId: f.sid, song: original)
        #expect(stereoSource.playbackSong == nil)
        f.settings.preferDolbyAtmos = true
        #expect(vm.audioQualities.contains(.dolbyAtmos))
        f.settings.preferDolbyAtmos = false
        #expect(vm.audioQualities.contains(.dolbyAtmos))
        let live = song("live", album: "Live at Wembley")
        #expect(!vm.audioQualities(for: [live]).contains(.dolbyAtmos))
        f.server.state.isCellularConnection = true
        f.settings.allowDolbyAtmosOverCellular = false
        #expect(!vm.audioQualities.contains(.dolbyAtmos))
        f.settings.allowDolbyAtmosOverCellular = true
        #expect(vm.audioQualities.contains(.dolbyAtmos))
        f.server.state.isOnline = false
        await vm.refreshLocalAtmosAvailability(for: [original])
        #expect(!vm.audioQualities.contains(.dolbyAtmos))
    }

    @Test func oldMatchingIndexRebuildsWithTheNewDurationTolerance() async throws {
        let f = try await fixture(persistedMatchingVersion: 2, alternateDuration: 298)
        defer { f.clean() }
        #expect(f.index.preferredAtmosSong(for: song("s"), serverId: f.sid)?.id == "a")
        f.settings.preferDolbyAtmos = true
        let source = try await f.resolver.resolve(songId: "s", serverId: f.sid, song: song("s"))
        #expect(source.playbackSong?.id == "a")
    }

    @Test func downloadPreferenceIsIndependentOfPlaybackQualityAndAccountScoped() async throws {
        let f = try await fixture(); defer { f.clean() }
        let original = song("s")
        #expect(await f.resolver.preferredAtmosDownloadSong(for: original, serverId: f.sid) == nil)
        f.settings.preferDolbyAtmosDownload = true
        f.settings.preferDolbyAtmos = false
        f.settings.losslessAudioEnabled = false
        f.settings.downloadFormat = .aac128
        let variant = try #require(await f.resolver.preferredAtmosDownloadSong(for: original, serverId: f.sid))
        #expect(variant.id == "a")
        #expect(await f.resolver.preferredAtmosDownloadSong(for: variant, serverId: f.sid) == variant)
        #expect(await f.resolver.preferredAtmosDownloadSong(for: song("missing", title: "No match"), serverId: f.sid) == nil)
        #expect(await f.resolver.preferredAtmosDownloadSong(for: original, serverId: UUID()) == nil)
        f.settings.preferDolbyAtmosDownload = false
        #expect(await f.resolver.preferredAtmosDownloadSong(for: variant, serverId: f.sid) == nil)
    }

    @Test func persistedIndexMergesSearchAndSelectsAutomaticallyPerAccount() async throws {
        let f = try await fixture(); defer { f.clean() }
        #expect(f.index.search(query: "Thriller").albums.map(\.id) == ["stereo"])
        #expect(f.index.preferredAtmosSong(for: song("s"), serverId: f.sid)?.id == "a")
        // A stale override from the retired manual picker no longer changes selection…
        f.defaults.set(["s": ""], forKey: "luma.atmos.matches.\(f.sid)")
        let restored = LibraryIndexService(serverID: { f.server.state.activeServer?.id }, networkAvailable: { false }, directory: f.root, defaults: f.defaults)
        #expect(await restored.ensureIndexedAndWait(using: SearchLibraryStub()))
        #expect(restored.preferredAtmosSong(for: song("s"), serverId: f.sid)?.id == "a")
        // …and the one-time cleanup removes it.
        LibraryIndexService.retireManualAtmosSelections(defaults: f.defaults)
        #expect(f.defaults.dictionary(forKey: "luma.atmos.matches.\(f.sid)") == nil)
        f.server.state.activeServer = ServerSnapshot(from: ServerConfig(displayName: "Other", baseURL: "https://other.invalid", username: "u"))
        #expect(restored.preferredAtmosSong(for: song("s"), serverId: f.sid) == nil)
    }

    @Test(arguments: ["Thriller (Dolby Atmos)", "Michael Jackson's The Dolby Atmos"])
    func preferenceUsesActualTrackRawStreamWithoutChangingDisplayIdentity(_ albumName: String) async throws {
        let f = try await fixture(atmosAlbumName: albumName, persistedMatchingVersion: 1); defer { f.clean() }
        #expect(f.settings.dolbyAtmosMode == .automatic)
        #expect(f.settings.permitsSpatialAudio)
        #expect(f.settings.dolbyAtmosMode.prefersAtmosVariant(routeSupportsSpatialAudio: true))
        #expect(!f.settings.dolbyAtmosMode.prefersAtmosVariant(routeSupportsSpatialAudio: false))
        #expect(!f.settings.preferDolbyAtmos)
        f.settings.wifiFormat = .aac128
        f.settings.preferDolbyAtmos = true
        let original = song("s")
        let source = try await f.resolver.resolve(songId: original.id, serverId: f.sid, song: original)
        #expect(source.playbackSong?.id == "a")
        #expect(source.customHeaders["X-Test"] == "original-pair")
        let query = URLComponents(url: source.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first { $0.name == "id" }?.value == "a")
        #expect(query.first { $0.name == "format" }?.value == "raw")
        #expect(!query.contains { $0.name == "maxBitRate" })
        #expect(original.id == "s" && original.coverArtId == "cover-stereo")
        #expect(AudioQualityClassifier.requiresSystemPlayer(try #require(source.playbackSong)))
        #expect(StreamingSettings(defaults: f.defaults).preferDolbyAtmos)
        f.settings.preferDolbyAtmos = false
        #expect(!f.settings.permitsSpatialAudio)
        let stereo = try await f.resolver.resolve(songId: "s", serverId: f.sid, song: original)
        #expect(stereo.playbackSong == nil)
        #expect(URLComponents(url: stereo.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value == "s")
    }

    @Test func cellularRestrictionFallsBackWithoutDisablingWiFiAtmos() async throws {
        let f = try await fixture(); defer { f.clean() }
        f.settings.preferDolbyAtmos = true
        f.settings.allowDolbyAtmosOverCellular = false
        #expect(!StreamingSettings(defaults: f.defaults).allowDolbyAtmosOverCellular)
        f.server.state.isCellularConnection = true
        let cellular = try await f.resolver.resolve(songId: "s", serverId: f.sid, song: song("s"))
        #expect(cellular.playbackSong == nil)
        #expect(URLComponents(url: cellular.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value == "s")
        let atmos = song("a", album: "Thriller (Dolby Atmos)", albumID: "atmos")
        do {
            _ = try await f.resolver.resolve(songId: "a", serverId: f.sid, song: atmos)
            Issue.record("A Dolby-only remote track bypassed cellular restriction")
        } catch LumaError.dolbyAtmosCellularRestricted {}
        f.server.state.isCellularConnection = false
        let wifi = try await f.resolver.resolve(songId: "s", serverId: f.sid, song: song("s"))
        #expect(wifi.playbackSong?.id == "a")
    }

    @Test func cellularRestrictionStillAllowsDownloadedDolbyOriginal() async throws {
        let f = try await fixture(); defer { f.clean() }
        let context = ModelContext(f.model)
        try Data([1, 2, 3]).write(to: f.root.appendingPathComponent("downloads/a.m4a"))
        context.insert(DownloadedTrack(songId: "a", serverId: f.sid, filePath: "a.m4a", fileSize: 3,
            mimeType: "audio/mp4", isOriginalAudio: true, title: "Billie Jean", artist: "Michael Jackson",
            album: "Thriller (Dolby Atmos)", suffix: "m4a"))
        try context.save()
        f.settings.preferDolbyAtmos = true
        f.settings.allowDolbyAtmosOverCellular = false
        f.server.state.isCellularConnection = true
        let local = try await f.resolver.resolve(songId: "s", serverId: f.sid, song: song("s"))
        #expect(local.isLocal)
        #expect(local.playbackSong?.id == "a")
        let vm = AlbumDetailViewModel(albumId: "stereo", libraryService: SearchLibraryStub(),
            downloadService: f.downloads, toastService: ToastService(), serverState: f.server.state,
            libraryIndex: f.index, streamingSettings: f.settings)
        vm.songs = [song("s")]
        f.server.state.isOnline = false
        await vm.refreshLocalAtmosAvailability(for: vm.songs)
        #expect(vm.audioQualities.contains(.dolbyAtmos))
        try FileManager.default.removeItem(at: f.root.appendingPathComponent("downloads/a.m4a"))
        await vm.refreshLocalAtmosAvailability(for: vm.songs)
        #expect(!vm.audioQualities.contains(.dolbyAtmos))
    }

    @Test func albumDetailWarmsAStandaloneAtmosCollectionWithoutAddingItsTracks() async throws {
        let f = try await fixture(); defer { f.clean() }
        f.index.clear()
        let original = song("s")
        let collectionName = "Michael Jackson's The Dolby Atmos"
        let alternate = song("a", album: collectionName, albumID: "collection")
        let bonus = song("bonus", title: "Collection Exclusive", album: collectionName, albumID: "collection")
        let base = album("stereo", name: "Thriller", songs: [original])
        let collection = album("collection", name: collectionName, songs: [alternate, bonus])
        let foreign = album("foreign", name: "Other Dolby Atmos Collection", artist: "Other Artist")
        func response<T: Encodable>(_ value: T, key: String) throws -> Data {
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
            return try JSONSerialization.data(withJSONObject: ["subsonic-response": ["status": "ok", "version": "1.16.1", key: object]])
        }
        let artist = ArtistID3(id: "Michael Jackson", name: "Michael Jackson", album: [base, collection, foreign])
        f.server.musicClient = SwiftSonicClient(configuration: ServerConfiguration(serverURL: URL(string: "https://music.example.invalid")!, username: "u", password: "p"),
            transport: AtmosAlbumTransport(responses: ["stereo": try response(base, key: "album"), "collection": try response(collection, key: "album"), "artist": try response(artist, key: "artist")]), retryPolicy: .none)
        let library = LibraryService(serverService: f.server, modelContainer: f.model, downloadService: f.downloads,
                                     statsService: StatsService(modelContainer: f.model), libraryIndex: f.index)
        let detail = try await library.displayAlbum(id: "stereo")
        #expect(detail == base)
        #expect(detail.song?.map(\.id) == [original.id])
        #expect(!f.index.hasUsableIndex)
        #expect(f.index.preferredAtmosSong(for: original, serverId: f.sid) == alternate)
        f.settings.preferDolbyAtmos = true
        let source = try await f.resolver.resolve(songId: original.id, serverId: f.sid, song: original)
        #expect(source.playbackSong == alternate)
        #expect(URLComponents(url: source.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value == alternate.id)
    }

    @Test func offlineUsesOriginalDownloadAndRejectsConvertedAtmosFile() async throws {
        let f = try await fixture(); defer { f.clean() }
        let context = ModelContext(f.model)
        for id in ["s", "a"] {
            try Data([1, 2, 3]).write(to: f.root.appendingPathComponent("downloads/\(id).m4a"))
            context.insert(DownloadedTrack(songId: id, serverId: f.sid, filePath: "\(id).m4a", fileSize: 3,
                mimeType: "audio/mp4", isOriginalAudio: id == "s", title: "Billie Jean", artist: "Michael Jackson",
                album: id == "a" ? "Thriller (Dolby Atmos)" : "Thriller", suffix: "m4a"))
        }
        try context.save()
        f.server.state.isOnline = false
        f.settings.preferDolbyAtmos = true
        let fallback = try await f.resolver.resolve(songId: "s", serverId: f.sid, song: song("s"))
        #expect(fallback.url.lastPathComponent == "s.m4a")
        #expect(fallback.playbackSong == nil)
        let rows = try context.fetch(FetchDescriptor<DownloadedTrack>())
        let atmosRow = try #require(rows.first { $0.songId == "a" })
        atmosRow.isOriginalAudio = true
        try context.save()
        let spatial = try await f.resolver.resolve(songId: "s", serverId: f.sid, song: song("s"))
        #expect(spatial.url.lastPathComponent == "a.m4a")
        #expect(spatial.playbackSong?.id == "a")
        try FileManager.default.removeItem(at: spatial.url)
        let missing = try await f.resolver.resolve(songId: "s", serverId: f.sid, song: song("s"))
        #expect(missing.url.lastPathComponent == "s.m4a")
    }

    @Test func logicalOfflineAlbumPreservesExtraTracksAndSharedFilesOnRemoval() async throws {
        let f = try await fixture(); defer { f.clean() }
        let context = ModelContext(f.model)
        for (id, albumID) in [("s", "stereo"), ("extra", "atmos")] {
            try Data([1]).write(to: f.root.appendingPathComponent("downloads/\(id).m4a"))
            context.insert(DownloadedTrack(songId: id, serverId: f.sid, albumId: albumID,
                filePath: "\(id).m4a", fileSize: 1, mimeType: "audio/mp4", title: id))
        }
        context.insert(DownloadedAlbum(albumId: "stereo", serverId: f.sid, name: "Thriller", tracksCount: 2,
            totalTracksCount: 2, songIds: ["s", "extra"]))
        context.insert(DownloadedPlaylist(playlistId: "shared", serverId: f.sid, name: "Shared",
            tracksCount: 1, totalTracksCount: 1, songIds: ["extra"]))
        try context.save()
        let local = await f.downloads.localAlbumData(albumId: "stereo", serverId: f.sid)
        #expect(local?.songs.map(\.id) == ["s", "extra"])
        _ = await f.downloads.downloadedSongIds(serverId: f.sid)
        #expect(try ModelContext(f.model).fetch(FetchDescriptor<DownloadedAlbum>()).first?.tracksCount == 2)
        try await f.downloads.remove(songId: "s", serverId: f.sid)
        #expect(try ModelContext(f.model).fetch(FetchDescriptor<DownloadedAlbum>()).first?.tracksCount == 1)
        #expect(await f.downloads.localAlbumData(albumId: "stereo", serverId: f.sid)?.songs.map(\.id) == ["extra"])
        try await f.downloads.remove(albumId: "stereo", serverId: f.sid)
        #expect(await f.downloads.downloadedURL(forSongId: "s", serverId: f.sid) == nil)
        #expect(await f.downloads.downloadedURL(forSongId: "extra", serverId: f.sid) != nil)
    }

    @Test func backwardCompatibleSongDecodeAndMetadataRoundTrip() throws {
        var payload = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(song("s", mbid: "r"))) as? [String: Any])
        payload.removeValue(forKey: "musicBrainzRecordingID")
        payload.removeValue(forKey: "isOriginalAudio")
        let restored = try JSONDecoder().decode(DisplayableSong.self, from: JSONSerialization.data(withJSONObject: payload))
        #expect(restored.id == "s" && restored.musicBrainzRecordingID == nil)
        #expect(DisplayableSong(from: song("s", mbid: "r").asSong()).musicBrainzRecordingID == "r")
    }

    @Test func albumDetailCollapsesSameAlbumFormatsAndCorrectsTotals() async throws {
        let f = try await fixture(); defer { f.clean() }
        let title = "We Are The World (feat. Al Jarreau, Anita Pointer)"
        let original = song("stereo", title: title, album: "We Are The World - Single", albumID: "single", artist: "U.S.A. for Africa", duration: 420)
        let alternate = song("spatial", title: title, album: "We Are The World - Single", albumID: "single", artist: "USA for Africa", duration: 420, comment: "Dolby Atmos")
        let base = AlbumID3(id: "single", name: original.albumName!, songCount: 2, duration: 840,
            artist: original.artist, artistId: "artist-single", coverArt: "single-cover",
            song: [original.asSong(), alternate.asSong()])
        func response<T: Encodable>(_ value: T, key: String) throws -> Data {
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
            return try JSONSerialization.data(withJSONObject: ["subsonic-response": ["status": "ok", "version": "1.16.1", key: object]])
        }
        let artist = ArtistID3(id: "artist-single", name: "U.S.A. for Africa", album: [base])
        f.server.musicClient = SwiftSonicClient(configuration: ServerConfiguration(serverURL: URL(string: "https://music.example.invalid")!, username: "u", password: "p"),
            transport: AtmosAlbumTransport(responses: ["single": try response(base, key: "album"), "artist": try response(artist, key: "artist")]), retryPolicy: .none)
        let library = LibraryService(serverService: f.server, modelContainer: f.model, downloadService: f.downloads,
            statsService: StatsService(modelContainer: f.model), libraryIndex: f.index)
        let detail = try await library.displayAlbum(id: "single")
        #expect(detail.song?.map(\.id) == [original.id])
        #expect(detail.songCount == 1)
        #expect(detail.duration == 420)
        #expect(try await library.album(id: "single").song?.count == 2)
        #expect(f.index.preferredAtmosSong(for: original, serverId: f.sid)?.id == alternate.id)
    }

    @Test func detailCombinesUnequalAlbumsAndWarmsImmediatePlaybackWithoutFullIndex() async throws {
        let f = try await fixture(); defer { f.clean() }
        f.index.clear()
        let original = song("s"), stereoOnly = song("only", title: "Stereo Only")
        let alternate = song("a", album: "Thriller (Dolby Atmos)", albumID: "atmos")
        let extra = song("extra", title: "Bonus", album: "Thriller (Dolby Atmos)", albumID: "atmos")
        let base = album("stereo", name: "Thriller", songs: [original, stereoOnly])
        let spatial = album("atmos", name: "Thriller (Dolby Atmos)", songs: [alternate, extra])
        func response<T: Encodable>(_ value: T, key: String) throws -> Data {
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
            return try JSONSerialization.data(withJSONObject: ["subsonic-response": ["status": "ok", "version": "1.16.1", key: object]])
        }
        let artist = ArtistID3(id: "Michael Jackson", name: "Michael Jackson", album: [base, spatial])
        f.server.musicClient = SwiftSonicClient(configuration: ServerConfiguration(serverURL: URL(string: "https://music.example.invalid")!, username: "u", password: "p"),
            transport: AtmosAlbumTransport(responses: ["stereo": try response(base, key: "album"), "atmos": try response(spatial, key: "album"), "artist": try response(artist, key: "artist")]), retryPolicy: .none)
        let library = LibraryService(serverService: f.server, modelContainer: f.model, downloadService: f.downloads,
                                     statsService: StatsService(modelContainer: f.model), libraryIndex: f.index)
        let detail = try await library.displayAlbum(id: "atmos")
        #expect(detail.id == "stereo" && detail.name == "Thriller" && detail.coverArt == "cover-stereo")
        #expect(detail.song?.map(\.id) == ["s", "only", "extra"])
        #expect(detail.song?.last?.albumId == "atmos")
        #expect(detail.duration == base.duration + Int(extra.duration))
        #expect(try await library.album(id: "stereo").song?.map(\.id) == ["s", "only"])
        #expect(!f.index.hasUsableIndex)
        #expect(f.index.preferredAtmosSong(for: original, serverId: f.sid)?.id == "a")
        #expect(f.index.preferredAtmosSong(for: stereoOnly, serverId: f.sid) == nil)
    }

    @Test(arguments: ["Thriller (Dolby Atmos)", "Michael Jackson's The Dolby Atmos"])
    func playerKeepsVisibleAlbumAndQueueWhilePublishingActualAudioMetadata(_ albumName: String) async throws {
        let f = try await fixture(atmosAlbumName: albumName); defer { f.clean() }
        let engine = FakePlaybackEngine()
        let container = try AppContainer(inMemory: true, engine: engine)
        let original = song("s")
        let alternate = song("a", album: albumName, albumID: "atmos")
        let player = PlayerService(state: container.playerState, mediaResolver: f.resolver, serverService: f.server,
            sessionService: container.sessionService, artworkImageCache: container.artworkImageCache,
            lyricsService: container.lyricsService, libraryService: SearchLibraryStub(), cacheService: MockCacheService(),
            downloadService: f.downloads, cacheSettings: container.cacheSettings, streamingSettings: f.settings,
            replayGainSettings: container.replayGainSettings, crossfadeSettings: container.crossfadeSettings,
            gaplessSettings: container.gaplessSettings, toastService: container.toastService, statsService: container.statsService,
            listenBrainzService: container.listenBrainzService, engine: engine)
        container.playerState.queue = [original]
        let file = LumaTestResources.fixture("Fixtures/SilentMP3.mp3", sourceFile: #filePath)
        await player.startPlayback(song: original, source: .downloaded(file, playbackSong: alternate),
                                   serverId: f.sid, epoch: 0, preservePlayingState: false)
        #expect(container.playerState.currentTrack == original)
        #expect(container.playerState.queue == [original])
        #expect(container.playerState.currentPlaybackTrack == alternate)
        await player.stop()
        #expect(container.playerState.currentPlaybackTrack == nil)
    }
}

nonisolated private struct AtmosAlbumTransport: HTTPTransport, Sendable {
    let responses: [String: Data]
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let isArtist = url.lastPathComponent.hasPrefix("getArtist")
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value ?? ""
        guard let data = responses[isArtist ? "artist" : id] else { throw URLError(.unsupportedURL) }
        return (data, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
}
