// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Observation
import SwiftUI
import WatchKit

/// A screen the watch app can push.
enum WatchRoute: Hashable {
    case home
    case library
    case nowPlaying
    case upNext
    case downloads
    case saved(WatchCollection)
    case browse(WatchBrowseSource, title: String?)
    case tracks(WatchCollection, title: String?)
    case album(id: String)
    case artist(id: String)
}

/// What a screen can tell the person when the iPhone cannot help.
enum WatchProblem: Hashable {
    /// The watch could not stream the song itself.
    case cannotPlay
    case unreachable
    case phone(WatchFailure)

    init(_ error: any Error) {
        self = (error as? WatchFailure).map(Self.phone) ?? .unreachable
    }
}

/// The watch's view of the iPhone: what it last reported, or the watch's own playback once that
/// has been moved here.
@MainActor
@Observable
final class WatchStore {
    /// What is playing, wherever it plays.
    var nowPlaying: WatchNowPlaying? { watchPlayer.nowPlaying ?? phoneNowPlaying }
    var isPlayingOnWatch: Bool { watchPlayer.queue != nil }
    /// The iPhone's own report, which it keeps while the watch plays.
    private(set) var phoneNowPlaying: WatchNowPlaying?
    let watchPlayer = WatchPlayer()
    let downloads: WatchDownloads
    /// Set when a control could not be delivered; shown as an alert.
    var commandProblem: WatchProblem?
    /// Bumped when the iPhone says a tapped row no longer matches, so open lists reload.
    private(set) var staleListRevision = 0
    var path: [WatchRoute] = []
    /// The sheet behind Now Playing's AirPlay button.
    var isShowingOptions = false
    private(set) var artwork: [String: UIImage] = [:]

    @ObservationIgnored private let transport: any WatchTransport
    @ObservationIgnored private var newestState = Date.distantPast
    /// Newest last, so the oldest covers are dropped first.
    @ObservationIgnored private var artworkOrder: [String] = []
    @ObservationIgnored private var pendingArtwork: Set<String> = []
    /// The size last asked for, so a cover smaller than the request is not fetched again.
    @ObservationIgnored private var artworkRequests: [String: Int] = [:]
    @ObservationIgnored private var hasShownNowPlaying = false
    /// One move between the watch and the iPhone at a time.
    @ObservationIgnored private var isMovingPlayback = false
    /// Counts what was last asked to play or stop, so an answer that arrives late is dropped.
    @ObservationIgnored private var intent = 0

    private static let artworkLimit = 60

    init(transport: any WatchTransport, downloads: WatchDownloads? = nil) {
        self.transport = transport
        self.downloads = downloads ?? WatchDownloads()
        transport.onState = { [weak self] in self?.apply($0) }
        transport.onReachabilityChange = { [weak self] reachable in
            guard reachable else { return }
            Task {
                await self?.refresh()
                await self?.downloads.resume()
            }
        }
        transport.onDownloadOrder = { [weak self] order in
            Task { await self?.downloads.save(order.collection, title: order.title, artworkID: order.artworkID) }
        }
        self.downloads.renewAccount = { [weak self] in await self?.renewAccount() }
        self.downloads.reply = { [weak self] request in
            guard let self else { throw WatchFailure.unavailable }
            return try await self.reply(to: request)
        }
        watchPlayer.onTrackChange = { [weak self] stream in
            Task { await self?.showArtwork(stream.artworkID) }
        }
        watchPlayer.onNeedsMore = { [weak self] source, offset in
            Task { await self?.loadMore(source, offset: offset) }
        }
        watchPlayer.onFailure = { [weak self] in self?.commandProblem = .cannotPlay }
        transport.activate()
        // Watched from the start, so the first stream request knows the network.
        _ = WatchNetwork.shared
    }

    static func launch() -> WatchStore {
        #if DEBUG
        if let standalone = DemoTransport.standaloneStore() { return standalone }
        if let demo = DemoTransport.fromLaunchArguments() {
            let store = WatchStore(transport: demo)
            store.path = demo.initialPath
            store.isShowingOptions = demo.opensOptions
            if demo.startsOnWatch {
                Task {
                    await store.refresh()
                    await store.moveToWatch()
                }
            }
            return store
        }
        #endif
        return WatchStore(transport: StandaloneTransport(phone: PhoneConnection()))
    }

    // MARK: - State

