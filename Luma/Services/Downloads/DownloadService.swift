// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import CryptoKit
import SwiftData
import SwiftSonic
import OSLog
import Synchronization

nonisolated struct JellyfinOriginalDownloadSource: Sendable {
    let url: URL
    let expectedSize: Int64?
    let container: String?
}

actor DownloadService: DownloadServiceProtocol {
    /// Bumped on every scoped cover write or removal, by any caller. Readers that
    /// remember a cover was missing (ArtworkImageCache) compare against it, so a
    /// cover saved after the miss is seen immediately.
    nonisolated static let coverStoreRevision = Atomic<Int>(0)
    /// Cover directories already marked as excluded from backup in this process.
    nonisolated static let backupExcludedCoverDirectories = Mutex<Set<URL>>([])

    nonisolated let activity = DownloadActivityFeed()

    nonisolated func downloadActivity(serverId: UUID) -> AsyncStream<DownloadActivity> {
        activity.stream(for: serverId)
    }
    nonisolated let originalArtworkLoader = Mutex<(@Sendable (String, UUID) async -> Bool)?>(nil)

    /// Wired once by AppContainer so explicit audio downloads and cover preparation share
    /// the same original producer. The weak cache capture avoids a service retain cycle.
    nonisolated func setOriginalArtworkLoader(_ loader: @escaping @Sendable (String, UUID) async -> Bool) {
        originalArtworkLoader.withLock { $0 = loader }
    }
    let serverService: any ServerServiceProtocol
    let modelContainer: ModelContainer
    let mediaIdentityService: MediaIdentityService?
    let jellyfinService: JellyfinService?
    let usesUnifiedAudio: Bool
    let downloadsDirectory: URL
    let artworkDirectory: URL
    var progressFeed: AsyncStream<[DownloadProgress]>.Continuation?
    /// Keyed by "songId::serverId" to allow per-track cancellation.
    struct Flight {
        let id: UUID
        let task: Task<Void, Error>
        var consumers: Set<UUID> = []
    }
    var audioFlights: [String: Flight] = [:]
    /// Cover requests are shared by every track that references the same artwork ID. Album
    /// downloads run several audio transfers at once, so a disk-only existence check can race
    /// and issue the same artwork request multiple times before the first write finishes.
    var inFlightCoverTasks: [String: Task<Void, Error>] = [:]
    var albumBatchTasks: [String: Flight] = [:]
    var playlistBatchTasks: [String: Flight] = [:]
    var cancellationTask: Task<Void, Never>?
    var downloadGeneration: UInt64 = 0
    var recoveryInProgress = false
    let journal: BackgroundDownloadJournal
    let transferCoordinator: MediaTransferCoordinator
    let cacheService: (any CacheServiceProtocol)?
    let backgroundDownloads: LumaBackgroundDownloads
    let toastService: ToastService
    /// Small cover fetches stay on a foreground session (background sessions don't support data tasks).
    let coverSession: URLSession

    nonisolated let progressStream: AsyncStream<[DownloadProgress]>

    init(
        serverService: any ServerServiceProtocol,
        modelContainer: ModelContainer,
        toastService: ToastService,
        mediaIdentityService: MediaIdentityService? = nil,
        jellyfinService: JellyfinService? = nil,
        journal: BackgroundDownloadJournal = .shared,
        storageDirectory: URL? = nil,
        transferCoordinator: MediaTransferCoordinator = MediaTransferCoordinator(),
        cacheService: (any CacheServiceProtocol)? = nil
    ) {
        self.serverService = serverService
        self.modelContainer = modelContainer
        self.toastService = toastService
        self.mediaIdentityService = mediaIdentityService
        self.jellyfinService = jellyfinService
        self.journal = journal
        self.transferCoordinator = transferCoordinator
        self.cacheService = cacheService
        self.backgroundDownloads = journal === BackgroundDownloadJournal.shared ? .shared
            : LumaBackgroundDownloads(identifier: "app.luma.tests.\(UUID())", journal: journal)

        let coverConfig = URLSessionConfiguration.default
        ArtworkNetworkPolicy.configure(coverConfig)
        coverConfig.timeoutIntervalForRequest = 60
        coverConfig.timeoutIntervalForResource = 120
        self.coverSession = URLSession(configuration: coverConfig)
        // Warm the shared background media session so suspended downloads keep running.
        _ = LumaBackgroundDownloads.shared

        let documentsRoot = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let base = storageDirectory ?? documentsRoot.appendingPathComponent("app.luma", isDirectory: true)
        self.usesUnifiedAudio = cacheService != nil
        self.downloadsDirectory = base.appendingPathComponent(cacheService != nil ? "audio" : "downloads", isDirectory: true)
        self.artworkDirectory = base.appendingPathComponent("coverarts", isDirectory: true)

        // Only the newest progress batch is buffered; a slow reader skips stale updates.
        let (updates, feed) = AsyncStream<[DownloadProgress]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        progressStream = updates
        progressFeed = feed
    }

    var storageRemovalTask: Task<Void, Never>?

    nonisolated struct OfflineTrack: Sendable {
        let song: DisplayableSong
        let ids: [String]
        let owningAlbumID: String?
        let filePath: String
        let fileSize: Int64
        let compatible: Bool
    }

    /// Home, Discover, album/playlist pages and Spotlight ask for this together on
    /// launch and navigation. Each scan fetches every download, stats every file and
    /// may save count corrections, so overlapping callers share the scan in flight.
    /// No result outlives its scan; a later call always rescans.
    var downloadedSongIDFlights: [UUID: Task<Set<String>, Never>] = [:]

    // MARK: - Single track download

    func download(song: Song, serverId: UUID) async throws {
        try await download(song: song, serverId: serverId, formatOverride: nil)
    }

    func download(song: Song, serverId: UUID, formatOverride: CacheFormat?) async throws {
        let generation = downloadGeneration
        try checkDownloadGeneration(generation)
        try await downloadAudio(song: song, serverId: serverId, albumCoverArtID: nil, generation: generation, formatOverride: formatOverride)
        try checkDownloadGeneration(generation)
        let songCoverArtID = song.coverArt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedCoverArtID = songCoverArtID.flatMap { $0.isEmpty ? nil : $0 } ?? song.albumId ?? song.id
        do {
            try await fetchOriginalCover(id: resolvedCoverArtID, serverId: serverId)
        } catch {
            Logger.download.error("Cover art download failed for '\(song.id, privacy: .public)': \(error.logSummary, privacy: .public)")
        }
        try checkDownloadGeneration(generation)
    }

    func download(album: AlbumID3, serverId: UUID) async throws {
        let generation = downloadGeneration
        try checkDownloadGeneration(generation)
        try await runBatch(key: downloadKey(songId: album.id, serverId: serverId), playlist: false) {
            try await self.performAlbumDownload(album, serverId: serverId, generation: generation)
        }
    }

    // MARK: - Playlist download

    func download(playlist: PlaylistWithSongs, serverId: UUID) async throws {
        let generation = downloadGeneration
        try checkDownloadGeneration(generation)
        try await runBatch(key: downloadKey(songId: playlist.id, serverId: serverId), playlist: true) {
            try await self.performPlaylistDownload(playlist, serverId: serverId, generation: generation)
        }
    }

    func currentDownloadGeneration() -> UInt64 { downloadGeneration }

    // MARK: - Helpers

    func downloadKey(songId: String, serverId: UUID) -> String {
        [songId, serverId.uuidString].joined(separator: "::")
    }

    func publish(progress update: DownloadProgress) {
        progressFeed?.yield([update])
        guard update.progress >= 1 else { return }
        Task { @MainActor in NotificationCenter.default.post(name: .lumaDownloadCompleted, object: nil) }
    }

    /// True only for an HTTP response with a 2xx status code.
    nonisolated static func isSuccessfulHTTP(_ response: URLResponse) -> Bool {
        guard let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }
}
