// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// Unified song model for display and playback in Luma.
///
/// Constructed from either a SwiftSonic `Song` (online) or a `DownloadedTrack` (offline).
/// PlayerService, SongRow, and all detail ViewModels work exclusively with this type —
/// SwiftSonic types are DTOs consumed at the API boundary only.
nonisolated struct DisplayableSong: Codable, Hashable, Identifiable, Sendable {
    /// Large API lists are value types; prepare them off the UI executor and publish once.
    /// Queue metadata stays complete, while audio preparation remains limited to the next item.
    static func prepare(
        _ entries: [Song],
        downloadedIDs: Set<String>,
        fallbackCoverArtID: String? = nil,
        sortedBy areInIncreasingOrder: (@Sendable (DisplayableSong, DisplayableSong) -> Bool)? = nil
    ) async throws -> [DisplayableSong] {
        if Task.isCancelled { throw CancellationError() }
        let conversion = Task.detached(priority: .userInitiated) {
            var prepared = [DisplayableSong]()
            prepared.reserveCapacity(entries.count)
            for offset in entries.indices {
                // Polling every 256 entries keeps the cancellation check off the hot path.
                if offset % 256 == 0, Task.isCancelled { throw CancellationError() }
                let entry = entries[offset]
                let converted = DisplayableSong(from: entry, isDownloaded: downloadedIDs.contains(entry.id))
                prepared.append(converted.withFallbackCoverArtID(fallbackCoverArtID))
            }
            if let areInIncreasingOrder { prepared.sort(by: areInIncreasingOrder) }
            if Task.isCancelled { throw CancellationError() }
            return prepared
        }
        return try await withTaskCancellationHandler {
            let prepared = try await conversion.value
            if Task.isCancelled { throw CancellationError() }
            return prepared
        } onCancel: {
            conversion.cancel()
        }
    }

    let id: String
    let title: String
    let artist: String?
    let albumId, albumName, artistId: String?
    /// Preserve OpenSubsonic identities; do not infer featured artists from display strings.
    let contributingArtists: [ArtistID3]?
    let albumArtists: [ArtistID3]?
    let genre: String?
    /// Release year. Used by Siri/library filters; optional because offline
    /// downloads and older persisted queues may not carry one.
    let year: Int?
    let duration: TimeInterval
    var libraryPlayCount: Int?
    var libraryLastPlayed: Date?
    var libraryStarred: Date?
    let trackNumber: Int?
    /// OpenSubsonic disc number (1-based). Nil when the server omits it.
    let discNumber: Int?
    var isDownloaded: Bool
    private(set) var coverArtId: String?
    private(set) var audioFormat: String?
    let contentType: String?
    private(set) var bitRate: Int?
    private(set) var bitDepth: Int?
    private(set) var samplingRate: Int?
    /// Set only on the copy that describes a song Luma plays converted to the
    /// Lossless tier: the values of the server's own file.
    private(set) var conversionSource: LosslessConversionSource? = nil
    let channelCount: Int?
    /// OpenSubsonic comment — used to detect Dolby Atmos tags when channelCount is 2 (JOC).
    let comment: String?
    /// OpenSubsonic content advisory (`explicit`, `notExplicit`, `edited`) or a
    /// server-provided display value such as `E` / `19`.
    let explicitStatus: String?
    /// Per-track and per-album ReplayGain values as the server reports them.
    let replayGainTrackGain, replayGainTrackPeak: Double?
    let replayGainAlbumGain, replayGainAlbumPeak: Double?
    /// OpenSubsonic: always added to the selected mode's gain when present.
    let replayGainBaseGain: Double?
    /// OpenSubsonic: used as fallback when the selected mode's gain is absent.
    let replayGainFallbackGain: Double?
    /// Primary ISRC when the server provides one (Music Haptics / Now Playing).
    let isrc: String?
    /// OpenSubsonic song musicBrainzId (recording identity); optional for old persisted queues.
    let musicBrainzRecordingID: String?
    /// Local download provenance. false means a deliberate stereo/lossy conversion.
    let isOriginalAudio: Bool?
    /// Composer display string (OpenSubsonic).
    let displayComposer: String?
    /// Classical work name (OpenSubsonic `works`).
    let workName: String?
    /// Classical movement label, e.g. `"II. Andante"` (OpenSubsonic `movements`).
    let movementLabel: String?

    var librarySearchDetails: String {
        var fields = (contributingArtists ?? []).map(\.name) + (albumArtists ?? []).map(\.name)
        if let genre { fields.append(genre) }
        if let year { fields.append(String(year)) }
        if AtmosVariantCatalogue.isAtmos(self) { fields.append("Dolby Atmos") }
        // Servers that send `works`/`movements` already index them through these fields;
        // a flat title is parsed once here so "Beethoven 5" or "Op. 67" finds the
        // movements of a work that carries no structured classical metadata.
        if let classical = derivedClassicalWork {
            fields.append(classical.work)
            if let movement = classical.movement { fields.append(movement) }
            if let catalogue = classical.catalogue { fields.append(catalogue) }
        }
        return fields.joined(separator: " ")
    }

    /// Classical structure derived from the title when the server sends none. Server
    /// metadata always wins, and nothing here is displayed unless a surface asked for it.
    var derivedClassicalWork: ClassicalTitleParser.Parsed? {
        if workName?.isEmpty == false || movementLabel?.isEmpty == false { return nil }
        return ClassicalTitleParser.parse(title)
    }

    /// Server payloads occasionally contain an empty/whitespace `coverArt` value.
    /// Treat it as absent so every surface can reuse album artwork before falling back
    /// to a song identifier when no album is known.
    var explicitCoverArtId: String? {
        guard let value = coverArtId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    var effectiveCoverArtId: String {
        explicitCoverArtId ?? albumId.flatMap {
            let value = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        } ?? id
    }

    /// Missing track artwork may reuse known album metadata. Explicit alternate covers win.
    func withFallbackCoverArtID(_ albumCoverID: String?) -> Self {
        guard explicitCoverArtId == nil,
              let cover = albumCoverID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cover.isEmpty else { return self }
        var result = self
        result.coverArtId = cover
        return result
    }

    func showsArtist(inAlbumBy albumArtist: String?) -> Bool {
        guard let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty else { return false }
        guard let albumArtist = albumArtist?.trimmingCharacters(in: .whitespacesAndNewlines), !albumArtist.isEmpty else { return true }
        return artist.compare(albumArtist, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame
    }

    /// Compact classical subtitle for lists / player (`Work · Movement`).
    var classicalSubtitle: String? {
        switch (workName, movementLabel) {
        case let (work?, movement?):
            return "\(work) · \(movement)"
        case let (work?, nil):
            return work
        case let (nil, movement?):
            return movement
        case (nil, nil):
            return nil
        }
    }

    nonisolated init(
        id: String, title: String, artist: String? = nil,
        albumId: String? = nil, albumName: String? = nil, artistId: String? = nil,
        contributingArtists: [ArtistID3]? = nil,
        albumArtists: [ArtistID3]? = nil,
        genre: String? = nil, year: Int? = nil,
        duration: TimeInterval = 0,
        trackNumber: Int? = nil, discNumber: Int? = nil,
        isDownloaded: Bool = false,
        coverArtId: String? = nil, audioFormat: String? = nil,
        contentType: String? = nil,
        bitRate: Int? = nil,
        bitDepth: Int? = nil,
        samplingRate: Int? = nil,
        channelCount: Int? = nil,
        comment: String? = nil, explicitStatus: String? = nil,
        replayGainTrackGain: Double? = nil, replayGainTrackPeak: Double? = nil,
        replayGainAlbumGain: Double? = nil, replayGainAlbumPeak: Double? = nil,
        replayGainBaseGain: Double? = nil, replayGainFallbackGain: Double? = nil,
        isrc: String? = nil,
        musicBrainzRecordingID: String? = nil,
        isOriginalAudio: Bool? = nil,
        displayComposer: String? = nil,
        workName: String? = nil,
        movementLabel: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.albumId = albumId
        self.albumName = albumName
        self.artistId = artistId
        self.contributingArtists = contributingArtists
        self.albumArtists = albumArtists
        self.genre = genre
        self.year = year
        self.duration = duration
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.isDownloaded = isDownloaded
        self.coverArtId = coverArtId
        self.audioFormat = audioFormat
        self.contentType = contentType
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
        self.isrc = isrc
        self.musicBrainzRecordingID = musicBrainzRecordingID
        self.isOriginalAudio = isOriginalAudio
        self.displayComposer = displayComposer
        self.workName = workName
        self.movementLabel = movementLabel
    }
}

extension DisplayableSong {
    /// Online entry point: maps the server DTO field by field and keeps the library
    /// statistics (play count, last played, starred) that only the server knows.
    nonisolated init(from song: Song, isDownloaded: Bool = false) {
        let gain = song.replayGain
        self.init(
            id: song.id,
            title: song.title,
            artist: song.artist,
            albumId: song.albumId,
            albumName: song.album,
            artistId: song.artistId,
            contributingArtists: song.artists,
            albumArtists: song.albumArtists,
            genre: song.genres?.first?.name ?? song.genre,
            year: song.year,
            duration: song.duration.map { TimeInterval($0) } ?? 0,
            trackNumber: song.track,
            discNumber: song.discNumber,
            isDownloaded: isDownloaded,
            coverArtId: song.coverArt,
            audioFormat: song.suffix?.uppercased(),
            contentType: song.contentType,
            bitRate: song.bitRate,
            bitDepth: song.bitDepth,
            samplingRate: song.samplingRate,
            channelCount: song.channelCount,
            comment: song.comment,
            explicitStatus: song.explicitStatus,
            replayGainTrackGain: gain?.trackGain,
            replayGainTrackPeak: gain?.trackPeak,
            replayGainAlbumGain: gain?.albumGain,
            replayGainAlbumPeak: gain?.albumPeak,
            replayGainBaseGain: gain?.baseGain,
            replayGainFallbackGain: gain?.fallbackGain,
            isrc: song.isrc?.first,
            musicBrainzRecordingID: song.musicBrainzId,
            isOriginalAudio: nil,
            displayComposer: song.displayComposer,
            workName: song.works?.first?.name,
            movementLabel: song.movements?.first?.displayLabel
        )
        libraryPlayCount = song.playCount
        libraryLastPlayed = song.played
        libraryStarred = song.starred
    }

    /// Read on the owning ModelContext's executor; only the value snapshot crosses actors.
    nonisolated
    init(from track: DownloadedTrack) {
        // Downloads carry no artist identities, year or classical metadata.
        self.init(
            id: track.songId,
            title: track.title,
            artist: track.artist,
            albumId: track.albumId,
            albumName: track.album,
            artistId: track.artistId,
            contributingArtists: nil,
            albumArtists: nil,
            genre: track.genre,
            year: nil,
            duration: track.durationSeconds.map { TimeInterval($0) } ?? 0,
            trackNumber: track.trackNumber,
            discNumber: track.discNumber,
            isDownloaded: true,
            coverArtId: track.coverArtId,
            audioFormat: track.suffix?.uppercased(),
            contentType: track.mimeType,
            bitRate: track.bitRate,
            bitDepth: track.bitDepth,
            samplingRate: track.samplingRate,
            channelCount: track.channelCount,
            comment: track.comment,
            explicitStatus: track.explicitStatus,
            replayGainTrackGain: track.replayGainTrackGain,
            replayGainTrackPeak: track.replayGainTrackPeak,
            replayGainAlbumGain: track.replayGainAlbumGain,
            replayGainAlbumPeak: track.replayGainAlbumPeak,
            replayGainBaseGain: track.replayGainBaseGain,
            replayGainFallbackGain: track.replayGainFallbackGain,
            isrc: track.isrc,
            musicBrainzRecordingID: track.musicBrainzID,
            isOriginalAudio: track.isOriginalAudio,
            displayComposer: nil,
            workName: nil,
            movementLabel: nil
        )
    }

    /// Streaming-cache entry. Cached tracks are playable from disk but are not
    /// permanent downloads, so `isDownloaded` stays false.
    nonisolated init(from track: CachedTrack) {
        // A blank cached title falls back to the song identifier.
        let storedTitle = track.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.init(
            id: track.songId,
            title: storedTitle.isEmpty ? track.songId : storedTitle,
            artist: track.artist,
            albumId: track.albumId,
            albumName: track.album,
            artistId: track.artistId,
            genre: track.genre,
            year: track.year,
            duration: track.durationSeconds.map { TimeInterval($0) } ?? 0,
            trackNumber: track.trackNumber,
            discNumber: track.discNumber,
            isDownloaded: false,
            coverArtId: track.coverArtId,
            audioFormat: track.audioFormat,
            contentType: track.mimeType
        )
    }

    /// What reaches the listener when the Lossless tier converts this song.
    ///
    /// `deliveredSampleRate`/`deliveredBitDepth` are what the server says its converted
    /// stream carries. Without them the conversion is Luma's own engine, which renders at
    /// `CDLosslessPolicy.deviceRenderSampleRate`.
    nonisolated func convertedToCDLossless(deliveredFormat: String?, deliveredSampleRate: Int? = nil,
                                           deliveredBitDepth: Int? = nil) -> DisplayableSong {
        // Converting twice would overwrite the original file's values with the tier's.
        if conversionSource != nil { return self }
        var converted = self
        converted.conversionSource = LosslessConversionSource(samplingRate: samplingRate, bitDepth: bitDepth,
                                                              audioFormat: audioFormat)
        let rate = deliveredSampleRate ?? CDLosslessPolicy.deviceRenderSampleRate
        converted.samplingRate = min(rate, samplingRate ?? rate, CDLosslessPolicy.sampleRate)
        let depth = deliveredBitDepth ?? bitDepth ?? CDLosslessPolicy.bitDepth
        converted.bitDepth = min(depth, CDLosslessPolicy.bitDepth)
        converted.audioFormat = deliveredFormat ?? audioFormat
        return converted
    }

    /// What reaches the listener when the server transcodes this song to a lossy stream it
    /// described (High Efficiency HE-AAC). The catalogue values of the file are not kept:
    /// re-resolving a lossy copy never upgrades it, the song is resolved again from the queue.
    nonisolated func deliveredAsLossy(codec: String, bitRateKbps: Int?, sampleRate: Int?) -> DisplayableSong {
        var delivered = self
        delivered.audioFormat = codec
        delivered.bitRate = bitRateKbps
        delivered.bitDepth = nil
        delivered.samplingRate = sampleRate ?? samplingRate
        return delivered
    }

    /// The song as the server describes it, before any Lossless-tier conversion.
    nonisolated var beforeConversion: DisplayableSong {
        guard let source = conversionSource else { return self }
        var original = self
        original.conversionSource = nil
        original.samplingRate = source.samplingRate
        original.bitDepth = source.bitDepth
        original.audioFormat = source.audioFormat
        return original
    }

    /// A copy with `isDownloaded` flipped — the 16 fields are otherwise identical. Rebuilding it by hand (as 10
    /// sites did) risks silently dropping a newly-added optional field; this can't.
    func withDownloaded(_ downloaded: Bool) -> DisplayableSong {
        var updated = self
        updated.isDownloaded = downloaded
        return updated
    }

    /// Minimal SwiftSonic `Song` for DownloadService / playlist APIs that still take the DTO.
    func asSong() -> Song {
        // A zero duration means "unknown" here, which the DTO expresses as nil.
        let wholeSeconds: Int? = duration > 0 ? Int(duration) : nil
        return Song(
            id: id, title: title, parent: nil, isDir: false,
            album: albumName, artist: artist, track: trackNumber, year: year, genre: genre,
            coverArt: coverArtId, size: nil, contentType: contentType,
            suffix: audioFormat?.lowercased(), transcodedContentType: nil, transcodedSuffix: nil,
            duration: wholeSeconds, bitRate: bitRate, path: nil, isVideo: false,
            userRating: nil, averageRating: nil, playCount: nil,
            discNumber: discNumber, created: nil, starred: nil,
            albumId: albumId, artistId: artistId, type: nil,
            comment: comment, musicBrainzId: musicBrainzRecordingID,
            artists: contributingArtists, albumArtists: albumArtists,
            bitDepth: bitDepth, samplingRate: samplingRate, channelCount: channelCount,
            explicitStatus: explicitStatus,
            works: workName.map { [Work(name: $0)] },
            movements: movementLabel.map { [Movement(name: $0)] }
        )
    }

    /// Apple Music presents explicit content as `19` in Korean and `E` in other locales.
    /// Literal server values are preserved so a server that already supplies either badge wins.
    func contentAdvisoryLabel(locale: Locale = .current) -> String? {
        guard let raw = explicitStatus?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        let normalized = raw.lowercased().replacingOccurrences(of: " ", with: "")
        if normalized == "notexplicit" || normalized == "edited" || normalized == "clean" {
            return nil
        }
        if normalized.contains("19") { return "19" }
        if normalized == "e" { return "E" }
        if normalized == "explicit" || normalized == "adult" {
            return locale.language.languageCode?.identifier == "ko" ? "19" : "E"
        }
        return nil
    }
}
