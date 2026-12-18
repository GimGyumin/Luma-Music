// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import Testing
@testable import Luma

@Suite @MainActor struct WatchRemoteTests {
    @Test func pagesEndWithoutAnOffset() {
        let rows = Array(0..<90)
        let first = WatchPage.slice(rows, offset: 0)
        #expect(first.elements == Array(0..<40))
        #expect(first.nextOffset == 40)
        let last = WatchPage.slice(rows, offset: 80)
        #expect(last.elements == Array(80..<90))
        #expect(last.nextOffset == nil)
        #expect(WatchPage.slice(rows, offset: 200).elements.isEmpty)
    }

    @Test func positionAdvancesOnlyWhileAudioRuns() {
        let sampled = Date(timeIntervalSinceReferenceDate: 1000)
        var playing = nowPlaying(sampledAt: sampled)
        let later = sampled.addingTimeInterval(30)
        #expect(playing.position(at: later) == 40)
        #expect(playing.position(at: sampled.addingTimeInterval(600)) == 100)
        playing.isLoading = true
        #expect(playing.position(at: later) == 10)
        playing.isLoading = false
        playing.isPlaying = false
        #expect(playing.position(at: later) == 10)
        playing.isLiveStream = true
        #expect(playing.progress(at: later) == 0)
    }

    @Test func requestsSurviveTheTrip() throws {
        let requests: [WatchRequest] = [
            .state, .transport(.cycleRepeat), .setFavorite(trackID: "a", true), .queue(offset: 40),
            .playQueueItem(index: 2, trackID: "b"), .browse(.artistShelf(id: "c", .singles), offset: 0),
            .play(.playlist(id: "d"), startIndex: nil, trackID: nil, shuffled: true),
            .artwork(id: "e", pixels: 96), .transport(.pause),
            .streams(.collection(.album(id: "f"), shuffleSeed: 7), offset: 20, lowBandwidth: true),
            .download(.favorites, offset: 0), .account, .browse(.search("밤"), offset: 0),
            .takeBack(.queue, index: 3, trackID: "g", position: 12.5),
            .addToPlaylist(id: "h", .song(id: "i")), .shareLink(.album(id: "j")), .album(id: "k"), .artist(id: "l"),
            .star(.artist(id: "m"), true), .enqueue(.topSongs(artistID: "n"), next: true)
        ]
        for request in requests {
            #expect(try WatchLink.decode(WatchRequest.self, from: WatchLink.encode(request)) == request)
        }
    }

    @Test func unfinishedLaunchIsNotReportedAsSignedOut() async {
        let fixture = Fixture(signedIn: false, loaded: false)
        let reply = await fixture.handler.reply(to: .state)
        #expect(reply.failure == .notReady)
    }

    @Test func elapsedTimeAloneIsNotNewButASeekIs() {
        let sampled = Date(timeIntervalSinceReferenceDate: 1000)
        let earlier = nowPlaying(sampledAt: sampled)
        var later = earlier
        later.sampledAt = sampled.addingTimeInterval(20)
        later.position = 30
        #expect(later.isSameReport(as: earlier))
        later.position = 80
        #expect(!later.isSameReport(as: earlier))
        later.position = 30
        later.isFavorite = true
        #expect(!later.isSameReport(as: earlier))
    }

    @Test func largestCoverStillFitsOneMessage() throws {
        // 0xFF encodes as "/" throughout, the worst case for JSON escaping.
        let reply = WatchReply.artwork(Data(repeating: 0xFF, count: WatchLink.maximumArtworkBytes))
        #expect(try WatchLink.encode(reply).count < 65_536)
    }

    @Test func signedOutPhoneRefusesRequests() async {
        let fixture = Fixture(signedIn: false)
        let reply = await fixture.handler.reply(to: .transport(.play))
        #expect(reply.failure == .signedOut)
        #expect(fixture.player.calls.isEmpty)
    }

    @Test func transportReachesThePlayer() async {
        let fixture = Fixture()
        fixture.state.currentTrack = fixture.songs[0]
        fixture.state.repeatMode = .off
        for command in [WatchTransportCommand.play, .toggleShuffle, .cycleRepeat] {
            _ = await fixture.handler.reply(to: .transport(command))
        }
        #expect(fixture.player.calls == ["resume", "shuffle", "repeat all"])
    }

