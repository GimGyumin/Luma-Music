// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

/// Saves collections on the watch for listening without the iPhone or a network. The system
/// downloads in the background, so a song can arrive while the app is not running.
@MainActor
@Observable
final class WatchDownloads {
    nonisolated static let sessionIdentifier = "app.luma.watch.downloads"
    /// Downloads stop short of filling the watch.
    private static let reservedBytes = 500_000_000
    private static let recentCount = 3
    private static let automaticKey = "watch.downloadsRecentMusic"

    private(set) var index = WatchDownloadIndex()
    private(set) var arrived: Set<String> = []
    private(set) var downloading: Set<String> = []
    private(set) var failed: Set<String> = []
    private(set) var isStorageFull = false
    var savesRecentMusic = UserDefaults.standard.bool(forKey: automaticKey) {
        didSet { automaticChanged() }
    }

    /// Answers `.download`, `.browse` and `.artwork`; set by the store.
    @ObservationIgnored var reply: ((WatchRequest) async throws -> WatchReply)?
    /// Asks which account the iPhone is on before anything is filed.
    @ObservationIgnored var renewAccount: (() async -> Void)?
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let delegate: WatchDownloadDelegate
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var filling: Set<WatchCollection> = []

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory),
         configuration: URLSessionConfiguration = .background(withIdentifier: sessionIdentifier)) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var excluded = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
        let delegate = WatchDownloadDelegate(directory: directory)
        self.delegate = delegate
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        if let data = try? Data(contentsOf: indexURL),
           let stored = try? JSONDecoder().decode(WatchDownloadIndex.self, from: data) {
            index = stored
        }
        arrived = index.fileNames.filter { FileManager.default.fileExists(atPath: file($0).path) }
        delegate.listen { [weak self] name, succeeded in
            // Unwrapped here so the task captures a constant, not the weak variable.
            guard let self else { return }
            Task { @MainActor in self.finished(name, succeeded: succeeded) }
        }
        Task {
            // Tasks the system kept running since the last launch.
            downloading.formUnion(await session.allTasks.compactMap(\.taskDescription))
        }
    }

    // MARK: - What the screens show

    func savedCount(of saved: WatchSavedCollection) -> Int {
        saved.songs.count { arrived.contains($0.fileName) }
    }

    func isComplete(_ collection: WatchCollection) -> Bool {
        guard let saved = index[collection], !saved.songs.isEmpty else { return false }
        return savedCount(of: saved) == saved.songs.count
    }

    func isDownloading(_ collection: WatchCollection) -> Bool {
        filling.contains(collection)
            || index[collection]?.songs.contains { downloading.contains($0.fileName) } == true
    }

    func url(ofTrack trackID: String) -> URL? {
        guard let name = index.fileName(ofTrack: trackID), arrived.contains(name) else { return nil }
        return file(name)
    }

    func url(of song: WatchSavedSong) -> URL { file(song.fileName) }

    func cover(_ artworkID: String) -> Data? {
        try? Data(contentsOf: coverURL(artworkID))
    }

    /// Bytes of saved music.
    var usedBytes: Int {
        arrived.reduce(0) { total, name in
            total + ((try? file(name).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    // MARK: - Changes

    /// Shows what was saved under `library`. Other accounts' music stays on disk until they return.
    func use(library: String) {
        guard index.library != library else { return }
        let isFirst = index.library == nil
        index.use(library)
        persist()
        failed = []
        guard !isFirst else { return }
        Task {
            for task in await session.allTasks { task.cancel() }
            downloading = []
            await resume()
        }
    }

    func save(_ collection: WatchCollection, title: String, artworkID: String?, isAutomatic: Bool = false) async {
        await renewAccount?()
        index.save(WatchSavedCollection(collection: collection, title: title, artworkID: artworkID,
                                        isAutomatic: isAutomatic))
        persist()
        await fill(collection)
    }

    func remove(_ collection: WatchCollection) {
        let names = index.remove(collection)
        persist()
        discard(names)
    }

    /// Cancels and deletes songs no saved collection lists any more.
    private func discard(_ names: Set<String>) {
        session.getAllTasks { tasks in
            for task in tasks where names.contains(task.taskDescription ?? "") { task.cancel() }
        }
        for name in names { try? FileManager.default.removeItem(at: file(name)) }
        arrived.subtract(names)
        downloading.subtract(names)
        failed.subtract(names)
    }

    /// Fetches whatever is still missing, after a launch or when the network comes back.
    func resume() async {
        await renewAccount?()
        failed = []
        for saved in index.visible where !isComplete(saved.collection) {
            await fill(saved.collection)
        }
        await refreshRecents()
    }

    private func fill(_ collection: WatchCollection) async {
        guard !filling.contains(collection), let reply else { return }
        filling.insert(collection)
        defer { filling.remove(collection) }
        let library = index.library
        var songs: [WatchSavedSong] = []
        var requests: [(String, URLRequest)] = []
        var offset: Int? = 0
        while let next = offset {
            guard case .streams(let page) = try? await reply(.download(collection, offset: next)),
                  page.library == library else { return }
            for stream in page.streams {
                let name = WatchDownloadIndex.fileName(trackID: stream.track.trackID,
                                                       fileExtension: stream.fileExtension, library: library)
                songs.append(WatchSavedSong(track: stream.track, album: stream.album,
                                            artworkID: stream.artworkID, fileName: name))
                var request = URLRequest(url: stream.url)
                for (header, value) in page.headers { request.setValue(value, forHTTPHeaderField: header) }
                requests.append((name, request))
            }
            offset = page.nextOffset
        }
        // Removed, or the account changed, while the list was arriving.
        guard index.library == library, index[collection] != nil else { return }
        let dropped = index.setSongs(songs, of: collection)
        persist()
        discard(dropped)
        await saveCover(of: collection)
        guard index.library == library else { return }
        let durations = Dictionary(index.collections.flatMap(\.songs).map { ($0.fileName, $0.track.duration) },
                                   uniquingKeysWith: { first, _ in first })
        let onTheWay = downloading.reduce(0) {
            $0 + WatchDownloadIndex.estimatedBytes(duration: durations[$1] ?? 0)
        }
        let waiting = requests.filter { !arrived.contains($0.0) && !downloading.contains($0.0) }
        let fitting = WatchDownloadIndex.count(fitting: waiting.map { durations[$0.0] ?? 0 },
                                               in: availableBytes - Self.reservedBytes - onTheWay)
        isStorageFull = fitting < waiting.count
        for (name, request) in waiting.prefix(fitting) {
            let task = session.downloadTask(with: request)
            task.taskDescription = name
            downloading.insert(name)
            task.resume()
        }
    }

    private func finished(_ name: String, succeeded: Bool) {
        downloading.remove(name)
        if succeeded {
            // A song whose collection was removed while it travelled.
            guard index.fileNames.contains(name) else {
                try? FileManager.default.removeItem(at: file(name))
                return
            }
            arrived.insert(name)
        } else {
            failed.insert(name)
        }
    }

    private func saveCover(of collection: WatchCollection) async {
        guard let saved = index[collection], let id = saved.artworkID ?? saved.songs.first?.artworkID else { return }
        if saved.artworkID == nil {
            var named = saved
            named.artworkID = id
            index.save(named)
            persist()
        }
        guard cover(id) == nil,
              case .artwork(let data) = try? await reply?(.artwork(id: id, pixels: WatchMetrics.gridPixels)) else { return }
        try? data.write(to: coverURL(id))
    }

    // MARK: - Recent music

    private func automaticChanged() {
        UserDefaults.standard.set(savesRecentMusic, forKey: Self.automaticKey)
        if savesRecentMusic {
            Task { await refreshRecents() }
        } else {
            for collection in index.expired(keeping: []) { remove(collection) }
        }
    }

    /// Keeps the last few albums played. Waits for Wi-Fi, which is what it costs least on.
    func refreshRecents() async {
        guard savesRecentMusic, !WatchNetwork.shared.isLowBandwidth, let reply,
              case .items(let page) = try? await reply(.browse(.recentlyPlayed, offset: 0)) else { return }
        let recent = page.elements.filter { $0.kind == .album }.prefix(Self.recentCount)
        for collection in index.expired(keeping: recent.map { .album(id: $0.id) }) { remove(collection) }
        for album in recent {
            await save(.album(id: album.id), title: album.title, artworkID: album.artworkID, isAutomatic: true)
        }
    }

    // MARK: - Files

    /// Returns once the system has handed over every background event.
    func handleBackgroundEvents() async {
        await delegate.waitForEvents()
    }

    private var indexURL: URL { directory.appending(path: "index.json") }

    private func file(_ name: String) -> URL { directory.appending(path: name) }

    private func coverURL(_ artworkID: String) -> URL {
        file("cover-" + WatchDownloadIndex.fileName(trackID: artworkID, fileExtension: "jpg",
                                                    library: index.library))
    }

    private var availableBytes: Int {
        (try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? .max
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(index) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}

/// Moves each finished download into place. The temporary file is gone once the call returns,
/// so this cannot wait for the main actor.
private nonisolated final class WatchDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let directory: URL
    private let lock = NSLock()
    private var onFinish: (@Sendable (String, Bool) -> Void)?
    /// Results that arrived before anyone was listening, as after a relaunch.
    private var early: [(String, Bool)] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var deliveredAllEvents = false

    init(directory: URL) {
        self.directory = directory
    }

    func listen(_ handler: @escaping @Sendable (String, Bool) -> Void) {
        lock.lock()
        onFinish = handler
        let waiting = early
        early = []
        lock.unlock()
        for (name, succeeded) in waiting { handler(name, succeeded) }
    }

    private func report(_ name: String, _ succeeded: Bool) {
        lock.lock()
        let handler = onFinish
        if handler == nil { early.append((name, succeeded)) }
        lock.unlock()
        handler?(name, succeeded)
    }

    func waitForEvents() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if deliveredAllEvents {
                deliveredAllEvents = false
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let waiting = waiters
        waiters = []
        deliveredAllEvents = waiting.isEmpty
        lock.unlock()
        for waiter in waiting { waiter.resume() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let name = downloadTask.taskDescription else { return }
        let response = downloadTask.response as? HTTPURLResponse
        // The server reports a Subsonic error with status 200 and a document instead of audio.
        let type = response?.mimeType ?? ""
        let isAudio = response?.statusCode == 200 && !type.contains("json") && !type.contains("xml")
            && !type.contains("html")
        let destination = directory.appending(path: name)
        try? FileManager.default.removeItem(at: destination)
        let moved = isAudio && (try? FileManager.default.moveItem(at: location, to: destination)) != nil
        report(name, moved)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard error != nil, let name = task.taskDescription else { return }
        report(name, false)
    }
}
