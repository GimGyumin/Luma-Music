// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import MediaPlayer
import OSLog
import UIKit

/// Manages MPNowPlayingInfoCenter + MPRemoteCommandCenter.
/// Active from v1 (lockscreen, Control Center, AirPods, Apple Watch).
/// Architected as the direct extension point for CarPlay (v1.2) — no refactor needed.
actor NowPlayingService: NowPlayingServiceProtocol {
    enum RemoteCommand: Sendable {
        case play
        case pause
        case toggle
        case next
        case previous
        case seek(TimeInterval)
    }

    let playerService: any PlayerServiceProtocol
    let artworkLoader = ArtworkLoader()
    let artworkImageCache: ArtworkImageCache
    let serverState: ServerState?
    let favoritesService: (any FavoritesServiceProtocol)?
    let applePlaybackArtwork: ApplePlaybackArtworkLoader?
    /// Album id → the cover a downloaded album stored during library preparation. Lets the lock
    /// screen prefer downloaded artwork over a server fetch, matching the in-app player.
    let preparedCoverIdProvider: (@MainActor @Sendable (String?) -> String?)?
    var nowPlayingEntityPublisher: AnyObject?
    var commandsRegistered = false
    var currentSong: NowPlayingSnapshot?
    var artworkGeneration = 0
    var artworkLoadGeneration: Int?
    var hasArtwork = false
    var finalArtworkImage: PlatformImage?
    var localArtworkTask: Task<Void, Never>?
    var dedicatedArtworkTask: Task<Void, Never>?
    var dedicatedArtworkTaskGeneration: Int?
    var entityPublicationTask: Task<Void, Never>?
    var artworkRetryDate = Date.distantPast
    var artworkRetryAttempt = 0
    var artworkRetryTask: Task<Void, Never>?
    /// Waits between a failed cover load and the next try. The first is short: a cover that fails right
    /// after a cold start or a Siri launch is usually waiting for the server client, not for a long outage.
    nonisolated static let artworkRetryDelays: [TimeInterval] = [3, 8, 20, 45, 90]
    nonisolated static var maximumArtworkRetryAttempts: Int { artworkRetryDelays.count }

    nonisolated static func artworkRetryDelay(afterFailure attempt: Int) -> TimeInterval {
        artworkRetryDelays[min(max(attempt, 1), artworkRetryDelays.count) - 1]
    }
    let artworkRevision = NowPlayingArtworkRevision()
    nonisolated let playbackRevision = NowPlayingArtworkRevision()
    var playbackGeneration = 0
    var lastPublicationSequence: UInt64 = 0
    /// Failed current-track artwork is retried with a bounded exponential backoff and once
    /// again on foreground entry. This avoids both a blank Watch/lock screen and an endless
    /// 30-second network retry loop for tracks whose server artwork is permanently missing.
    var pendingArtwork: (snapshot: NowPlayingSnapshot, headers: [String: String])?
    var foregroundRetryObserver: NSObjectProtocol?
    var originalArtworkObserver: NSObjectProtocol?
    /// Remote events can arrive in a burst (for example a lock-screen tap followed by an
    /// AirPods gesture). Keep their order instead of letting detached tasks race each other.
    var remoteCommandTail: Task<Void, Never>?
    var remoteSeekTask: Task<Void, Never>?

    init(
        playerService: any PlayerServiceProtocol,
        artworkImageCache: ArtworkImageCache,
        serverState: ServerState? = nil,
        favoritesService: (any FavoritesServiceProtocol)? = nil,
        applePlaybackArtwork: ApplePlaybackArtworkLoader? = nil,
        preparedCoverIdProvider: (@MainActor @Sendable (String?) -> String?)? = nil
    ) {
        self.playerService = playerService
        self.artworkImageCache = artworkImageCache
        self.serverState = serverState
        self.favoritesService = favoritesService
        self.applePlaybackArtwork = applePlaybackArtwork
        self.preparedCoverIdProvider = preparedCoverIdProvider
    }

    func stop() async {
        await stop(publication: nil)
    }

    func stop(publication: PlaybackPublication?) async {
        guard let revision = beginPublication(publication) else { return }
        localArtworkTask?.cancel()
        localArtworkTask = nil
        cancelDedicatedArtwork()
        finalArtworkImage = nil
        remoteCommandTail?.cancel()
        remoteCommandTail = nil
        remoteSeekTask?.cancel()
        remoteSeekTask = nil
        artworkRetryTask?.cancel()
        artworkRetryTask = nil
        artworkGeneration &+= 1
        let generation = artworkGeneration
        currentSong = nil
        pendingArtwork = nil
        hasArtwork = false
        artworkRetryAttempt = 0
        artworkRetryDate = .distantPast
        if #available(iOS 27.0, *),
           let publisher = nowPlayingEntityPublisher as? LumaNowPlayingEntityPublisher {
            let predecessor = entityPublicationTask
            predecessor?.cancel()
            entityPublicationTask = Task { [playbackRevision] in
                await predecessor?.value
                guard !Task.isCancelled else { return }
                await publisher.stop(isCurrent: { publication?.isCurrent != false && playbackRevision.accept(revision) })
            }
        }
        await commitNowPlaying(publication, revision: revision) {
            guard artworkRevision.accept(generation) else { return }
            NowPlayingMetadataSink.info = nil
        }
    }

    func clearArtworkCache() async {
        await artworkLoader.clearCache()
    }

}
