// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Synchronization
import CryptoKit
import ImageIO
import OSLog
import UIKit

// MARK: - ArtworkTier

/// Named decode resolution tier for cover art.
///
/// Tier determines both the pixel dimension passed to CGImageSourceCreateThumbnailAtIndex
/// and the disk/RAM cache key suffix (`id@thumb`, `id@grid`, `id@hero`).
nonisolated enum ArtworkTier: String, Sendable, CaseIterable {
    /// 240 px — list rows, queue rows, mini player, Wrapped cards.
    case thumb
    /// 480 px — shelf and grid tiles (about 140–240 pt). Before this tier they were
    /// drawn from the 240 px thumbnail and looked soft on 3x screens.
    case grid
    /// 1200 px — detail view heroes, full-player cover, lock screen artwork.
    case hero

    var decodePixels: Int {
        switch self {
        case .thumb: 240
        case .grid: 480
        case .hero: 1200
        }
    }

    /// Picks the decode tier for a `CoverArtView` size hint (pixels at 2x, as
    /// `CoverArtCard` passes it). Sizes at or below the thumbnail stay `thumb`;
    /// the hero threshold (480) is unchanged so large surfaces keep 1200 px.
    static func resolve(requestedPixels: Int?) -> ArtworkTier {
        let size = requestedPixels ?? 0
        if size >= 480 { return .hero }
        if size > ArtworkTier.thumb.decodePixels { return .grid }
        return .thumb
    }
}

// MARK: - CoverFetchGate

/// Limits concurrent server cover fetches so they cannot saturate the TCP connection pool
/// shared with the active audio stream. Uses a continuation-based semaphore so callers
/// are suspended (not blocked) while waiting for a slot.
typealias CoverFetchGate = CoverDecodeGate

// MARK: - ArtworkImageCache

/// Shared in-memory cache for cover art PlatformImages, keyed by `"\(coverArtId)@\(tier)"`.
///
/// Two decode tiers keep memory and decode cost proportional to display context:
///   • thumb (240 px) — list rows, grid cells, Wrapped cards, mini player
///   • hero  (1200 px) — detail view heroes, full-player cover, lock screen artwork
///
/// Both tiers for the same id can coexist in RAM. LRU eviction is unified across tiers;
/// a byte budget prevents hero images from occupying hundreds of MB.
///
/// Resolution order: permanent original/download → RAM → tiered disk cache → server.
///
/// Original/downloaded bytes are preserved separately; UI surfaces decode bounded thumbnails
/// from those bytes through a concurrency gate. Streaming derivatives are fallback caches only.
@MainActor
@Observable
final class ArtworkImageCache {
    /// Not observed — CoverArtView copies results into `@State`. Observing this dictionary
    /// invalidated every parent that touched the cache (Home destinations, Discover, etc.).
    @ObservationIgnored
    var decodedImages = CostBoundedCache<String, PlatformImage>(
        countLimit: 110, costLimit: 48 * 1024 * 1024
    )
    @ObservationIgnored
    var cacheGeneration = 0
    @ObservationIgnored var accountScope: ServerRequestIdentity?
    /// The account-scoped prefix is immutable until the active account changes. Caching it
    /// avoids re-hashing the server URL/username and formatting 32 hex bytes on every palette
    /// lookup/store (hundreds of calls during album preparation and view bodies).
    @ObservationIgnored var presentationKeyPrefix: String?
    @ObservationIgnored var presentationKeyServerID: UUID?
    @ObservationIgnored var presentationKeyBaseURL: String?
    @ObservationIgnored var presentationKeyUsername: String?
    @ObservationIgnored var localImageSources = CostBoundedCache<String, String>(countLimit: 110, costLimit: 110)
    /// Covers recently confirmed to have no original/legacy file on disk. Each probe
    /// is two `DownloadService` actor hops, several SHA256 storage names and `stat`s,
    /// and every visible cell re-entry repeated it even for a RAM hit. The entry is
    /// short-lived and is dropped when an original is installed or the cover is
    /// invalidated, so a fresh download is picked up promptly.
    /// The value is `DownloadService.coverStoreRevision` at the miss; any later
    /// cover write makes the entry stale.
    @ObservationIgnored var missingLocalCovers = ExpiringBoundedCache<String, Int>(
        countLimit: 1024, costLimit: 1024, lifetime: 30
    )
    /// Number of times a local-original path had to be resolved on disk. Exposed for tests and
    /// diagnostics; the fast path below must not increment it once a locally decoded image is
    /// already in RAM.
    @ObservationIgnored var diskCoverResolutionCount = 0
    /// Coalesces concurrent `load` calls for the same tier key (Home + Discover often
    /// request the same album thumb twice → duplicate network + flaky ImageIO decode).
    @ObservationIgnored
    var inFlight: [String: Task<PlatformImage?, Never>] = [:]
    @ObservationIgnored var paletteRevisions: [String: UInt64] = [:]
    @ObservationIgnored var presentationPreferences: [String: AlbumArtworkPreference] = [:]
    struct OriginalFlight {
        let id: UUID
        let task: Task<Bool, Never>
        var consumers: Set<UUID>
    }
    @ObservationIgnored var originalFlights: [String: OriginalFlight] = [:]
    struct NetworkFailure {
        let retryDate: Date
        let transient: Bool
        let networkRevision: UInt64
    }
    @ObservationIgnored
    var failedNetworkLoadUntil = CostBoundedCache<String, NetworkFailure>(countLimit: 256, costLimit: 256)
    nonisolated static let networkFailureCooldown: TimeInterval = 60

