// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// The parts of a song that ListenBrainz needs for a scrobble.
///
/// The memberwise initializer is kept (the custom one lives in the extension below); the
/// offline queue uses it to rebuild tracks from stored listens.
nonisolated struct LBTrackMetadata: Sendable {
    let trackName: String
    let artistName: String
    let releaseName: String?
    /// Track length in whole milliseconds, or `nil` when the song reports no positive duration.
    let durationMs: Int?
}

extension LBTrackMetadata {
    /// Takes title, artist (empty when unknown) and album from `song`, and converts its
    /// duration from seconds to milliseconds.
    nonisolated init(from song: DisplayableSong) {
        let seconds = song.duration
        self.init(
            trackName: song.title,
            artistName: song.artist ?? "",
            releaseName: song.albumName,
            durationMs: seconds > 0 ? Int(seconds * 1000) : nil
        )
    }
}

// MARK: - Wire format for POST /1/submit-listens
//
// These types only exist to be encoded by `ListenBrainzClient`. Optional values are left out
// of the JSON when they are `nil` (synthesized `Encodable` uses `encodeIfPresent`), and keys
// are written in declaration order.

/// Top-level request body: the listen type plus one or more listens.
nonisolated struct LBListenSubmission: Encodable {
    let kind: String
    let entries: [LBListenSubmissionEntry]

    private enum CodingKeys: String, CodingKey {
        case kind = "listen_type"
        case entries = "payload"
    }
}

/// One listen. `listened_at` is absent for "playing_now" notifications.
nonisolated struct LBListenSubmissionEntry: Encodable {
    let timestamp: Int?
    let metadata: LBSubmittedTrack

    private enum CodingKeys: String, CodingKey {
        case timestamp = "listened_at"
        case metadata = "track_metadata"
    }

    init(listenedAt: Int?, track: LBTrackMetadata) {
        timestamp = listenedAt
        metadata = LBSubmittedTrack(track)
    }
}

/// The `track_metadata` object of a listen.
nonisolated struct LBSubmittedTrack: Encodable {
    let title: String
    let artist: String
    let album: String?
    let extras: LBSubmissionExtras

    private enum CodingKeys: String, CodingKey {
        case title = "track_name"
        case artist = "artist_name"
        case album = "release_name"
        case extras = "additional_info"
    }

    init(_ track: LBTrackMetadata) {
        title = track.trackName
        artist = track.artistName
        album = track.releaseName
        extras = LBSubmissionExtras(durationMillis: track.durationMs)
    }
}

/// The `additional_info` object. The client and player names are fixed to "Luma";
/// `duration_ms` is only sent when the length is known.
nonisolated struct LBSubmissionExtras: Encodable {
    let durationMillis: Int?
    let client = "Luma"
    let player = "Luma"

    private enum CodingKeys: String, CodingKey {
        case durationMillis = "duration_ms"
        case client = "submission_client"
        case player = "media_player"
    }
}