    @Test func coldPlayRestoresTheSessionFirst() async {
        let fixture = Fixture()
        _ = await fixture.handler.reply(to: .transport(.play))
        #expect(fixture.player.calls == ["restore", "resume"])
    }

    @Test func queueStartsAtThePlayingRowAndKeepsAbsoluteIndexes() async {
        let fixture = Fixture(songCount: 100)
        fixture.state.queue = fixture.songs
        fixture.state.currentIndex = 30
        guard case .tracks(let first) = await fixture.handler.reply(to: .queue(offset: 0)),
              case .tracks(let second) = await fixture.handler.reply(to: .queue(offset: 40)) else {
            Issue.record("Expected queue pages")
            return
        }
        #expect(first.elements.first?.index == 30)
        #expect(first.nextOffset == 40)
        #expect(second.elements.first?.index == 70)
        #expect(second.nextOffset == nil)
    }

    @Test func queueRowMustStillHoldTheSameSong() async {
        let fixture = Fixture(songCount: 3)
        fixture.state.queue = fixture.songs
        let stale = await fixture.handler.reply(to: .playQueueItem(index: 1, trackID: "song-2"))
        #expect(stale.failure == .notFound)
        #expect(fixture.player.calls.isEmpty)
        _ = await fixture.handler.reply(to: .playQueueItem(index: 2, trackID: "song-2"))
        #expect(fixture.player.calls == ["play song-0,song-1,song-2 2"])
    }

    @Test func favoriteAppliesOnlyToTheSongStillPlaying() async {
        let fixture = Fixture()
        fixture.state.currentTrack = fixture.songs[0]
        let stale = await fixture.handler.reply(to: .setFavorite(trackID: "gone", true))
        #expect(stale.failure == .notFound)
        _ = await fixture.handler.reply(to: .setFavorite(trackID: "song-0", true))
        _ = await fixture.handler.reply(to: .setFavorite(trackID: "song-0", true))
        #expect(fixture.favorites.starred == ["song-0"])
        _ = await fixture.handler.reply(to: .setFavorite(trackID: "song-0", false))
        #expect(fixture.favorites.starred.isEmpty)
    }

    @Test func aSongIsAddedToThePlaylistChosenOnTheWatch() async {
        let fixture = Fixture()
        guard case .done = await fixture.handler.reply(to: .addToPlaylist(id: "mix", .song(id: "song-0"))) else {
            Issue.record("Expected the song to be added")
            return
        }
        #expect(await fixture.added.rows == ["mix song-0"])
        let refused = await fixture.handler.reply(to: .addToPlaylist(id: "gone", .song(id: "song-0")))
        #expect(refused.failure == .unavailable)
    }

    @Test func sharingAnswersWithTheLink() async {
        let fixture = Fixture()
        guard case .link(let url) = await fixture.handler.reply(to: .shareLink(.song(id: "song-0"))) else {
            Issue.record("Expected a link")
            return
        }
        #expect(url.absoluteString == "https://watch.test/share/song-0")
    }

    @Test func theReportSaysWhereTheSongComesFrom() throws {
        let fixture = Fixture()
        fixture.state.currentTrack = DisplayableSong(id: "a", title: "A", albumId: "album", artistId: "artist")
        let playing = try #require(fixture.handler.state().nowPlaying)
        #expect(playing.artistID == "artist")
        #expect(playing.albumID == "album")
    }