    let downloadService: any DownloadServiceProtocol
    let libraryService: any LibraryServiceProtocol
    let accountService: (any ServerServiceProtocol)?
    let serverState: ServerState?
    let artworkSession: URLSession
    /// Carries the playing song's cover only, so covers on a scrolling page cannot hold
    /// its connections.
    let playbackArtworkSession: URLSession
    let usesBackgroundArtworkSession: Bool
    private let presentationDefaults: UserDefaults
    // Caps in-flight server cover fetches to prevent saturating the TCP connection pool.
    let fetchGate = CoverFetchGate(limit: 2)
    let playbackFetchGate = CoverFetchGate(limit: 2)
    let preparationFetchGate = CoverFetchGate(limit: 4)
    let decodeGate = CoverDecodeGate(limit: 2)

    init(downloadService: any DownloadServiceProtocol, libraryService: any LibraryServiceProtocol, serverService: (any ServerServiceProtocol)? = nil, session: URLSession? = nil, serverState: ServerState? = nil, presentationDefaults: UserDefaults = .standard) {
        self.downloadService = downloadService
        self.libraryService = libraryService
        self.accountService = serverService
        self.serverState = serverState ?? serverService?.state
        self.presentationDefaults = presentationDefaults
        // Thirty-second request/resource timeouts and at most two connections per host.
        let configuration = URLSessionConfiguration.default
        ArtworkNetworkPolicy.configure(configuration)
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 30
        configuration.httpMaximumConnectionsPerHost = 2
        self.artworkSession = session ?? URLSession(configuration: configuration)
        self.playbackArtworkSession = session ?? URLSession(configuration: configuration)
        // An injected transport owns all its requests, including bulk originals.
        usesBackgroundArtworkSession = session == nil
    }

    /// A track/album download can write a legacy cover file without going through
    /// this cache. Forget recent "no local cover" results so it is picked up at once.
    func localArtworkMayHaveChanged() {
        missingLocalCovers.removeAll()
    }

    var allowsNetworkDownloads: Bool {
        ArtworkNetworkPolicy.allowsDownload(isOnline: serverState?.isOnline ?? true,
                                           isCellular: serverState?.isCellularConnection ?? false)
    }

    // MARK: - Public API

    /// Account-scoped, persisted layout facts. A cache lookup never decodes an image.
    func preparedPalette(for coverArtId: String) -> ArtworkPalette? {
        ColorCache.palette(for: presentationKey(coverArtId))
    }

