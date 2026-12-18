// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftSonic

/// Display grouping only. Server IDs and server-owned album contents remain intact.
nonisolated enum AtmosAlbumPolicy {
    /// Delivery-edition labels: "(Dolby Atmos)", "[Dolby Atmos Edition]",
    /// "- Spatial Audio", "(Atmos Mix)", "(2023 Dolby Atmos Mix)". Recording labels
    /// such as Live, Remix, Deluxe or Remaster are never removed.
    static let deliveryLabel = #"(?:\d{4}\s+)?(?:dolby\s+atmos|atmos|spatial\s+audio)(?:\s+(?:mix|version|edition|master))?"#

    static func baseName(_ name: String) -> String {
        name.replacingOccurrences(
            of: #"(?i)\s*(?:[\[(]\s*"# + deliveryLabel + #"\s*[\])]|[-–—:]\s*"# + deliveryLabel + #")\s*$"#,
            with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isAtmos(_ name: String?) -> Bool {
        guard let name else { return false }
        // Dedicated collections (e.g. "Michael Jackson's The Dolby Atmos") need
        // not be an album's parenthesized edition. Only baseName controls merging.
        return name.range(of: #"\b(?:dolby\s+atmos|spatial\s+audio)\b"#,
                          options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func hasSameArtist(_ first: AlbumID3, _ second: AlbumID3) -> Bool {
        guard let firstKey = artistKey(first), firstKey == artistKey(second) else { return false }
        if let a = first.artistId, let b = second.artistId, !a.isEmpty, !b.isEmpty, a != b { return false }
        return true
    }

    static func normalized(_ value: String) -> String {
        // Do not strip diacritics or punctuation: similar names are not identity evidence.
        value.precomposedStringWithCanonicalMapping.lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The lead artist only: "A feat. B", "A ft. B", "A & B", "A, B", "A x B",
    /// "A with B" all reduce to "a". Used to find candidates, never alone as proof.
    static func primaryArtist(_ value: String) -> String {
        let base = normalized(value)
        let separators = #"\s+(?:feat\.?|ft\.?|featuring|with|x|&|and)\s+|\s*[,;/]\s*"#
        guard let range = base.range(of: separators, options: .regularExpression) else { return base }
        return String(base[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
    }

    static func artistKey(_ album: AlbumID3) -> String? {
        if let artists = album.artists, !artists.isEmpty {
            let names = artists.map { normalized($0.name) }.sorted()
            guard names.allSatisfy({ !$0.isEmpty }) else { return nil }
            return names.joined(separator: "\u{1f}")
        }
        let name = normalized(album.artist ?? "")
        return name.isEmpty ? nil : name
    }

    static func pairKey(_ album: AlbumID3) -> String? {
        guard let artist = artistKey(album) else { return nil }
        let name = normalized(baseName(album.name))
        return name.isEmpty ? nil : artist + "\u{1e}" + name
    }

    static func pairs(in albums: [AlbumID3]) -> [String: String] {
        let originals = Dictionary(grouping: albums.filter { !isAtmos($0.name) }, by: { pairKey($0) })
        var result: [String: String] = [:]
        for album in albums where isAtmos(album.name) {
            guard let key = pairKey(album), let bases = originals[key], bases.count == 1 else { continue }
            let base = bases[0]
            // Distinct supplied primary artist IDs are a conflict, even for identical names.
            if let a = album.artistId, let b = base.artistId, !a.isEmpty, !b.isEmpty, a != b { continue }
            result[album.id] = base.id
        }
        return result
    }

    static func presented(_ albums: [AlbumID3], catalog: [AlbumID3] = []) -> [AlbumID3] {
        let all = Dictionary((catalog + albums).map { ($0.id, $0) }, uniquingKeysWith: { _, fresh in fresh })
        let pairs = pairs(in: Array(all.values))
        var seen = Set<String>()
        return albums.compactMap { album in
            let primary = pairs[album.id].flatMap { all[$0] } ?? album
            return seen.insert(primary.id).inserted ? primary : nil
        }
    }

    static func combining(_ base: AlbumID3, songs: [Song]) -> AlbumID3 {
        let originalIDs = Set((base.song ?? []).map(\.id))
        let extraDuration = songs.filter { !originalIDs.contains($0.id) }.reduce(0) {
            let (total, overflow) = $0.addingReportingOverflow(max(0, $1.duration ?? 0))
            return overflow ? Int.max : total
        }
        let retainedIDs = Set(songs.map(\.id))
        let removedDuration = (base.song ?? []).filter { !retainedIDs.contains($0.id) }.reduce(0) {
            let (total, overflow) = $0.addingReportingOverflow(max(0, $1.duration ?? 0))
            return overflow ? Int.max : total
        }
        let (totalDuration, overflow) = max(0, max(0, base.duration) - removedDuration).addingReportingOverflow(extraDuration)
        return AlbumID3(id: base.id, name: base.name, songCount: songs.count,
                 duration: overflow ? Int.max : totalDuration,
                 artist: base.artist, artistId: base.artistId, coverArt: base.coverArt,
                 playCount: base.playCount, created: base.created, starred: base.starred,
                 year: base.year, genre: base.genre, played: base.played, userRating: base.userRating,
                 musicBrainzId: base.musicBrainzId, genres: base.genres, artists: base.artists,
                 displayArtist: base.displayArtist, releaseTypes: base.releaseTypes, moods: base.moods,
                 sortName: base.sortName, originalReleaseDate: base.originalReleaseDate,
                 releaseDate: base.releaseDate, isCompilation: base.isCompilation, discTitles: base.discTitles,
                 recordLabels: base.recordLabels, explicitStatus: base.explicitStatus, version: base.version, song: songs)
    }
}

/// A title/artist bucket keeps both building and lookup independent of library size.
/// This intentionally strips only the delivery-format suffix, never Live/Remix/Edit tags.
nonisolated struct AtmosVariantCatalogue: Sendable {
    let albums: [AlbumID3]
    private let alternateReleaseIDs: Set<String>
    private let albumsByID: [String: AlbumID3]
    let albumPairs: [String: String]
    let songsByID: [String: DisplayableSong]
    private let buckets: [String: [DisplayableSong]]
    private let albumBuckets: [String: [DisplayableSong]]
    let matches: [String: String]
    static let matchingVersion = 9
    /// A spatial master can differ by a fade or a count-in. Anything further
    /// apart is another edit. An unknown length cannot be compared.
    static let durationTolerance: TimeInterval = 5

    func coverArtID(forAlbumID id: String?) -> String? {
        guard let id, let value = albumsByID[id]?.coverArt?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    init(songs: [DisplayableSong] = [], albums: [AlbumID3] = [], storedMatches: [String: String]? = nil) {
        self.albums = albums
        let alternateReleaseIDs = Set(albums.filter { album in
            album.releaseTypes?.contains { ["live", "remix", "karaoke", "instrumental"].contains($0.lowercased()) } == true
        }.map(\.id))
        self.alternateReleaseIDs = alternateReleaseIDs
        albumsByID = Dictionary(albums.map { ($0.id, $0) }, uniquingKeysWith: { _, fresh in fresh })
        albumPairs = AtmosAlbumPolicy.pairs(in: albums)
        let indexedSongs = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { _, fresh in fresh })
        songsByID = indexedSongs
        let atmosSongs = songs.filter(Self.isAtmos)
        let atmosIDs = Set(atmosSongs.map(\.id))
        buckets = Dictionary(grouping: atmosSongs, by: Self.key)
        albumBuckets = Dictionary(grouping: atmosSongs, by: Self.albumTrackKey)
        if let storedMatches {
            self.matches = storedMatches.filter { originalID, candidateID in
                guard let original = indexedSongs[originalID], let candidate = indexedSongs[candidateID] else { return false }
                return Self.compatible(original, candidate, alternateReleaseIDs: alternateReleaseIDs)
            }
        } else {
            var matches: [String: String] = [:]
            for song in songs where !atmosIDs.contains(song.id) {
                if let candidate = Self.select(for: song, among: (buckets[Self.key(song)] ?? []) + (albumBuckets[Self.albumTrackKey(song)] ?? []), pairs: albumPairs, alternateReleaseIDs: alternateReleaseIDs) {
                    matches[song.id] = candidate.id
                }
            }
            self.matches = matches
        }
    }

    static func isAtmos(_ song: DisplayableSong) -> Bool {
        AudioQualityClassifier.classify(song) == .dolbyAtmos
    }

    static func trackTitle(_ title: String) -> String {
        // Delivery labels can live on the track rather than its album, and can be
        // followed by other labels ("Song (Dolby Atmos Mix) [Remastered]").
        // Recording labels such as Live, Remix, Remaster and Radio Edit are kept.
        let label = AtmosAlbumPolicy.deliveryLabel
        return title
            .replacingOccurrences(of: #"(?i)\s*[\[(]\s*"# + label + #"\s*[\])]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\s*[-–—]\s*"# + label + #"\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Candidate bucket: lead artist + title without delivery labels.
    static func key(_ song: DisplayableSong) -> String {
        AtmosAlbumPolicy.primaryArtist(song.artist ?? "") + "\u{1e}" + AtmosAlbumPolicy.normalized(trackTitle(song.title))
    }

    private static func fullArtist(_ song: DisplayableSong) -> String {
        AtmosAlbumPolicy.normalized(song.artist ?? "")
    }

    private static func normalizedISRC(_ song: DisplayableSong) -> String {
        (song.isrc ?? "").uppercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Graded identity of a stereo track and a spatial candidate.
    enum VariantMatchConfidence: Int, Comparable, Sendable {
        case differentSong = 0, differentVersion, uncertain, high, certain
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    private static func albumTrackKey(_ song: DisplayableSong) -> String {
        (song.albumId ?? "") + "\u{1e}" + AtmosAlbumPolicy.normalized(trackTitle(song.title))
    }

    /// Only `.high` and `.certain` merge. When unsure, the songs stay separate.
    static func compatible(_ original: DisplayableSong, _ candidate: DisplayableSong, alternateReleaseIDs: Set<String> = []) -> Bool {
        confidence(original, candidate, alternateReleaseIDs: alternateReleaseIDs) >= .high
    }

    static func confidence(_ original: DisplayableSong, _ candidate: DisplayableSong,
                           alternateReleaseIDs: Set<String> = []) -> VariantMatchConfidence {
        let originalAlbumName = AtmosAlbumPolicy.normalized(AtmosAlbumPolicy.baseName(original.albumName ?? ""))
        let candidateAlbumName = AtmosAlbumPolicy.normalized(AtmosAlbumPolicy.baseName(candidate.albumName ?? ""))
        let sameAlbum = original.albumId?.isEmpty == false && original.albumId == candidate.albumId
            && !originalAlbumName.isEmpty && originalAlbumName == candidateAlbumName
        if sameAlbum {
            // An intentional repeated occurrence on another disc/track keeps its row.
            if let a = original.trackNumber, let b = candidate.trackNumber, a > 0, b > 0, a != b { return .differentSong }
            if let a = original.discNumber, let b = candidate.discNumber, a > 0, b > 0, a != b { return .differentSong }
        }
        let leadArtistTitle = key(original) == key(candidate)
            && !AtmosAlbumPolicy.normalized(original.artist ?? "").isEmpty
        // The full credit must agree too, unless identity is corroborated below
        // ("A feat. B" vs "A" is the same recording only with evidence).
        let sameArtistTitle = leadArtistTitle && fullArtist(original) == fullArtist(candidate)
        let sameSlot = original.trackNumber.map { $0 > 0 && $0 == candidate.trackNumber } == true
            && (original.discNumber ?? 1) == (candidate.discNumber ?? 1)
        let recording = normalizedRecordingID(original)
        let sameRecording = !recording.isEmpty && recording == normalizedRecordingID(candidate)
        let isrc = normalizedISRC(original)
        let sameISRC = isrc.count == 12 && isrc == normalizedISRC(candidate)
        let sameAlbumTitle = sameAlbum && albumTrackKey(original) == albumTrackKey(candidate)
            && (leadArtistTitle || sameSlot || sameRecording)
        guard original.id != candidate.id, isAtmos(candidate),
              !AtmosAlbumPolicy.normalized(trackTitle(original.title)).isEmpty else { return .differentSong }
        let corroborated = sameISRC || sameRecording || (sameAlbumTitle && sameSlot)
        guard sameAlbumTitle || sameArtistTitle || (leadArtistTitle && corroborated) else {
            return leadArtistTitle ? .uncertain : .differentSong
        }
        // Length applies to every match, including a shared ISRC or recording ID:
        // servers reuse those IDs across edits.
        guard hasCloseDuration(original, candidate) else { return .differentVersion }
        // Stereo and Atmos releases often have separate server artist/recording IDs.
        if sameISRC || sameRecording { return .certain }
        if !originalAlbumName.isEmpty && originalAlbumName == candidateAlbumName { return .high }
        // Separate performances can share a title. For live or
        // alternate releases, require a paired album name or the same recording.
        if isAlternateRelease(originalAlbumName) || isAlternateRelease(candidateAlbumName)
            || original.albumId.map(alternateReleaseIDs.contains) == true
            || candidate.albumId.map(alternateReleaseIDs.contains) == true {
            return .differentVersion
        }
        return .high
    }

    private static func hasCloseDuration(_ original: DisplayableSong, _ candidate: DisplayableSong) -> Bool {
        original.duration.isFinite && candidate.duration.isFinite
            && original.duration > 0 && candidate.duration > 0
            && abs(original.duration - candidate.duration) <= durationTolerance
    }

    private static func isAlternateRelease(_ album: String) -> Bool {
        album.range(of: #"\b(live|concert|unplugged|remixes|remix|instrumental|karaoke)\b|라이브|콘서트"#,
                    options: .regularExpression) != nil
    }

    func presented(_ values: [AlbumID3]) -> [AlbumID3] {
        // Fold incoming-only pairs too, while reusing the installed O(1) catalog map.
        let incoming = AtmosAlbumPolicy.presented(values)
        var seen = Set<String>()
        return incoming.compactMap { album in
            let base = albumPairs[album.id].flatMap { albumsByID[$0] } ?? album
            return seen.insert(base.id).inserted ? base : nil
        }
    }

    private static func select(for song: DisplayableSong, among candidates: [DisplayableSong], pairs: [String: String], alternateReleaseIDs: Set<String>) -> DisplayableSong? {
        var candidates = candidates.filter { compatible(song, $0, alternateReleaseIDs: alternateReleaseIDs) }
        let sameAlbum = candidates.filter { candidate in
            guard let album = candidate.albumId, let base = song.albumId else { return false }
            return album == base || pairs[album] == base
        }
        if !sameAlbum.isEmpty { candidates = sameAlbum }
        let mbid = normalizedRecordingID(song)
        let exact = candidates.filter { !mbid.isEmpty && normalizedRecordingID($0) == mbid }
        if !exact.isEmpty { candidates = exact }
        let advisory = AtmosAlbumPolicy.normalized(song.explicitStatus ?? "")
        // Do not abandon an otherwise valid match because a collection duplicates it.
        // Keep the result independent of catalog order, including after app relaunch.
        return candidates.min {
            let left = abs($0.duration - song.duration), right = abs($1.duration - song.duration)
            if left != right { return left < right }
            if !advisory.isEmpty {
                let leftAdvisory = AtmosAlbumPolicy.normalized($0.explicitStatus ?? "") == advisory
                let rightAdvisory = AtmosAlbumPolicy.normalized($1.explicitStatus ?? "") == advisory
                if leftAdvisory != rightAdvisory { return leftAdvisory }
            }
            if $0.isDownloaded != $1.isDownloaded { return $0.isDownloaded }
            return $0.id < $1.id
        }
    }

    private static func normalizedRecordingID(_ song: DisplayableSong) -> String {
        song.musicBrainzRecordingID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    }

    func preferred(for song: DisplayableSong) -> DisplayableSong? {
        if Self.isAtmos(song) { return nil }
        if songsByID[song.id] == song, let id = matches[song.id] { return songsByID[id] }
        return Self.select(for: song, among: (buckets[Self.key(song)] ?? []) + (albumBuckets[Self.albumTrackKey(song)] ?? []), pairs: albumPairs, alternateReleaseIDs: alternateReleaseIDs)
    }

    /// Collapse format alternatives while preserving the order and IDs of the base tracks.
    static func presentedSongs(_ songs: [DisplayableSong]) -> [DisplayableSong] {
        let originals = songs.filter { !isAtmos($0) }
        var seen = Set<String>()
        return songs.filter { candidate in
            seen.insert(candidate.id).inserted
                && (!isAtmos(candidate) || !originals.contains { compatible($0, candidate) })
        }
    }
}