    func apply(_ state: WatchState) {
        // A push can overtake the reply that carried a newer state.
        guard state.sentAt >= newestState else { return }
        newestState = state.sentAt
        phoneNowPlaying = state.nowPlaying
        // Like Music, open on what is playing the first time the app learns about it.
        if !hasShownNowPlaying, path.isEmpty, state.nowPlaying?.isPlaying == true {
            path = [.nowPlaying]
        }
        if state.nowPlaying != nil { hasShownNowPlaying = true }
    }

    /// Quietly asks for the current state; a failure leaves the last one on screen.
    func refresh() async {
        await renewAccount()
        guard let reply = try? await transport.send(.state) else { return }
        switch reply {
        case .state(let state): apply(state)
        // The remembered song belongs to an account that is gone.
        case .failure(.signedOut):
            phoneNowPlaying = nil
            newIntent()
            watchPlayer.stop()
        default: break
        }
    }

    // MARK: - Commands

    func perform(_ command: WatchTransportCommand) {
        if isPlayingOnWatch {
            switch command {
            case .play: return watchPlayer.play()
            case .pause: return watchPlayer.pause()
            case .cycleRepeat: return watchPlayer.cycleRepeat()
            // These start something on the iPhone, so the watch lets go.
            case .playSmartShuffle:
                newIntent()
                watchPlayer.stop()
            case .toggleShuffle, .playSimilar: return
            }
        }
        send(.transport(command))
    }

    func toggleFavorite() {
        guard !isPlayingOnWatch, let shown = phoneNowPlaying else { return }
        var expected = shown
        expected.isFavorite.toggle()
        phoneNowPlaying = expected
        send(.setFavorite(trackID: shown.trackID, expected.isFavorite), revertingTo: shown)
    }

    func play(_ collection: WatchCollection, track: WatchTrack? = nil, shuffled: Bool = false) {
        if isPlayingOnWatch {
            playOnWatch(collection, track: track, shuffled: shuffled)
            return
        }
        let asked = newIntent()
        // Without the iPhone the watch plays it itself.
        send(.play(collection, startIndex: track?.index, trackID: track?.trackID, shuffled: shuffled),
             showNowPlaying: true, ifUnreachable: { [weak self] in
                 guard self?.intent == asked else { return }
                 self?.playOnWatch(collection, track: track, shuffled: shuffled)
             })
    }

    func playQueueItem(_ track: WatchTrack) {
        newIntent()
        if isPlayingOnWatch {
            watchPlayer.jump(toIndex: track.index)
            return
        }
        send(.playQueueItem(index: track.index, trackID: track.trackID))
    }

    func playSmartShuffle() {
        newIntent()
        watchPlayer.stop()
        send(.transport(.playSmartShuffle), showNowPlaying: true)
    }

    func playStation(_ station: WatchItem) {
        // Live radio plays on the iPhone only.
        newIntent()
        watchPlayer.stop()
        send(.playStation(id: station.id), showNowPlaying: true)
    }

    /// Goes back to Now Playing if it is already underneath, so it is never stacked twice.
    func showNowPlaying() {
        if let index = path.firstIndex(of: .nowPlaying) {
            path.removeSubrange((index + 1)...)
        } else {
            path.append(.nowPlaying)
        }
    }

    /// `previous` is what to show again if the change never reaches the iPhone.
    private func send(_ request: WatchRequest, showNowPlaying: Bool = false,
                      revertingTo previous: WatchNowPlaying? = nil,
                      ifUnreachable fallback: (@MainActor () -> Void)? = nil) {
        WKInterfaceDevice.current().play(.click)
        let stateBeforeSending = newestState
        Task {
            do {
                let reply = try await reply(to: request)
                if case .state(let state) = reply { apply(state) }
                if showNowPlaying { path = [.nowPlaying] }
            } catch {
                if error is WatchUnreachableError, let fallback {
                    fallback()
                    return
                }
                commandProblem = WatchProblem(error)
                // A newer report from the iPhone outranks the remembered one.
                if let previous, newestState == stateBeforeSending { phoneNowPlaying = previous }
                if commandProblem == .phone(.notFound) { staleListRevision += 1 }
                await refresh()
            }
        }
    }

    // MARK: - Playback on the watch

