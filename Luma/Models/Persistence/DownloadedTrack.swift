// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// A song file stored on the device for offline playback, with its metadata copied alongside.
@Model
final class DownloadedTrack {
    var id: UUID
    /// Identity owned by Luma rather than the server. Older rows take `id.uuidString` when first needed;
    /// the property is optional so adding it stays a lightweight migration that loses no data.
    var localStableID: String?
    var songId: String
    /// The id the server uses for this song today. `songId` stays the original key, because file names
    /// on disk and saved queues refer to it; ID reconciliation must leave `songId` untouched.
    var currentRemoteID: String?
    var legacyRemoteIDs: [String]?
    var jellyfinID: String?
    var serverId: UUID
    var albumId: String?
    var filePath: String        // path inside the shared Documents/app.luma/audio/ folder
    var fileSize: Int64
    var mimeType: String
    /// Optional so older stores migrate lightly; files whose origin is unknown never count as Atmos originals.
    var isOriginalAudio: Bool?
    var downloadedAt: Date
    // Copies of the song's metadata, so offline lists render without the server.
    var title: String
    var artist: String?
    var artistId: String?
    var album: String?
    var trackNumber: Int?
    var discNumber: Int?
    var durationSeconds: Int?
    var mediaPath: String?
    var musicBrainzID: String?
    var isrc: String?
    var coverArtId: String?
    var suffix: String?
    var genre: String?
    /// Format details used offline to pick a playback engine (Atmos and multichannel go to AVPlayer).
    var bitRate: Int?
    var bitDepth: Int?
    var samplingRate: Int?
    var channelCount: Int?
    var comment: String?
    /// Optional, so existing rows need no rewrite when the store migrates.
    var explicitStatus: String?
    // ReplayGain values recorded at download time, so loudness normalization works offline.
    var replayGainTrackGain: Double?
    var replayGainTrackPeak: Double?
    var replayGainAlbumGain: Double?
    var replayGainAlbumPeak: Double?
    var replayGainBaseGain: Double?
    var replayGainFallbackGain: Double?

    init(
        id: UUID = UUID(),
        localStableID: String? = nil,
        songId: String,
        currentRemoteID: String? = nil,
        legacyRemoteIDs: [String]? = nil,
        jellyfinID: String? = nil,
        serverId: UUID,
        albumId: String? = nil,
        filePath: String,
        fileSize: Int64,
        mimeType: String,
        isOriginalAudio: Bool? = nil,
        downloadedAt: Date = .now,
        title: String,
        artist: String? = nil,
        artistId: String? = nil,
        album: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        durationSeconds: Int? = nil,
        mediaPath: String? = nil,
        musicBrainzID: String? = nil,
        isrc: String? = nil,
        coverArtId: String? = nil,
        suffix: String? = nil,
        genre: String? = nil,
        bitRate: Int? = nil,
        bitDepth: Int? = nil,
        samplingRate: Int? = nil,
        channelCount: Int? = nil,
        comment: String? = nil,
        explicitStatus: String? = nil,
        replayGainTrackGain: Double? = nil,
        replayGainTrackPeak: Double? = nil,
        replayGainAlbumGain: Double? = nil,
        replayGainAlbumPeak: Double? = nil,
        replayGainBaseGain: Double? = nil,
        replayGainFallbackGain: Double? = nil
    ) {
        self.id = id
        // Without explicit values, the local identity mirrors `id` and the server id starts as `songId`.
        self.localStableID = localStableID ?? id.uuidString
        self.songId = songId
        self.currentRemoteID = currentRemoteID ?? songId
        self.legacyRemoteIDs = legacyRemoteIDs
        self.jellyfinID = jellyfinID
        self.serverId = serverId
        self.albumId = albumId
        self.filePath = filePath
        self.fileSize = fileSize
        self.mimeType = mimeType
        self.isOriginalAudio = isOriginalAudio
        self.downloadedAt = downloadedAt
        self.title = title
        self.artist = artist
        self.artistId = artistId
        self.album = album
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.durationSeconds = durationSeconds
        self.mediaPath = mediaPath
        self.musicBrainzID = musicBrainzID
        self.isrc = isrc
        self.coverArtId = coverArtId
        self.suffix = suffix
        self.genre = genre
        self.bitRate = bitRate
        self.bitDepth = bitDepth
        self.samplingRate = samplingRate
        self.channelCount = channelCount
        self.comment = comment
        self.explicitStatus = explicitStatus
        self.replayGainTrackGain = replayGainTrackGain
        self.replayGainTrackPeak = replayGainTrackPeak
        self.replayGainAlbumGain = replayGainAlbumGain
        self.replayGainAlbumPeak = replayGainAlbumPeak
        self.replayGainBaseGain = replayGainBaseGain
        self.replayGainFallbackGain = replayGainFallbackGain
    }
}
