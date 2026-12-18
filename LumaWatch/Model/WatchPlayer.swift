// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// Plays music on the watch itself, from addresses the iPhone signed. The iPhone is paused
/// meanwhile and takes the song back when asked; nothing is written to disk.
@MainActor
@Observable
final class WatchPlayer: NSObject {
    /// Where the iPhone can continue from.
    struct Spot {
        var source: WatchStreamSource
        var index: Int
        var trackID: String
        var position: TimeInterval
    }

    /// Nil while the watch is not the one playing.
    private(set) var queue: WatchLocalQueue?
    private(set) var isPlaying = false
    private(set) var isLoading = false
    private(set) var output: WatchOutput?
    /// Bumped when the held rows change, so Up Next redraws.
    private(set) var queueRevision: UInt64 = 0

    @ObservationIgnored var onTrackChange: ((WatchStream) -> Void)?
    @ObservationIgnored var onNeedsMore: ((WatchStreamSource, Int) -> Void)?
    /// The playing song cannot be streamed from here.
    @ObservationIgnored var onFailure: (() -> Void)?

    @ObservationIgnored private var source: WatchStreamSource?
    @ObservationIgnored private let player = AVQueuePlayer()
    @ObservationIgnored private var headers: [String: String] = [:]
    @ObservationIgnored private var currentItem: AVPlayerItem?
    /// The following song, queued early so it starts while the watch is in the background.
    @ObservationIgnored private var nextItem: (item: AVPlayerItem, row: Int)?
    /// Seconds the current address skips on the server, so elapsed time starts from there.
    @ObservationIgnored private var skipped: TimeInterval = 0
    /// Where the playing song was asked to start, for a retry before it has moved.
    @ObservationIgnored private var requestedPosition: TimeInterval = 0
    @ObservationIgnored private var isSessionActive = false
    @ObservationIgnored private var resumesAfterInterruption = false
    @ObservationIgnored private var playerObservation: NSKeyValueObservation?
    @ObservationIgnored private var itemObservation: NSKeyValueObservation?
    @ObservationIgnored private var commandTargets: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private var artwork: (id: String, image: UIImage)?

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(itemEnded), name: AVPlayerItem.didPlayToEndTimeNotification, object: nil)
        center.addObserver(self, selector: #selector(itemStopped), name: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil)
        center.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: nil)
        playerObservation = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.playerStatusChanged() }
        }
    }

    // MARK: - What the screens show

    var nowPlaying: WatchNowPlaying? {
        guard let queue, let stream = queue.currentStream else { return nil }
        return WatchNowPlaying(
            trackID: stream.track.trackID, title: stream.track.title, artist: stream.track.artist,
            album: stream.album, artworkID: stream.artworkID, isPlaying: isPlaying, isLoading: isLoading,
            position: elapsed, duration: stream.track.duration, sampledAt: Date(), isFavorite: false,
            isShuffled: false, repeatMode: queue.repeatMode, isLiveStream: false,
            queueRevision: queueRevision, output: output, artistID: stream.artistID, albumID: stream.albumID
        )
    }

    var spot: Spot? {
        guard let source, let stream = queue?.currentStream else { return nil }
        return Spot(source: source, index: stream.track.index, trackID: stream.track.trackID, position: elapsed)
    }

    private var elapsed: TimeInterval {
        let seconds = player.currentTime().seconds
        return skipped + (seconds.isFinite ? max(0, seconds) : 0)
    }

    // MARK: - Output

    /// Takes the watch's long-form audio session. watchOS shows its list of outputs when it
    /// has not already picked one; false means the person closed it.
    func activate() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            isSessionActive = try await session.activate(options: [])
        } catch {
            isSessionActive = false
        }
        if isSessionActive { output = Self.output(of: session.currentRoute) }
        return isSessionActive
    }

    /// watchOS has no route picker an app can open: it shows its list while activating the
    /// long-form session, and only when it has not chosen an output itself.
    func chooseOutput() async {
        let resume = isPlaying
        pause()
        forgetOutput()
        if await activate(), resume { play() }
    }

    /// Leaves the long-form category too, so the next activation has a chance to ask again.
    func forgetOutput() {
        deactivate()
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
    }

    private func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false)
        isSessionActive = false
    }

    private static func output(of route: AVAudioSessionRouteDescription) -> WatchOutput? {
        guard let port = route.outputs.first else { return nil }
        let kind: WatchOutput.Kind = switch port.portType {
        case .builtInSpeaker: .watch
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP:
            port.portName.localizedCaseInsensitiveContains("AirPods") ? .airPods : .headphones
        default: .other
        }
        return WatchOutput(name: kind == .watch ? "Apple Watch" : port.portName, kind: kind)
    }

    // MARK: - Transport

    /// Replaces whatever the watch holds with the first page of `source`.
    func start(_ source: WatchStreamSource, page: WatchStreamPage) {
        self.source = source
        headers = page.headers
        queue = WatchLocalQueue(streams: page.streams, repeatMode: page.repeatMode, nextOffset: page.nextOffset)
        queueRevision &+= 1
        isPlaying = true
        registerCommands()
        load(row: 0, at: page.position, skippedByServer: page.skippedByServer)
    }

    func play() {
        guard queue != nil else { return }
        isPlaying = true
        guard isSessionActive else {
            Task {
                if await activate(), isPlaying { player.play() } else { isPlaying = false }
                publishNowPlaying()
            }
            return
        }
        player.play()
        publishNowPlaying()
    }

    func pause() {
        isPlaying = false
        player.pause()
        publishNowPlaying()
    }

    func skipToNext() {
        guard let row = queue?.rowAfterCurrent else { return }
        load(row: row)
    }

    /// Starts the song over unless it has barely begun.
    func skipToPrevious() {
        if elapsed <= 3, let row = queue?.rowBeforeCurrent {
            load(row: row)
        } else if let row = queue?.current {
            load(row: row)
        }
    }

    func jump(toIndex index: Int) {
        guard let row = queue?.streams.firstIndex(where: { $0.track.index == index }) else { return }
        isPlaying = true
        load(row: row)
        play()
    }

    func cycleRepeat() {
        guard let mode = queue?.repeatMode else { return }
        queue?.repeatMode = mode.next
        queueRevision &+= 1
        discardNextItem()
        prepareNextItem()
    }

    func append(_ page: WatchStreamPage, from offset: Int, source: WatchStreamSource) {
        guard source == self.source else { return }
        queue?.append(page.streams, from: offset, nextOffset: page.nextOffset)
        queueRevision &+= 1
        prepareNextItem()
    }

    func setArtwork(_ image: UIImage, for id: String) {
        guard queue?.currentStream?.artworkID == id else { return }
        artwork = (id, image)
        publishNowPlaying()
    }

    /// Ends playback on the watch and gives the output back.
    func stop() {
        guard queue != nil || isSessionActive else { return }
        isPlaying = false
        isLoading = false
        player.pause()
        player.removeAllItems()
        currentItem = nil
        nextItem = nil
        itemObservation = nil
        queue = nil
        source = nil
        headers = [:]
        artwork = nil
        for (command, target) in commandTargets { command.removeTarget(target) }
        commandTargets = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        deactivate()
    }

    // MARK: - Items

    private func load(row: Int, at position: TimeInterval = 0, skippedByServer: TimeInterval = 0) {
        guard queue?.move(to: row) == true, var stream = queue?.currentStream else { return }
        // An address that starts partway cannot go back to the beginning.
        if skippedByServer == 0 { stream.url = Self.fromTheBeginning(stream.url) }
        nextItem = nil
        requestedPosition = position
        player.removeAllItems()
        let item = makeItem(stream.url)
        skipped = skippedByServer
        adopt(item)
        player.insert(item, after: nil)
        let start = position - skippedByServer
        if start >= 1 { item.seek(to: CMTime(seconds: start, preferredTimescale: 600), completionHandler: nil) }
        // A queue that ran out keeps its rate, so a new item would start by itself.
        if isPlaying { player.play() } else { player.pause() }
        trackChanged()
    }

    /// Makes `item` the one whose failure and end are the playing song's.
    private func adopt(_ item: AVPlayerItem) {
        currentItem = item
        // `.initial` catches a queued song that had already failed before it became the playing one.
        itemObservation = item.observe(\.status, options: [.initial]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let failed = ObjectIdentifier(item)
            Task { @MainActor [weak self] in self?.failed(failed) }
        }
    }

    private func trackChanged() {
        artwork = nil
        publishNowPlaying()
        if let stream = queue?.currentStream { onTrackChange?(stream) }
        prepareNextItem()
        if let source, let queue, queue.needsMore, let offset = queue.nextOffset {
            onNeedsMore?(source, offset)
        }
    }

    private func makeItem(_ url: URL) -> AVPlayerItem {
        let options: [String: Any]? = headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        return AVPlayerItem(asset: AVURLAsset(url: url, options: options))
    }

    private func prepareNextItem() {
        guard nextItem == nil, let currentItem, let row = queue?.following,
              let stream = queue?.streams[row] else { return }
        let item = makeItem(Self.fromTheBeginning(stream.url))
        guard player.canInsert(item, after: currentItem) else { return }
        player.insert(item, after: currentItem)
        nextItem = (item, row)
    }

    private func discardNextItem() {
        if let nextItem { player.remove(nextItem.item) }
        nextItem = nil
    }

    private static func fromTheBeginning(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        // `offset` is the same request on the server's transcoding stream.
        components.queryItems?.removeAll { $0.name == "timeOffset" || $0.name == "offset" }
        return components.url ?? url
    }

    private func finished(_ item: ObjectIdentifier) {
        guard let currentItem, ObjectIdentifier(currentItem) == item else { return }
        guard let row = queue?.following else {
            // The end of the list: stay on the last song, ready to play it again.
            isPlaying = false
            if let last = queue?.current { load(row: last) }
            return
        }
        if let next = nextItem, next.row == row {
            nextItem = nil
            queue?.move(to: row)
            skipped = 0
            adopt(next.item)
            trackChanged()
        } else {
            load(row: row)
        }
    }

    private func failed(_ item: ObjectIdentifier) {
        guard let currentItem, ObjectIdentifier(currentItem) == item else { return }
        if queue?.useFallback() == true, let row = queue?.current {
            load(row: row, at: max(elapsed, requestedPosition), skippedByServer: skipped)
            return
        }
        pause()
        onFailure?()
    }

    private func playerStatusChanged() {
        guard queue != nil else { return }
        isLoading = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        publishNowPlaying()
    }

    // MARK: - System events

    @objc private nonisolated func itemEnded(_ notification: Notification) {
        guard let item = notification.object as? AVPlayerItem else { return }
        let ended = ObjectIdentifier(item)
        Task { @MainActor in finished(ended) }
    }

    @objc private nonisolated func itemStopped(_ notification: Notification) {
        guard let item = notification.object as? AVPlayerItem else { return }
        let stopped = ObjectIdentifier(item)
        Task { @MainActor in failed(stopped) }
    }

    @objc private nonisolated func interrupted(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
        Task { @MainActor in
            guard queue != nil else { return }
            switch type {
            case .began:
                resumesAfterInterruption = isPlaying
                pause()
                // The next play asks for the session again.
                isSessionActive = false
            case .ended:
                if shouldResume, resumesAfterInterruption { play() }
                resumesAfterInterruption = false
            @unknown default:
                break
            }
        }
    }

    @objc private nonisolated func routeChanged(_ notification: Notification) {
        let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        let lostOutput = raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
        Task { @MainActor in
            guard queue != nil else { return }
            if lostOutput { pause() }
            output = Self.output(of: AVAudioSession.sharedInstance().currentRoute)
        }
    }

    // MARK: - Now Playing

    /// The system's Now Playing page and the crown read from these once the watch plays.
    private func registerCommands() {
        guard commandTargets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        handle(center.playCommand) { $0.play() }
        handle(center.pauseCommand) { $0.pause() }
        handle(center.togglePlayPauseCommand) { if $0.isPlaying { $0.pause() } else { $0.play() } }
        handle(center.nextTrackCommand) { $0.skipToNext() }
        handle(center.previousTrackCommand) { $0.skipToPrevious() }
    }

    private func handle(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (WatchPlayer) -> Void) {
        let target = command.addTarget { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in
                if let self { action(self) }
            }
            return .success
        }
        commandTargets.append((command, target))
    }

    private func publishNowPlaying() {
        guard let stream = queue?.currentStream else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: stream.track.title,
            MPMediaItemPropertyPlaybackDuration: stream.track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying && !isLoading ? 1.0 : 0.0
        ]
        if let artist = stream.track.artist { info[MPMediaItemPropertyArtist] = artist }
        if let album = stream.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let artwork { info[MPMediaItemPropertyArtwork] = Self.mediaArtwork(artwork.image) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        // The system's page draws its play button from this, not from the rate.
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    /// Nonisolated because the system asks for the image off the main actor.
    private nonisolated static func mediaArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