    /// Asks watchOS for an output, then carries the iPhone's queue on from the same moment.
    func moveToWatch() async {
        guard !isMovingPlayback, !isPlayingOnWatch else { return }
        isMovingPlayback = true
        defer { isMovingPlayback = false }
        // Read before asking: AirPods leaving the iPhone pause it on their own.
        let wasPlaying = phoneNowPlaying?.isPlaying == true
        let asked = newIntent()
        // Closing the system's list leaves the iPhone as it was.
        watchPlayer.forgetOutput()
        guard await watchPlayer.activate(), intent == asked else { return }
        do {
            if case .state(let state) = try await reply(to: .transport(.pause)) { apply(state) }
            guard try await startOnWatch(.queue, asked: asked) else { return }
            showNowPlaying()
        } catch {
            guard intent == asked else { return }
            watchPlayer.stop()
            commandProblem = WatchProblem(error)
            if wasPlaying { _ = try? await reply(to: .transport(.play)) }
            await refresh()
        }
    }

    /// Hands the song and its elapsed time back to the iPhone.
    func moveToPhone() async {
        guard !isMovingPlayback, let spot = watchPlayer.spot else { return }
        isMovingPlayback = true
        defer { isMovingPlayback = false }
        let wasPlaying = watchPlayer.isPlaying
        let asked = newIntent()
        watchPlayer.pause()
        do {
            let reply = try await reply(to: .takeBack(
                spot.source, index: spot.index, trackID: spot.trackID, position: spot.position))
            if intent == asked { watchPlayer.stop() }
            if case .state(let state) = reply { apply(state) }
        } catch {
            commandProblem = WatchProblem(error)
            if wasPlaying { watchPlayer.play() }
        }
    }

    /// Plays what is saved on the watch, from the saved song in `row` or from the start.
    func playSaved(_ collection: WatchCollection, fromRow row: Int? = nil, shuffled: Bool = false) {
        guard let saved = downloads.index[collection] else { return }
        WKInterfaceDevice.current().play(.click)
        let seed = shuffled ? UInt64.random(in: .min ... .max) : nil
        var songs = WatchDownloadIndex.playable(saved.songs, shuffleSeed: seed) { downloads.arrived.contains($0) }
        if let row, let first = songs.firstIndex(where: { $0.track.index == row }) {
            songs.removeFirst(first)
        }
        guard !songs.isEmpty else { return }
        let page = WatchStreamPage(
            streams: songs.map {
                WatchStream(track: $0.track, album: $0.album, artworkID: $0.artworkID, url: downloads.url(of: $0))
            },
            headers: [:], nextOffset: nil, position: 0, skippedByServer: 0, repeatMode: .off)
        let asked = newIntent()
        Task {
            guard await watchPlayer.activate(), intent == asked else { return }
            watchPlayer.start(.collection(collection, shuffleSeed: seed), page: page)
            showNowPlaying()
        }
    }

    private func playOnWatch(_ collection: WatchCollection, track: WatchTrack?, shuffled: Bool) {
        // A complete download plays without asking anyone.
        if downloads.isComplete(collection) {
            return playSaved(collection, fromRow: track?.index, shuffled: shuffled)
        }
        WKInterfaceDevice.current().play(.click)
        let source = WatchStreamSource.collection(
            collection, shuffleSeed: shuffled ? UInt64.random(in: .min ... .max) : nil)
        let asked = newIntent()
        Task {
            do {
                guard await watchPlayer.activate(), intent == asked,
                      try await startOnWatch(source, offset: track?.index ?? 0, expecting: track?.trackID,
                                             asked: asked) else { return }
                showNowPlaying()
            } catch {
                guard intent == asked else { return }
                commandProblem = WatchProblem(error)
                if commandProblem == .phone(.notFound) { staleListRevision += 1 }
            }
        }
    }

    /// False when something newer was asked for while the addresses were on their way.
    private func startOnWatch(_ source: WatchStreamSource, offset: Int = 0, expecting trackID: String? = nil,
                              asked: Int) async throws -> Bool {
        let page = preferringSaved(try await streams(source, offset: offset))
        guard intent == asked else { return false }
        if let trackID, page.streams.first?.track.trackID != trackID { throw WatchFailure.notFound }
        watchPlayer.start(source, page: page)
        return true
    }

    @discardableResult
    private func newIntent() -> Int {
        intent += 1
        return intent
    }

    /// A page that cannot be had now is asked for again at the next song.
    func loadMore(_ source: WatchStreamSource, offset: Int) async {
        guard let page = try? await streams(source, offset: offset) else { return }
        watchPlayer.append(preferringSaved(page), from: offset, source: source)
    }