    func storePreparedPalette(_ palette: ArtworkPalette, for coverArtId: String) {
        ColorCache.store(palette, for: presentationKey(coverArtId))
        ColorCache.store(palette, for: coverArtId, scope: accountScope?.serverID.uuidString)
    }

    func preparePlaceholderColor(for coverArtId: String, from thumbnail: PlatformImage) async {
        guard preparedPalette(for: coverArtId) == nil else { return }
        let token = palettePreparationToken(for: coverArtId)
        let palette = await Task.detached(priority: .utility) {
            AlbumColorAnalyzer.generateArtworkPalette(from: thumbnail, bottomStrip: false)
        }.value
        guard !Task.isCancelled, token == palettePreparationToken(for: coverArtId),
              preparedPalette(for: coverArtId) == nil, var palette else { return }
        palette.isProvisional = true
        storePreparedPalette(palette, for: coverArtId)
    }

    func artworkPreference(for albumId: String) -> AlbumArtworkPreference {
        let key = presentationKey(albumId) + ":preference"
        if let preference = presentationPreferences[key] { return preference }
        let preference = AlbumArtworkPreference(rawValue: presentationDefaults.string(forKey: key) ?? "") ?? .automatic
        presentationPreferences[key] = preference
        return preference
    }

    func setArtworkPreference(_ preference: AlbumArtworkPreference, for albumId: String) {
        let key = presentationKey(albumId) + ":preference"
        presentationPreferences[key] = preference
        presentationDefaults.set(preference.rawValue, forKey: key)
    }

    func resetArtworkPreferences() {
        presentationPreferences.removeAll()
        for key in presentationDefaults.dictionaryRepresentation().keys
            where key.hasPrefix("luma.albumArtwork.") && key.hasSuffix(":preference") {
            presentationDefaults.removeObject(forKey: key)
        }
    }

    /// Fences a preparation result against account changes, replacement artwork, and eviction.
    func palettePreparationToken(for coverArtId: String) -> String {
        let key = presentationKey(coverArtId)
        return "\(cacheGeneration)#\(paletteRevisions[key, default: 0])#\(key)"
    }

    private func presentationKey(_ id: String) -> String {
        synchronizeAccount()
        let account = accountService?.state.activeServer ?? serverState?.activeServer
        let serverID = account?.id
        let baseURL = account?.baseURL
        let username = account?.username
        if let presentationKeyPrefix,
           presentationKeyServerID == serverID,
           presentationKeyBaseURL == baseURL,
           presentationKeyUsername == username {
            return presentationKeyPrefix + ArtworkIdentity.key(id)
        }
        let identity = account.map {
            SHA256.hash(data: Data(($0.baseURL + "|" + $0.username).utf8))
                .map { String(format: "%02x", $0) }.joined()
        } ?? "anonymous"
        let scope = (accountScope?.serverID.uuidString ?? account?.id.uuidString ?? "unscoped") + ":" + identity
        let prefix = "luma.albumArtwork.\(scope)."
        presentationKeyPrefix = prefix
        presentationKeyServerID = serverID
        presentationKeyBaseURL = baseURL
        presentationKeyUsername = username
        return prefix + ArtworkIdentity.key(id)
    }

    /// Returns the cached image for the given tier synchronously, or nil if not yet loaded.
    /// Does not trigger a fetch — call load(coverArtId:tier:) for that.
    func cached(for coverArtId: String?, tier: ArtworkTier = .thumb) -> PlatformImage? {
        guard let id = coverArtId else { return nil }
        return recentlyUsedImage(forKey: memoryKey(id: id, tier: tier))
    }

    /// Read-only sync lookup — no LRU touch, no fetch.
    func cachedImage(for id: String, tier: ArtworkTier = .thumb) -> PlatformImage? {
        decodedImages[memoryKey(id: id, tier: tier)]
    }

