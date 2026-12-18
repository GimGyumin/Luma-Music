// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// The saved playback state. There is only ever meant to be one row, `id == "current"`.
///
/// The whole queue is kept as JSON so the mini player can come back immediately, with no
/// network request. The current track's display fields are also stored on their own so
/// the mini player can draw them before the queue has been decoded.
///
/// CloudKit cannot enforce uniqueness, so duplicate rows can appear; `PlaybackSessionService`
/// keeps whichever has the latest `lastUpdated`.
@Model
final class PlaybackSession {
    var id: String = "current"
    var currentIndex: Int = 0
    var currentPosition: TimeInterval = 0
    var queueData: Data = Data()

    // Display fields of the current track, copied out of the queue for the mini player.
    var currentTrackId: String?
    var currentTrackTitle: String?
    var currentTrackArtist: String?
    var currentTrackCoverArtId: String?
    var currentTrackDuration: TimeInterval = 0
    var currentTrackIsDownloaded: Bool = false

    var lastUpdated: Date = Date()
    var repeatModeRaw: String = RepeatMode.off.rawValue

    init(
        currentIndex: Int = 0,
        currentPosition: TimeInterval = 0,
        queue: [DisplayableSong] = [],
        currentTrack: DisplayableSong? = nil,
        repeatMode: RepeatMode = .off
    ) {
        id = "current"
        self.currentIndex = currentIndex
        self.currentPosition = currentPosition
        queueData = PlaybackSession.encodedQueue(queue)
        currentTrackId = currentTrack?.id
        currentTrackTitle = currentTrack?.title
        currentTrackArtist = currentTrack?.artist
        currentTrackCoverArtId = currentTrack?.coverArtId
        currentTrackDuration = currentTrack?.duration ?? 0
        currentTrackIsDownloaded = currentTrack?.isDownloaded ?? false
        lastUpdated = Date()
        repeatModeRaw = repeatMode.rawValue
    }

    /// The stored queue, or an empty one when it cannot be decoded.
    func decodedQueue() -> [DisplayableSong] {
        guard let songs = try? JSONDecoder().decode([DisplayableSong].self, from: queueData) else { return [] }
        return songs
    }

    /// The stored repeat mode; unknown raw values fall back to `.off`.
    func decodedRepeatMode() -> RepeatMode {
        RepeatMode(rawValue: repeatModeRaw) ?? .off
    }

    /// Overwrites the saved state. Pass `encodeQueue: false` to keep the stored queue
    /// when it has not changed, which skips re-encoding it.
    func update(
        currentIndex: Int,
        currentPosition: TimeInterval,
        queue: [DisplayableSong],
        currentTrack: DisplayableSong?,
        repeatMode: RepeatMode,
        encodeQueue: Bool = true
    ) {
        self.currentIndex = currentIndex
        self.currentPosition = currentPosition
        if encodeQueue {
            queueData = PlaybackSession.encodedQueue(queue)
        }
        adopt(track: currentTrack, repeatMode: repeatMode)
    }

    /// Copies the display fields of `track` and the repeat mode, and stamps the save time.
    private func adopt(track: DisplayableSong?, repeatMode: RepeatMode) {
        currentTrackId = track?.id
        currentTrackTitle = track?.title
        currentTrackArtist = track?.artist
        currentTrackCoverArtId = track?.coverArtId
        currentTrackDuration = track?.duration ?? 0
        currentTrackIsDownloaded = track?.isDownloaded ?? false
        lastUpdated = Date()
        repeatModeRaw = repeatMode.rawValue
    }

    /// JSON form of `queue`; empty data if encoding fails.
    private static func encodedQueue(_ queue: [DisplayableSong]) -> Data {
        (try? JSONEncoder().encode(queue)) ?? Data()
    }
}