    @Test func anArtistPageSortsReleasesUnderTheiPhonesHeadings() async throws {
        let fixture = Fixture()
        let json = #"""
        {"id":"me","name":"Me","album":[
          {"id":"old","name":"Old","artistId":"me","songCount":10,"duration":1,"year":2020},
          {"id":"one","name":"One","artistId":"me","songCount":1,"duration":1,"year":2026,"releaseTypes":["Single"]},
          {"id":"guest","name":"Guest","artistId":"you","songCount":9,"duration":1,"year":2027}]}
        """#
        let artist = try JSONDecoder().decode(ArtistID3.self, from: Data(json.utf8))
        fixture.library.artistOperation = { _ in artist }
        guard case .artist(let page) = await fixture.handler.reply(to: .artist(id: "me")) else {
            Issue.record("Expected an artist page")
            return
        }
        #expect(page.shelves.map(\.kind) == [.albums, .singles, .featuring])
        #expect(page.shelves.map { $0.items.map(\.id) } == [["old"], ["one"], ["guest"]])
        // Someone else's release is not this artist's latest.
        #expect(page.latest?.id == "one")
        #expect(page.latest?.year == 2026)
    }

    @Test func anAlbumCanBeStarredWithoutPlaying() async {
        let fixture = Fixture()
        _ = await fixture.handler.reply(to: .star(.album(id: "album"), true))
        #expect(fixture.favorites.starred == ["album"])
    }

    @Test func libraryFailureIsReportedAsUnavailable() async {
        let fixture = Fixture()
        let reply = await fixture.handler.reply(to: .browse(.playlists, offset: 0))
        #expect(reply.failure == .unavailable)
    }

    @Test func artworkTooLargeForAMessageIsDropped() async {
        let fixture = Fixture(artworkBytes: WatchLink.maximumArtworkBytes + 1)
        let reply = await fixture.handler.reply(to: .artwork(id: "cover", pixels: 240))
        #expect(reply.failure == .notFound)
    }

    @Test func liveStationIsReportedAsPlaying() async throws {
        let fixture = Fixture()
        fixture.state.currentRadio = fixture.radio.stations[0]
        guard case .state(let state) = await fixture.handler.reply(to: .state) else {
            Issue.record("Expected a state")
            return
        }
        #expect(state.nowPlaying?.title == "Night Waves")
        #expect(state.nowPlaying?.isLiveStream == true)
        #expect(state.nowPlaying?.output == WatchOutput(name: "AirPods", kind: .airPods))
        // Restoring the last session here would cut the station off.
        #expect(fixture.player.calls.isEmpty)
    }

    @Test func stationsAreListedAndPlayedByID() async {
        let fixture = Fixture()
        guard case .items(let page) = await fixture.handler.reply(to: .browse(.radio, offset: 0)) else {
            Issue.record("Expected stations")
            return
        }
        #expect(page.elements.map(\.kind) == [.station])
        let missing = await fixture.handler.reply(to: .playStation(id: "gone"))
        #expect(missing.failure == .notFound)
        #expect(fixture.player.calls.isEmpty)
        // A station the player refuses, such as an unsupported format, is a failure.
        let refused = await fixture.handler.reply(to: .playStation(id: "radio-1"))
        #expect(refused.failure == .unavailable)
        fixture.player.onPlayRadio = { fixture.state.currentRadio = $0 }
        let played = await fixture.handler.reply(to: .playStation(id: "radio-1"))
        #expect(played.failure == nil)
        #expect(fixture.player.calls == ["radio radio-1", "radio radio-1"])
    }

    @Test func similarSongsNeedSomethingPlaying() async {
        let fixture = Fixture()
        let reply = await fixture.handler.reply(to: .transport(.playSimilar))
        #expect(reply.failure == .noSimilar)
    }

    @Test func queueStreamsStartAtThePlayingSongAndItsElapsedTime() async {
        let fixture = Fixture(songCount: 50)
        fixture.state.queue = fixture.songs
        fixture.state.currentIndex = 10
        fixture.state.currentTrack = fixture.songs[10]
        fixture.state.position = 42.6
        fixture.state.repeatMode = .all
        guard case .streams(let first) = await fixture.handler.reply(to: .streams(.queue, offset: 0, lowBandwidth: false)),
              case .streams(let second) = await fixture.handler.reply(to: .streams(.queue, offset: 20, lowBandwidth: false)) else {
            Issue.record("Expected stream pages")
            return
        }
        #expect(first.streams.first?.track.index == 10)
        #expect(first.streams.count == WatchLink.streamPageSize)
        #expect(first.position == 42.6)
        #expect(first.skippedByServer == 42)
        #expect(first.headers == ["X-Token": "t"])
        #expect(first.repeatMode == .all)
        #expect(first.nextOffset == 20)
        #expect(second.streams.first?.track.index == 30)
        #expect(second.position == 0)
        #expect(second.nextOffset == nil)
    }

    @Test func handingBackTheSameRowSeeksWithoutReloading() async {
        let fixture = Fixture(songCount: 3)
        fixture.state.queue = fixture.songs
        fixture.state.currentIndex = 1
        fixture.state.currentTrack = fixture.songs[1]
        _ = await fixture.handler.reply(to: .takeBack(.queue, index: 1, trackID: "song-1", position: 30))
        #expect(fixture.player.calls == ["resume"])
        #expect(fixture.player.seekCalledWith == 30)
    }

    @Test func handingBackAnotherRowPlaysItFirst() async {
        let fixture = Fixture(songCount: 3)
        fixture.state.queue = fixture.songs
        fixture.state.currentTrack = fixture.songs[0]
        let stale = await fixture.handler.reply(to: .takeBack(.queue, index: 2, trackID: "gone", position: 5))
        #expect(stale.failure == .notFound)
        #expect(fixture.player.calls.isEmpty)
        _ = await fixture.handler.reply(to: .takeBack(.queue, index: 2, trackID: "song-2", position: 5))
        #expect(fixture.player.calls == ["play song-0,song-1,song-2 2"])
        #expect(fixture.player.seekCalledWith == 5)
    }

    @Test func handingBackAMovedSongFindsItById() async {
        let fixture = Fixture(songCount: 3)
        fixture.state.queue = fixture.songs
        fixture.state.currentTrack = fixture.songs[0]
        _ = await fixture.handler.reply(to: .takeBack(.queue, index: 2, trackID: "song-1", position: 5))
        #expect(fixture.player.calls == ["play song-0,song-1,song-2 1"])
    }

    @Test func aShorterListDropsTheFilesNothingElseUses() {
        var index = WatchDownloadIndex()
        index.save(saved(.album(id: "a"), files: ["one.mp3", "two.mp3", "three.mp3"]))
        index.save(saved(.album(id: "b"), files: ["two.mp3"]))
        let shorter = saved(.album(id: "a"), files: ["three.mp3"]).songs
        #expect(index.setSongs(shorter, of: .album(id: "a")) == ["one.mp3"])
    }

    @Test func downloadsStopBeforeTheReserve() {
        let song = WatchDownloadIndex.estimatedBytes(duration: 100)
        #expect(WatchDownloadIndex.count(fitting: [100, 100, 100], in: song * 2 + 1) == 2)
        #expect(WatchDownloadIndex.count(fitting: [100], in: -1) == 0)
        #expect(WatchDownloadIndex.estimatedBytes(duration: 0) > 0)
    }

    @Test func onlySmallCompressedFilesAreStreamedAsTheyAre() {
        #expect(WatchStreamSigner.streamsOriginal(format: "MP3", bitRateKbps: 320))
        #expect(WatchStreamSigner.streamsOriginal(format: "M4A", bitRateKbps: 256))
        #expect(!WatchStreamSigner.streamsOriginal(format: "M4A", bitRateKbps: 900))
        #expect(!WatchStreamSigner.streamsOriginal(format: "FLAC", bitRateKbps: 900))
        #expect(!WatchStreamSigner.streamsOriginal(format: "MP3", bitRateKbps: nil))
        // Off Wi-Fi only an already small file is sent as it is.
        #expect(WatchStreamSigner.streamsOriginal(format: "MP3", bitRateKbps: 128, lowBandwidth: true))
        #expect(!WatchStreamSigner.streamsOriginal(format: "MP3", bitRateKbps: 320, lowBandwidth: true))
    }

    @Test func theAccountTicketIsPassedOn() async {
        let fixture = Fixture()
        guard case .account(let account) = await fixture.handler.reply(to: .account) else {
            Issue.record("Expected an account ticket")
            return
        }
        #expect(account.username == "test")
        #expect(account.token == "token")
    }

    @Test func signedOutHasNoTicketToGive() async {
        let fixture = Fixture(signedIn: false)
        let reply = await fixture.handler.reply(to: .account)
        #expect(reply.failure == .signedOut)
    }

    @Test func removingADownloadKeepsFilesAnotherOneStillUses() {
        var index = WatchDownloadIndex()
        index.save(saved(.album(id: "a"), files: ["one.mp3", "two.mp3"]))
        index.save(saved(.playlist(id: "p"), files: ["two.mp3", "three.mp3"]))
        #expect(index.fileName(ofTrack: "three.mp3") == "three.mp3")
        #expect(index.remove(.album(id: "a")) == ["one.mp3"])
        #expect(index.fileNames == ["two.mp3", "three.mp3"])
        #expect(index.remove(.album(id: "a")).isEmpty)
    }

    @Test func aChosenDownloadIsNotTurnedIntoAnAutomaticOne() {
        var index = WatchDownloadIndex()
        index.save(saved(.album(id: "a"), files: ["one.mp3"]))
        index.save(saved(.album(id: "a"), files: [], isAutomatic: true))
        index.save(saved(.album(id: "b"), files: [], isAutomatic: true))
        #expect(index[.album(id: "a")]?.isAutomatic == false)
        #expect(index[.album(id: "a")]?.songs.count == 1)
        #expect(index.expired(keeping: []) == [.album(id: "b")])
        #expect(index.expired(keeping: [.album(id: "b")]).isEmpty)
    }

    @Test func savedSongsPlayInTheOrderTheiPhoneWouldMixThem() {
        let songs = saved(.favorites, files: (0..<8).map { "\($0).mp3" }).songs
        let mixed = WatchDownloadIndex.playable(songs, shuffleSeed: 7) { $0 != "3.mp3" }
        var generator = WatchShuffleGenerator(state: 7)
        let expected = songs.shuffled(using: &generator).map(\.track.trackID)
        #expect(mixed.map(\.track.trackID) == expected.filter { $0 != "3.mp3" })
        #expect(mixed.allSatisfy { expected[$0.track.index] == $0.track.trackID })
        #expect(WatchDownloadIndex.playable(songs, shuffleSeed: nil) { _ in true } == songs)
    }

    @Test func downloadsNeverCrossFromOneAccountToAnother() {
        var index = WatchDownloadIndex()
        index.save(saved(.favorites, files: ["early.mp3"]))
        index.use("a")
        #expect(index[.favorites]?.library == "a")

        index.use("b")
        #expect(index.visible.isEmpty)
        #expect(index.fileName(ofTrack: "early.mp3") == nil)
        index.save(saved(.favorites, files: ["other.mp3"]))
        #expect(index.remove(.favorites) == ["other.mp3"])
        #expect(index.fileNames == ["early.mp3"])

        index.use("a")
        #expect(index.fileName(ofTrack: "early.mp3") == "early.mp3")
    }

    @Test func theSameSongIdOnAnotherAccountGetsAnotherFile() {
        let first = WatchDownloadIndex.fileName(trackID: "1", fileExtension: "mp3", library: "a")
        let second = WatchDownloadIndex.fileName(trackID: "1", fileExtension: "mp3", library: "b")
        #expect(first != second)
    }

    @Test func savedFileNamesStayInsideTheFolder() {
        let name = WatchDownloadIndex.fileName(trackID: "../a/b?c", fileExtension: "m4a/..")
        #expect(!name.contains("/"))
        #expect(name.hasSuffix(".m4a"))
    }

    @Test func aStreamThatCannotPlayFallsBackOnce() {
        var queue = WatchLocalQueue(
            streams: [WatchStream(track: WatchTrack(trackID: "a", index: 0, title: "A", duration: 10),
                                  url: URL(string: "https://watch.test/he")!,
                                  fallbackURL: URL(string: "https://watch.test/mp3")!)],
            repeatMode: .off, nextOffset: nil)
        let first = queue.useFallback()
        let second = queue.useFallback()
        #expect(first)
        #expect(!second)
        #expect(queue.currentStream?.url.absoluteString == "https://watch.test/mp3")
    }

    private func saved(_ collection: WatchCollection, files: [String],
                       isAutomatic: Bool = false) -> WatchSavedCollection {
        WatchSavedCollection(
            collection: collection, title: "T", isAutomatic: isAutomatic,
            songs: files.enumerated().map { row, name in
                WatchSavedSong(track: WatchTrack(trackID: name, index: row, title: name, duration: 10), fileName: name)
            })
    }

    @Test func localQueueRepeatsAndPagesTheWayThePhoneWould() {
        let streams = (0..<3).map { row in
            WatchStream(track: WatchTrack(trackID: "\(row)", index: row, title: "\(row)", duration: 10),
                        url: URL(string: "https://watch.test/\(row)")!)
        }
        var queue = WatchLocalQueue(streams: Array(streams[0..<2]), repeatMode: .all, nextOffset: 2)
        #expect(queue.needsMore)
        queue.move(to: 1)
        // The end of a page is not the end of the list.
        #expect(queue.following == nil)
        queue.append([streams[2]], from: 2, nextOffset: nil)
        queue.append([streams[2]], from: 2, nextOffset: nil)
        #expect(queue.streams.count == 3)
        queue.move(to: 2)
        #expect(queue.following == 0)
        queue.repeatMode = .off
        #expect(queue.following == nil)
        queue.repeatMode = .one
        #expect(queue.following == 2)
        #expect(queue.rowBeforeCurrent == 1)
        let movedPastTheEnd = queue.move(to: 3)
        #expect(!movedPastTheEnd)
    }

    private func nowPlaying(sampledAt: Date) -> WatchNowPlaying {
        WatchNowPlaying(trackID: "a", title: "A", isPlaying: true, isLoading: false, position: 10,
                        duration: 100, sampledAt: sampledAt, isFavorite: false, isShuffled: false,
                        repeatMode: .off, isLiveStream: false)
    }
}

private extension WatchReply {
    var failure: WatchFailure? {
        if case .failure(let failure) = self { return failure }
        return nil
    }
}

@MainActor
private struct Fixture {
    let player = MockPlayerService()
    let favorites = WatchFavoritesFake()
    let state = PlayerState()
    let radio = WatchRadioFake()
    let added = WatchAddedSongs()
    let library = SearchLibraryStub()
    let songs: [DisplayableSong]
    let handler: WatchRemoteHandler

    init(signedIn: Bool = true, loaded: Bool = true, songCount: Int = 1, artworkBytes: Int = 16) {
        songs = (0..<songCount).map { DisplayableSong(id: "song-\($0)", title: "Song \($0)") }
        let server = ServerState()
        server.isLoadingPersistedState = !loaded
        if signedIn {
            server.activeServer = ServerSnapshot(from: ServerConfig(
                displayName: "Test", baseURL: "https://watch.test", username: "test"))
        }
        handler = WatchRemoteHandler(
            player: player, playerState: state, serverState: server, library: library,
            favorites: favorites, radio: radio,
            output: { WatchOutput(name: "AirPods", kind: .airPods) }, coverID: { _ in nil },
            artwork: { _, _ in Data(count: artworkBytes) },
            addresses: { songs, options in
                let signed = songs.map {
                    WatchStreamSigner.Address(url: URL(string: "https://watch.test/\($0.id)")!, fileExtension: "mp3")
                }
                return WatchStreamAddresses(
                    signed: .init(addresses: signed, skippedByServer: options.position.rounded(.down)),
                    headers: ["X-Token": "t"])
            },
            account: {
                .account(WatchAccount(serverURL: URL(string: "https://watch.test")!, username: "test",
                                      token: "token", salt: "salt", headers: [:]))
            },
            addToPlaylist: { [added] playlistID, subject in
                guard playlistID != "gone" else { throw URLError(.badServerResponse) }
                if case .song(let id) = subject { await added.append("\(playlistID) \(id)") }
            },
            shareLink: { subject in
                guard case .song(let id) = subject else { throw WatchFailure.notFound }
                return URL(string: "https://watch.test/share/\(id)")!
            },
            waitUntilReady: {}
        )
    }
}

private actor WatchAddedSongs {
    private(set) var rows: [String] = []
    func append(_ row: String) { rows.append(row) }
}

private final class WatchRadioFake: RadioServiceProtocol {
    let stations: [InternetRadioStation] = {
        let json = #"[{"id":"radio-1","name":"Night Waves","streamUrl":"https://watch.test/stream"}]"#
        return (try? JSONDecoder().decode([InternetRadioStation].self, from: Data(json.utf8))) ?? []
    }()

    func listStations(forceRefresh _: Bool) async throws -> [InternetRadioStation] { stations }
}

@MainActor
private final class WatchFavoritesFake: FavoritesServiceProtocol {
    var starred: Set<String> = []
    func star(itemType _: FavoriteType, itemId: String) async throws { starred.insert(itemId) }
    func unstar(itemType _: FavoriteType, itemId: String) async throws { starred.remove(itemId) }
    func syncFromServer() async throws {}
    func isFavorite(itemType _: FavoriteType, itemId: String) -> Bool { starred.contains(itemId) }
}
