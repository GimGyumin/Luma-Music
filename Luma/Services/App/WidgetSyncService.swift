// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import OSLog
import WidgetKit
import UIKit

nonisolated enum WidgetSyncError: Error {
    case sharedContainerUnavailable
}

/// Keeps the App Group shared container in sync with recently played tracks,
/// pinned items and bridged cover art. Widgets derive their colour from the
/// cover itself.
///
/// Called from PlayerService (track change), PinService (pin/unpin), and
/// LumaApp (launch and activation). All writes are idempotent, and playback
/// widgets reload only when what they draw has changed.
actor WidgetSyncService {
    private let modelContainer: ModelContainer
    private let artwork: ArtworkImageCache
    /// Documents/app.luma/coverarts/, the folder DownloadService writes covers into.
    private let localCoversFolder: URL
    private let serverState: ServerState
    private let storageOverride: UserDefaults?

    private var lastSignature: String?
    /// `fullSync` runs on every return to the foreground. Every widget kind needs one redraw per
    /// launch (new kinds and layouts after an update); after that only kinds whose data or cover
    /// files changed are reloaded, so each foregrounding no longer relaunches the widget extension.
    private var didReloadAllThisLaunch = false
    private var isFullSyncRunning = false
    private var coverTasks: [String: Task<Void, Never>] = [:]
    private var lastPlaybackSequence: UInt64 = 0
    private var accountGeneration: UInt64 = 0
    private var accountIdentity: ServerRequestIdentity?

    func clearForLogout() throws {
        accountGeneration &+= 1
        coverTasks.values.forEach { $0.cancel() }
        coverTasks.removeAll()
        lastSignature = nil
        accountIdentity = nil
        writeShared { $0.removeObject(forKey: "luma.widget.server") }
        writeShared { defaults in
            for key in [SharedStorageKey.recentlyPlayedItems, .pinnedItems, .dominantColors,
                        .nowPlayingState, .personalMixes] {
                defaults.removeObject(forKey: key.rawValue)
            }
            let center = WidgetCenter.shared
            center.reloadAllTimelines()
        }
        if storageOverride == nil, let directory = SharedStorage.coverArtCacheDirectory,
           FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    init(
        modelContainer: ModelContainer,
        artworkCache: ArtworkImageCache,
        coversDirectory: URL,
        serverState: ServerState,
        storage: UserDefaults? = nil
    ) {
        self.modelContainer = modelContainer
        artwork = artworkCache
        localCoversFolder = coversDirectory
        self.serverState = serverState
        self.storageOverride = storage
    }

    private func readShared<Value>(_ body: (UserDefaults) -> Value) -> Value {
        if let storageOverride { return body(storageOverride) }
        return SharedStorage.read(body)
    }

    private func writeShared(_ body: @escaping (UserDefaults) -> Void) {
        if let storageOverride { body(storageOverride) }
        else { SharedStorage.writeAndWait(body) }
    }

    private func prepareAccount() async -> ServerRequestIdentity? {
        guard let identity = await MainActor.run(body: {
            serverState.activeServer.flatMap { try? serverState.requestIdentity(for: $0.id) }
        }) else { return nil }
        if accountIdentity != identity {
            let savedServer = readShared { $0.string(forKey: "luma.widget.server") }
            if savedServer != identity.serverID.uuidString {
                try? clearForLogout()
                writeShared { $0.set(identity.serverID.uuidString, forKey: "luma.widget.server") }
            }
            accountIdentity = identity
        }
        return identity
    }

    private func isCurrent(_ identity: ServerRequestIdentity) async -> Bool {
        await MainActor.run { serverState.requestIsCurrent(identity) }
    }

    // MARK: - Now playing + recently played

    func onTrackStarted(_ song: DisplayableSong, isPlaying: Bool = true, publication: PlaybackPublication? = nil) async {
        await publish(song, isPlaying: isPlaying, recordsPlay: true, publication: publication)
    }

    func onPlayStateChanged(isPlaying: Bool, currentSong: DisplayableSong?, publication: PlaybackPublication? = nil) async {
        await publish(currentSong, isPlaying: isPlaying, recordsPlay: isPlaying, publication: publication)
    }

    /// Writes the state and reloads at once; the cover is bridged afterwards and
    /// triggers its own reload. Nothing here waits on the network, so the widget
    /// never lags behind playback while artwork is fetched.
    private func publish(_ song: DisplayableSong?, isPlaying: Bool, recordsPlay: Bool,
                         publication: PlaybackPublication?) async {
        guard let identity = await prepareAccount(), acceptPlaybackPublication(publication) else { return }
        let info = song.map { Self.trackInfo($0, serverID: identity.serverID) }
        let nowPlaying = SharedNowPlayingState(track: info, isPlaying: isPlaying, lastUpdated: Date())
        if let payload = try? JSONEncoder().encode(nowPlaying) {
            writeShared { defaults in
                // Never write while holding the playback lock: without an App Group
                // (a re-signed install) these are the standard defaults, whose
                // change notification waits for the main thread.
                if publication?.isCurrent != false {
                    defaults.set(payload, forKey: SharedStorageKey.nowPlayingState.rawValue)
                }
            }
        }
        if recordsPlay, let info { recordPlay(info) }
        reloadPlaybackWidgetsIfChanged()
        if let song { ensureCover(song.coverArtId ?? song.id) }
    }

    private nonisolated static func trackInfo(_ song: DisplayableSong, serverID: UUID) -> SharedTrackInfo {
        let artID = song.coverArtId ?? song.id
        let bridgedName = DownloadService.coverStorageName(for: artID, serverId: serverID) + ".jpg"
        return SharedTrackInfo(id: song.id,
                               title: LocalizedTitleIndex.song(song.id, song.title),
                               artist: LocalizedTitleIndex.artist(song.artist ?? ""), albumID: song.albumId,
                               coverArtFilename: bridgedName, serverID: serverID.uuidString, coverArtId: artID)
    }

    private func recentItems() -> [SharedTrackInfo] {
        readShared { defaults in
            guard let data = defaults.data(forKey: SharedStorageKey.recentlyPlayedItems.rawValue) else { return [] }
            return (try? JSONDecoder().decode([SharedTrackInfo].self, from: data)) ?? []
        }
    }

    private func recordPlay(_ info: SharedTrackInfo) {
        let previous = recentItems()
        guard previous.first != info else { return }
        // Newest first, one entry per track, at most ten.
        let others = previous.filter { $0.id != info.id }.prefix(9)
        let updated: [SharedTrackInfo] = [info] + others
        guard let payload = try? JSONEncoder().encode(updated) else { return }
        writeShared { $0.set(payload, forKey: SharedStorageKey.recentlyPlayedItems.rawValue) }
    }

    /// Reloads only when something a playback widget draws has changed. There is
    /// deliberately no timer-based delay: the app is often suspended right after a
    /// pause, and a deferred reload would then never run.
    private func reloadPlaybackWidgetsIfChanged() {
        let state: SharedNowPlayingState? = readShared { defaults in
            defaults.data(forKey: SharedStorageKey.nowPlayingState.rawValue)
                .flatMap { try? JSONDecoder().decode(SharedNowPlayingState.self, from: $0) }
        }
        let recent = recentItems().prefix(7)
        let files = ([state?.track].compactMap { $0 } + recent).map { Self.coverStamp($0.coverArtFilename) }
        let signature = [state?.track?.id ?? "", state?.isPlaying == true ? "1" : "0",
                         recent.map(\.id).joined(separator: ",")] + files
        let value = signature.joined(separator: "|")
        guard value != lastSignature else { return }
        lastSignature = value
        reloadWidgets(ofKinds: [WidgetKind.nowPlaying, WidgetKind.recent])
    }

    /// Asks WidgetKit to redraw `kinds`. Injected test storage never reloads anything.
    private func reloadWidgets(ofKinds kinds: [String]) {
        guard storageOverride == nil else { return }
        let center = WidgetCenter.shared
        for kind in kinds {
            center.reloadTimelines(ofKind: kind)
        }
    }

    private nonisolated static func coverStamp(_ filename: String?) -> String {
        guard let filename, let url = SharedStorage.coverArtCacheDirectory?.appendingPathComponent(filename),
              let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        else { return "-" }
        return String(date.timeIntervalSinceReferenceDate)
    }

    /// Bridges a cover for the widget, retrying while the app is still fetching it.
    private func ensureCover(_ coverArtId: String) {
        guard storageOverride == nil, coverTasks[coverArtId] == nil else { return }
        coverTasks[coverArtId] = Task { [weak self] in
            for delay in [0, 2, 8, 20] {
                if delay > 0 {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { break }
                }
                guard let self, !Task.isCancelled else { break }
                if await self.bridgeAndReport(coverArtId) { break }
            }
            await self?.finishCover(coverArtId)
        }
    }

    /// True once the widget has the file.
    private func bridgeAndReport(_ coverArtId: String) async -> Bool {
        let available = (try? await bridgeCoverArt(coverArtId: coverArtId, playbackPriority: true)) ?? false
        if available { reloadPlaybackWidgetsIfChanged() }
        return available
    }

    private func finishCover(_ coverArtId: String) {
        coverTasks[coverArtId] = nil
    }

    /// Nothing is playing when the process starts or is about to end. Without this
    /// a widget kept showing Pause after the app was closed during playback.
    /// Call off the main thread; use `publishStoppedAtTermination` from the app delegate.
    func markPlaybackStopped() {
        var changed = false
        writeShared { changed = Self.setStopped(in: $0) }
        if changed, storageOverride == nil { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// Termination has no time for an actor hop. Writes on the calling thread
    /// because waiting on the storage queue from the main thread can deadlock
    /// when the defaults are the standard ones.
    nonisolated static func publishStoppedAtTermination() {
        if setStopped(in: SharedStorage.defaults) { WidgetCenter.shared.reloadAllTimelines() }
    }

    private nonisolated static func setStopped(in defaults: UserDefaults) -> Bool {
        let key = SharedStorageKey.nowPlayingState.rawValue
        guard let data = defaults.data(forKey: key),
              let state = try? JSONDecoder().decode(SharedNowPlayingState.self, from: data), state.isPlaying,
              let stopped = try? JSONEncoder().encode(SharedNowPlayingState(
                track: state.track, isPlaying: false, lastUpdated: Date())) else { return false }
        defaults.set(stopped, forKey: key)
        return true
    }

    // MARK: - Pinned items

    func syncPinned() async {
        guard let identity = await prepareAccount() else { return }
        let sid = identity.serverID
        let (shared, coverArtIds): ([SharedPinnedItem], [String]) = {
        let context = ModelContext(modelContainer)
        let descriptor = FetchDescriptor<PinnedItem>(predicate: #Predicate { $0.serverId == sid }, sortBy: [SortDescriptor(\PinnedItem.sortOrder)])
        let rows = (try? context.fetch(descriptor)) ?? []
        let shared: [SharedPinnedItem] = rows.compactMap { row in
            guard let kind = Self.widgetKind(forStoredType: row.itemType) else { return nil }
            let heading = LocalizedTitleIndex.translatedAlbum(row.itemId, row.displayName)
                ?? LocalizedTitleIndex.translatedSong(row.itemId, row.displayName)
                ?? LocalizedTitleIndex.artist(row.displayName)
            let bridgedName = row.coverArtId.map { DownloadService.coverStorageName(for: $0, serverId: sid) + ".jpg" }
            return SharedPinnedItem(id: row.itemId, kind: kind, title: heading,
                                    subtitle: LocalizedTitleIndex.artist(row.displaySubtitle),
                                    coverArtFilename: bridgedName)
        }

        return (shared, rows.compactMap(\.coverArtId))
        }()
        guard await isCurrent(identity) else { return }
        let key = SharedStorageKey.pinnedItems.rawValue
        let previous: Data? = readShared { $0.data(forKey: key) }
        let payload = try? JSONEncoder().encode(shared)
        let listChanged = payload != nil && payload != previous
        if listChanged, let payload {
            writeShared { $0.set(payload, forKey: key) }
            // Show the new list at once, then again with any newly bridged covers.
            reloadWidgets(ofKinds: [WidgetKind.pinned])
        }

        // Widgets draw at most six pins.
        let stampsBefore = shared.prefix(6).map { Self.coverStamp($0.coverArtFilename) }
        for id in coverArtIds.prefix(6) {
            guard await isCurrent(identity) else { return }
            _ = try? await bridgeCoverArt(coverArtId: id)
        }
        if listChanged || shared.prefix(6).map({ Self.coverStamp($0.coverArtFilename) }) != stampsBefore {
            reloadWidgets(ofKinds: [WidgetKind.pinned])
        }
        let writtenCount = shared.count
        Logger.widget.debug("syncPinned: wrote \(writtenCount) pinned items to shared defaults")
    }

    /// Maps a stored `PinnedItem.itemType` to the widget's kind; unknown types are skipped.
    private nonisolated static func widgetKind(forStoredType raw: String) -> SharedPinnedItem.Kind? {
        switch PinnedItemType(rawValue: raw) {
        case .album?: return .album
        case .playlist?: return .playlist
        case .song?: return .song
        case .artist?: return .artist
        case nil: return nil
        }
    }

    // MARK: - Full sync (cold start)

    func fullSync() async {
        // Launch and the first foregrounding both call this; the actor is reentrant across
        // its awaits, so a second call would repeat every bridge and reload.
        guard !isFullSyncRunning else { return }
        isFullSyncRunning = true
        defer { isFullSyncRunning = false }
        // AppBootGate can release before the persisted server identity is installed.
        // Wait briefly in the background; if there is no account, do nothing.
        let pollInterval: Duration = .milliseconds(150)
        for _ in 0..<20 where await MainActor.run(body: { serverState.activeServer == nil }) {
            try? await Task.sleep(for: pollInterval)
        }
        await self.syncPinned()

        let recent: [SharedTrackInfo] = SharedStorage.read({ defaults in
            guard let data = defaults.data(forKey: SharedStorageKey.recentlyPlayedItems.rawValue) else { return [] }
            return (try? JSONDecoder().decode([SharedTrackInfo].self, from: data)) ?? []
        })
        let nowPlaying: SharedTrackInfo? = SharedStorage.read({ defaults in
            guard let data = defaults.data(forKey: SharedStorageKey.nowPlayingState.rawValue) else { return nil }
            return (try? JSONDecoder().decode(SharedNowPlayingState.self, from: data))?.track
        })

        // After an app update/reinstall the App Group snapshot can outlive the bridged
        // cover files. Rebuild them from the app's own cover files first.
        for filename in Set(recent.prefix(7).compactMap(\.coverArtFilename)) {
            do {
                try await bridgeCoverFile(filename: filename)
            } catch {
                Logger.widget.debug("bridgeCoverFile failed: \(error.logSummary, privacy: .public)")
            }
        }
        // Then heal anything still missing through the artwork cache, which keeps
        // its own network policy.
        let coverIDs = ([nowPlaying] + recent.prefix(7).map { $0 }).compactMap { $0?.coverArtId }
        for id in Set(coverIDs) {
            _ = try? await bridgeCoverArt(coverArtId: id)
        }

        // New widget kinds and updated layouts need one refresh after the cold snapshot
        // has been written. Individual track events still update only their own kind.
        if storageOverride == nil {
            if !didReloadAllThisLaunch {
                didReloadAllThisLaunch = true
                WidgetCenter.shared.reloadAllTimelines()
            } else {
                // The signature includes the cover-file stamps, so healed covers still redraw.
                reloadPlaybackWidgetsIfChanged()
            }
        }
        Logger.widget.debug("fullSync complete")
    }

    // MARK: - Cover art bridge

    /// Bridges a cover that is already present in the app's local cover directory.
    /// Shared snapshots store the final filename, so this works for older rows that do
    /// not contain a raw server cover id.
    func bridgeCoverFile(filename: String) async throws {
        guard let target = try await coverDestination() else { return }
        let identity = target.identity
        let generation = target.generation
        let sharedURL = target.folder.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: sharedURL.path) { return }
        let base = filename.replacingOccurrences(of: ".jpg", with: "")
        let candidates = [base, base + "@original-v1", base + "@thumb"]
        let sourceFolder = localCoversFolder
        let data = await Task.detached(priority: .utility) { () -> Data? in
            for name in candidates {
                let url = sourceFolder.appendingPathComponent(name)
                if let data = try? Data(contentsOf: url), !data.isEmpty { return data }
            }
            return nil
        }.value
        guard let data, let image = PlatformImage(data: data) else { return }
        let encoded = await widgetJPEG(from: image)
        guard let encoded, await isCurrent(identity), generation == accountGeneration else { return }
        try encoded.write(to: sharedURL, options: .atomic)
    }

    /// Where bridged covers go, plus the account and logout generation a write must still
    /// match when it lands. Nil when nobody is signed in; throws without an App Group.
    private func coverDestination() async throws -> (identity: ServerRequestIdentity, generation: UInt64, folder: URL)? {
        guard let identity = await prepareAccount() else { return nil }
        let generation = accountGeneration
        guard let folder = SharedStorage.coverArtCacheDirectory else { throw WidgetSyncError.sharedContainerUnavailable }
        try SharedStorage.ensureDirectoriesExist()
        return (identity: identity, generation: generation, folder: folder)
    }

    /// Scales a cover down for widgets and encodes it as JPEG, off the actor.
    private func widgetJPEG(from image: PlatformImage) async -> Data? {
        await Task.detached(priority: .utility) {
            image.resized(maxDimension: 480).jpgData(quality: 0.82)
        }.value
    }

    /// Copies a cover from the app's local cache into the App Group shared container
    /// as a JPEG sized for widgets. Returns whether the widget now has the file.
    @discardableResult
    func bridgeCoverArt(coverArtId: String, allowNetwork: Bool = true, playbackPriority: Bool = false) async throws -> Bool {
        guard let target = try await coverDestination() else { return false }
        let identity = target.identity
        let generation = target.generation
        let sharedDir = target.folder

        let storageID = DownloadService.coverStorageName(for: coverArtId, serverId: identity.serverID)
        let sharedURL = sharedDir.appendingPathComponent(storageID + ".jpg")
        let originalPath = localCoversFolder.appendingPathComponent(DownloadService.coverStorageName(for: OriginalArtwork.storageID(coverArtId), serverId: identity.serverID)).path
        let thumbPath = localCoversFolder.appendingPathComponent(DownloadService.coverStorageName(for: "\(coverArtId)@thumb", serverId: identity.serverID)).path
        let basePath = localCoversFolder.appendingPathComponent(storageID).path
        // A replaced or newly downloaded original is newer than the bridged copy.
        let sharedExists = FileManager.default.fileExists(atPath: sharedURL.path)
        let isStale = sharedExists && FileManager.default.fileExists(atPath: originalPath)
            && Self.isNewer(originalPath, than: sharedURL.path)
        if sharedExists, !isStale { return true }

        // Only what is already on the device at full size. A `.hero` request with the
        // network downloads the full-resolution original, which competed with the
        // audio stream at every track start and app activation.
        var sourceImage = await artwork.load(coverArtId: coverArtId, tier: .hero, allowNetwork: false)

        // A cold launch can ask for a widget cover before the artwork cache has decoded
        // the original. Read the app-owned cover files directly; this is the same local
        // artwork the player uses and avoids a network request.
        if sourceImage == nil {
            let paths = [originalPath, thumbPath, basePath]
            let data: Data? = await Task.detached(priority: .utility) { () -> Data? in
                for path in paths {
                    if let data = try? Data(contentsOf: URL(fileURLWithPath: path)), !data.isEmpty {
                        return data
                    }
                }
                return nil
            }.value
            if let data {
                // Bounded decode: the widget needs far less than a multi-MB original.
                sourceImage = await Task.detached(priority: .utility) {
                    ArtworkImageCache.thumbnailImage(from: data, maxDimension: 480)
                }.value
            }
        }

        // Otherwise a small server-sized copy; it is replaced once the original arrives.
        if sourceImage == nil {
            // The playing song's thumbnail may load in the background, as the lock screen's does.
            sourceImage = await artwork.load(coverArtId: coverArtId, tier: .thumb, allowNetwork: allowNetwork,
                                             playbackPriority: playbackPriority)
        }

        let requestedID = coverArtId
        guard let decoded = sourceImage else {
            Logger.widget.debug("bridgeCoverArt: no image available for \(requestedID, privacy: .public)")
            return sharedExists
        }
        let thumbnailJPEG = await widgetJPEG(from: decoded)
        guard let thumbnailJPEG, await isCurrent(identity), generation == accountGeneration else { return sharedExists }
        try thumbnailJPEG.write(to: sharedURL, options: .atomic)
        Logger.widget.debug("bridgeCoverArt: bridged \(requestedID, privacy: .public) (\(thumbnailJPEG.count) bytes)")
        return true
    }

    private nonisolated static func isNewer(_ path: String, than other: String) -> Bool {
        let manager = FileManager.default
        guard let lhs = (try? manager.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
              let rhs = (try? manager.attributesOfItem(atPath: other))?[.modificationDate] as? Date else { return true }
        return lhs > rhs
    }

    private func acceptPlaybackPublication(_ publication: PlaybackPublication?) -> Bool {
        guard let publication else { return true }
        guard publication.isCurrent, publication.sequence >= lastPlaybackSequence else { return false }
        lastPlaybackSequence = publication.sequence
        return true
    }
}
