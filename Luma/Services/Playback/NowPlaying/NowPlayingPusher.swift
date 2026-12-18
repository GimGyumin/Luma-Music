// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// Owns what `PlayerService` must remember between pushes to the system Now Playing surfaces:
/// which pushes are still valid, the resolved ISRC, and the tasks that restate or warm it.
///
/// `PlayerService` still reads the player state and awaits `NowPlayingService`. This type is
/// deliberately not an actor: `PlayerService` owns the only reference, and invalidating has to take
/// effect in the same step as the transport command that caused it.
nonisolated final class NowPlayingPusher {
    /// When to restate the ISRC: Music Haptics usually attaches within 30 to 90 s.
    static let hapticsNudgeDelays: [TimeInterval] = [4, 15, 35, 60]

    /// Identifies the current transport state. A push that started under an older value must not land,
    /// or a late one could restore rate 1 after a pause.
    private(set) var epoch: UInt64 = 0
    /// Preloading the next cover was skipped (background or limited network); retry on activation.
    var needsArtworkPreload = false
    private var resolvedISRC: (songID: String, value: String?)?
    private var hapticsNudge: Task<Void, Never>?
    private var isrcPrefetch: Task<Void, Never>?

    deinit { cancelLookups() }

    func invalidate() { epoch &+= 1 }

    // MARK: - ISRC

    func setISRC(_ isrc: String?, forSongID songID: String) {
        resolvedISRC = (songID, isrc)
    }

    func clearISRC() { resolvedISRC = nil }

    /// The looked-up code when it belongs to `song`, otherwise the server's own tag.
    func isrc(for song: DisplayableSong) -> String? {
        if let resolvedISRC, resolvedISRC.songID == song.id, let value = resolvedISRC.value, !value.isEmpty {
            return value
        }
        return song.isrc
    }

    func startHapticsNudge(_ work: @escaping @Sendable () async -> Void) {
        hapticsNudge?.cancel()
        hapticsNudge = Task { await work() }
    }

    func startISRCPrefetch(_ work: @escaping @Sendable () async -> Void) {
        isrcPrefetch?.cancel()
        isrcPrefetch = Task { await work() }
    }

    func cancelHapticsNudge() {
        hapticsNudge?.cancel()
        hapticsNudge = nil
    }

    func cancelLookups() {
        cancelHapticsNudge()
        isrcPrefetch?.cancel()
        isrcPrefetch = nil
    }

    // MARK: - Snapshots

    /// System metadata for a finite (non-radio) track. The ISRC is read at build time, so a later
    /// rebuild picks up a catalog lookup that finished in between.
    func snapshot(
        for song: DisplayableSong,
        duration: TimeInterval,
        position: TimeInterval,
        rate: Float,
        artwork: (url: URL?, headers: [String: String]) = (nil, [:]),
        queue: (index: Int, count: Int),
        publication: PlaybackPublication,
        timestamp: Date = Date()
    ) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            title: song.title, artist: song.artist, album: song.albumName,
            duration: duration, position: position, playbackRate: rate,
            artworkURL: artwork.url, artworkHeaders: artwork.headers,
            coverArtId: song.explicitCoverArtId,
            albumId: song.albumId,
            albumArtist: song.albumArtists?.first?.name,
            trackNumber: song.trackNumber, discNumber: song.discNumber,
            isLiveStream: false, radioStationName: nil,
            isrc: isrc(for: song),
            trackId: song.id,
            queueIndex: queue.index, queueCount: queue.count,
            publication: publication,
            timestamp: timestamp
        )
    }

    /// An explicit rate wins; otherwise the system clock runs only while audio is playing.
    static func rate(requested: Float?, playbackState: PlaybackState) -> Float {
        requested ?? (playbackState == .playing ? 1 : 0)
    }

    /// Keeps the published elapsed time inside a known duration; an unknown one leaves it as is.
    static func position(_ position: TimeInterval, duration: TimeInterval) -> TimeInterval {
        duration > 0 ? min(position, duration) : position
    }
}
