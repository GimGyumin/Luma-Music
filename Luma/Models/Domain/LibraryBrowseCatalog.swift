// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import SwiftSonic

/// What the Search page can browse, derived only from the listener's own
/// library: nothing is listed that has no music behind it.
nonisolated struct LibraryBrowseCatalog: Sendable, Equatable {
    enum Facet: String, CaseIterable, Sendable, Hashable {
        case genre, era, mood, type, sound
    }

    /// Release types and recording styles Luma can recognise.
    enum Kind: String, Sendable, Hashable, CaseIterable {
        case albums, singles, compilations, liveAlbums, soundtracks
        case live, remix, acoustic, instrumental
    }

    struct Entry: Identifiable, Sendable, Hashable {
        let facet: Facet
        /// Genre or mood name, decade ("1980"), or `Kind` raw value.
        let key: String
        var songCount: Int
        let albumIDs: [String]
        /// Only for facets that describe individual recordings.
        let songIDs: [String]
        let coverArtID: String?

        var id: String { facet.rawValue + ":" + key }
    }

    var entries: [Facet: [Entry]] = [:]

    var availableFacets: [Facet] { Facet.allCases.filter { entries[$0]?.isEmpty == false } }

    func values(_ facet: Facet) -> [Entry] { entries[facet] ?? [] }

    static func build(songs: [DisplayableSong], albums: [AlbumID3],
                      currentYear: Int = Calendar.current.component(.year, from: Date())) -> LibraryBrowseCatalog {
        var songsByAlbum: [String: [DisplayableSong]] = [:]
        for song in songs { if let id = song.albumId { songsByAlbum[id, default: []].append(song) } }
        var catalog = LibraryBrowseCatalog()
        catalog.entries[.genre] = genres(songs)
        catalog.entries[.era] = eras(albums, songsByAlbum: songsByAlbum, currentYear: currentYear)
        catalog.entries[.mood] = moods(albums, songsByAlbum: songsByAlbum)
        catalog.entries[.type] = types(albums, songsByAlbum: songsByAlbum)
        catalog.entries[.sound] = sounds(songs)
        catalog.entries = catalog.entries.filter { !$0.value.isEmpty }
        return catalog
    }

    // MARK: - Facets

    private struct Bucket {
        var songCount = 0
        var albumIDs: [String] = []
        var seenAlbums = Set<String>()
        var songIDs: [String] = []
        var coverArtID: String?
        var names: [String: Int] = [:]

        mutating func add(album id: String?) {
            if let id, seenAlbums.insert(id).inserted { albumIDs.append(id) }
        }
    }

    /// Genres by number of songs. Spellings that differ only in case are one genre.
    private static func genres(_ songs: [DisplayableSong]) -> [Entry] {
        var buckets: [String: Bucket] = [:]
        for song in songs {
            guard let raw = song.genre else { continue }
            for part in raw.split(separator: ";") {
                let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                let fold = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                buckets[fold, default: Bucket()].songCount += 1
                buckets[fold]!.names[name, default: 0] += 1
                buckets[fold]!.add(album: song.albumId)
                buckets[fold]!.songIDs.append(song.id)
                if buckets[fold]!.coverArtID == nil { buckets[fold]!.coverArtID = song.effectiveCoverArtId }
            }
        }
        return buckets.values.map { bucket in
            let name = bucket.names.max { ($0.value, $1.key) < ($1.value, $0.key) }!.key
            return Entry(facet: .genre, key: name, songCount: bucket.songCount, albumIDs: bucket.albumIDs,
                         songIDs: bucket.songIDs, coverArtID: bucket.coverArtID)
        }
        .sorted { $0.songCount != $1.songCount ? $0.songCount > $1.songCount : $0.key < $1.key }
    }

    private static func grouped(_ facet: Facet, _ albums: [AlbumID3], songsByAlbum: [String: [DisplayableSong]],
                                keys: (AlbumID3) -> [String]) -> [Entry] {
        var buckets: [String: Bucket] = [:]
        for album in albums {
            for key in Set(keys(album)) {
                buckets[key, default: Bucket()].songCount += songsByAlbum[album.id]?.count ?? album.songCount
                buckets[key]!.add(album: album.id)
                if buckets[key]!.coverArtID == nil { buckets[key]!.coverArtID = album.coverArt }
            }
        }
        return buckets.map { key, bucket in
            Entry(facet: facet, key: key, songCount: bucket.songCount, albumIDs: bucket.albumIDs,
                  songIDs: [], coverArtID: bucket.coverArtID)
        }
    }

    private static func eras(_ albums: [AlbumID3], songsByAlbum: [String: [DisplayableSong]], currentYear: Int) -> [Entry] {
        grouped(.era, albums, songsByAlbum: songsByAlbum) { album in
            guard let year = album.originalReleaseDate?.year ?? album.year ?? songsByAlbum[album.id]?.compactMap(\.year).first,
                  year > 1900, year <= currentYear + 1 else { return [] }
            return [String(year / 10 * 10)]
        }
        .sorted { $0.key > $1.key }
    }

    private static func moods(_ albums: [AlbumID3], songsByAlbum: [String: [DisplayableSong]]) -> [Entry] {
        grouped(.mood, albums, songsByAlbum: songsByAlbum) { album in
            (album.moods ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        .sorted { $0.songCount != $1.songCount ? $0.songCount > $1.songCount : $0.key < $1.key }
    }

    private static func types(_ albums: [AlbumID3], songsByAlbum: [String: [DisplayableSong]]) -> [Entry] {
        let entries = grouped(.type, albums, songsByAlbum: songsByAlbum) { album in
            var kinds: [Kind]
            switch ArtistAlbumCategorizer.classify(album) {
            case .albums: kinds = [.albums]
            case .singles: kinds = [.singles]
            case .compilations: kinds = [.compilations]
            case .live: kinds = [.liveAlbums]
            }
            let labels = (album.releaseTypes ?? []) + [album.genre ?? ""] + (album.genres ?? []).map(\.name)
            if labels.contains(where: { matches($0, #"\b(soundtrack|ost)\b|사운드트랙"#) }) { kinds.append(.soundtracks) }
            return kinds.map(\.rawValue)
        }
        return ordered(entries)
    }

    /// Recording styles are read from the song's own title, so a live take on a
    /// studio album counts too.
    private static func sounds(_ songs: [DisplayableSong]) -> [Entry] {
        let patterns: [(Kind, String)] = [
            (.live, #"[\[(]\s*live\b|\s-\s+live\b|\blive\s+(at|from|in|version)\b|[\[(]\s*라이브"#),
            (.remix, #"\bremix\b|\bmix\)$|리믹스"#),
            (.acoustic, #"\b(acoustic|unplugged)\b|어쿠스틱"#),
            (.instrumental, #"\binstrumental\b|[\[(]\s*inst\.?\s*[\])]|\(mr\)"#),
        ]
        var buckets: [Kind: Bucket] = [:]
        for song in songs {
            for (kind, pattern) in patterns where matches(song.title, pattern) {
                // "(Dolby Atmos Mix)" is a delivery label, not a remix.
                if kind == .remix, !matches(song.title, #"remix|리믹스"#),
                   matches(song.title, #"atmos|spatial|stereo|mono|original"#) { continue }
                buckets[kind, default: Bucket()].songCount += 1
                buckets[kind]!.add(album: song.albumId)
                buckets[kind]!.songIDs.append(song.id)
                if buckets[kind]!.coverArtID == nil { buckets[kind]!.coverArtID = song.effectiveCoverArtId }
            }
        }
        return ordered(buckets.map { kind, bucket in
            Entry(facet: .sound, key: kind.rawValue, songCount: bucket.songCount, albumIDs: [],
                  songIDs: bucket.songIDs, coverArtID: bucket.coverArtID)
        })
    }

    private static func ordered(_ entries: [Entry]) -> [Entry] {
        entries.sorted {
            (Kind(rawValue: $0.key).flatMap(Kind.allCases.firstIndex) ?? 0)
                < (Kind(rawValue: $1.key).flatMap(Kind.allCases.firstIndex) ?? 0)
        }
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