    /// Returns the image from cache if available; otherwise fetches from disk or (optionally) server.
    /// The `tier` determines both decode resolution and which disk/RAM bucket is checked.
    /// Set `allowNetwork` to `false` for offline fallbacks — disk only, no HTTP.
    @discardableResult
    func load(
        coverArtId: String?,
        tier: ArtworkTier = .thumb,
        allowNetwork: Bool = true,
        playbackPriority: Bool = false
    ) async -> PlatformImage? {
        guard let coverArtId = coverArtId?.trimmingCharacters(in: .whitespacesAndNewlines), !coverArtId.isEmpty else { return nil }

        let ramKey = memoryKey(id: coverArtId, tier: tier)
        let generation = cacheGeneration

        // A locally decoded image already in RAM is the same authoritative bytes. Resolving
        // the original path again on every visible-cell re-entry cost an actor hop and two to
        // four file-system probes per load. `localImageSources` and the RAM entry are cleared
        // together by `originalWasInstalled`/`invalidate`, so this cannot return another cover.
        if localImageSources.value(forKey: ramKey) != nil, let hit = recentlyUsedImage(forKey: ramKey) {
            return hit
        }

        // Original/downloaded artwork is authoritative, even if an older streaming thumbnail is in RAM.
        if let local = await loadPlainDiskCover(coverArtId: coverArtId, tier: tier) { return isCurrent(generation) ? local : nil }
        guard isCurrent(generation), !Task.isCancelled else { return nil }

        // 1. RAM hit.
        if let hit = recentlyUsedImage(forKey: ramKey) { return hit }

        // Callers asking for the same key and options share one load instead of duplicating the fetch.
        let flightKey = "\(cacheGeneration)#\(ramKey)#\(allowNetwork)#\(playbackPriority)"
        let loadTask: Task<PlatformImage?, Never>
        if let running = inFlight[flightKey] {
            loadTask = running
        } else {
            loadTask = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled else { return nil as PlatformImage? }
                defer { self.inFlight[flightKey] = nil }
                return await self.loadUncached(
                    coverArtId: coverArtId,
                    key: ramKey,
                    tier: tier,
                    allowNetwork: allowNetwork,
                    playbackPriority: playbackPriority
                )
            }
            inFlight[flightKey] = loadTask
        }
        let loaded = await loadTask.value
        return isCurrent(generation) ? loaded : nil
    }

    /// Visible artwork retries transient failures without requiring a new view instance.
    func loadVisibleArtwork(coverArtId: String, tier: ArtworkTier, allowNetwork: Bool = true,
                            playbackPriority: Bool = false) async -> PlatformImage? {
        let failureKey = memoryKey(id: coverArtId, tier: tier)
        let generation = cacheGeneration
        var bestImage: PlatformImage?
        // A temporary failure (a cold start, a Siri launch, a weak signal) is tried
        // again after 2, 8, 20 and 45 seconds instead of leaving the cover blank;
        // leaving the screen cancels the wait. With a smaller copy to show, two retries do.
        let backoff: [Double] = [0, 2, 8, 20, 45]
        for attempt in 0..<backoff.count {
            guard !Task.isCancelled, isCurrent(generation) else { return nil }
            let image = await load(coverArtId: coverArtId, tier: tier, allowNetwork: allowNetwork,
                                   playbackPriority: playbackPriority)
            guard !Task.isCancelled, isCurrent(generation) else { return nil }
            // A smaller copy can stand in after a failure; keep trying for the requested one.
            if let image { bestImage = image }
            guard attempt + 1 < (bestImage == nil ? backoff.count : 3), allowNetwork, allowsNetworkDownloads,
                  let failure = failedNetworkLoadUntil[failureKey], failure.transient else { break }
            let delay = max(failure.retryDate.timeIntervalSinceNow, backoff[attempt + 1])
            do { try await Task.sleep(for: .seconds(delay)) }
            catch { return nil }
        }
        return bestImage
    }

    /// Every decode tier, in the order their RAM entries are dropped.
    nonisolated static let bothTiers: [ArtworkTier] = ArtworkTier.allCases

    func invalidatePreparedPalette(for coverArtId: String) {
        let key = presentationKey(coverArtId)
        paletteRevisions[key, default: 0] &+= 1
        ColorCache.remove(for: key)
        ColorCache.remove(for: coverArtId, scope: accountScope?.serverID.uuidString)
    }
}