    private func streams(_ source: WatchStreamSource, offset: Int) async throws -> WatchStreamPage {
        let request = WatchRequest.streams(source, offset: offset, lowBandwidth: WatchNetwork.shared.isLowBandwidth)
        guard case .streams(let page) = try await reply(to: request) else {
            throw WatchFailure.unavailable
        }
        return page
    }

    /// Songs already on the watch play from their files.
    private func preferringSaved(_ page: WatchStreamPage) -> WatchStreamPage {
        var page = page
        // Ids repeat between servers, so only this account's files stand in.
        guard page.library == downloads.index.library else { return page }
        for row in page.streams.indices {
            guard let url = downloads.url(ofTrack: page.streams[row].track.trackID) else { continue }
            page.streams[row].url = url
            page.streams[row].fallbackURL = nil
            // A file starts at the beginning, so the player seeks to the position itself.
            if row == 0 { page.skippedByServer = 0 }
        }
        return page
    }

    private func showArtwork(_ id: String?) async {
        await loadArtwork(id, pixels: WatchMetrics.gridPixels)
        if let id, let image = artwork[id] { watchPlayer.setArtwork(image, for: id) }
    }

    private func renewAccount() async {
        await transport.refreshAccount()
        if let library = transport.library { downloads.use(library: library) }
    }

    // MARK: - Content

    /// Throws `WatchFailure` for a problem the iPhone reported.
    func reply(to request: WatchRequest) async throws -> WatchReply {
        let reply = try await transport.send(request)
        if case .failure(let failure) = reply { throw failure }
        return reply
    }

    func items(in source: WatchBrowseSource, offset: Int) async throws -> WatchPage<WatchItem> {
        guard case .items(let page) = try await reply(to: .browse(source, offset: offset)) else {
            throw WatchFailure.unavailable
        }
        return page
    }

    func tracks(_ request: WatchRequest) async throws -> WatchPage<WatchTrack> {
        guard case .tracks(let page) = try await reply(to: request) else { throw WatchFailure.unavailable }
        return page
    }

    func addToPlaylist(id: String, _ subject: WatchSubject) async throws {
        guard case .done = try await reply(to: .addToPlaylist(id: id, subject)) else {
            throw WatchFailure.unavailable
        }
    }

    func album(id: String) async throws -> WatchAlbumPage {
        guard case .album(let page) = try await reply(to: .album(id: id)) else { throw WatchFailure.unavailable }
        return page
    }

    func artist(id: String) async throws -> WatchArtistPage {
        guard case .artist(let page) = try await reply(to: .artist(id: id)) else { throw WatchFailure.unavailable }
        return page
    }

    func star(_ subject: WatchSubject, _ isFavorite: Bool) async throws {
        guard case .done = try await reply(to: .star(subject, isFavorite)) else { throw WatchFailure.unavailable }
    }

    /// Adds to the iPhone's queue; the watch's own cannot take more songs.
    func enqueue(_ collection: WatchCollection, next: Bool) {
        guard !isPlayingOnWatch else { return }
        send(.enqueue(collection, next: next))
    }

    func shareLink(_ subject: WatchSubject) async throws -> URL {
        guard case .link(let url) = try await reply(to: .shareLink(subject)) else {
            throw WatchFailure.unavailable
        }
        return url
    }

    func loadArtwork(_ id: String?, pixels: Int) async {
        // A larger copy already loaded serves a smaller request too.
        guard let id, artworkRequests[id, default: 0] < pixels, !pendingArtwork.contains(id) else { return }
        // Saved covers are on disk, whatever can be reached.
        if artwork[id] == nil, let data = downloads.cover(id), let image = UIImage(data: data) {
            artwork[id] = image
            artworkRequests[id] = pixels
            artworkOrder.append(id)
            return
        }
        pendingArtwork.insert(id)
        defer { pendingArtwork.remove(id) }
        guard let reply = try? await reply(to: .artwork(id: id, pixels: pixels)),
              case .artwork(let data) = reply, let image = UIImage(data: data) else { return }
        artworkRequests[id] = pixels
        artwork[id] = image
        artworkOrder.removeAll { $0 == id }
        artworkOrder.append(id)
        while artworkOrder.count > Self.artworkLimit {
            let oldest = artworkOrder.removeFirst()
            artwork.removeValue(forKey: oldest)
            artworkRequests.removeValue(forKey: oldest)
        }
    }
}
