// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// One library song as the curator sees it. Built from `DisplayableSong` so the
/// whole local catalog can be ranked off the main actor without network calls.
nonisolated struct PlaylistCandidate: Sendable, Equatable {
    let id: String
    let title: String
    let artist: String?
    let artistID: String?
    let album: String?
    let albumID: String?
    let genre: String?
    let year: Int?
    let duration: TimeInterval
    let playCount: Int
    let isFavorite: Bool
    let lastPlayed: Date?
    let isExplicit: Bool

    init(id: String, title: String, artist: String? = nil, artistID: String? = nil, album: String? = nil,
         albumID: String? = nil, genre: String? = nil, year: Int? = nil, duration: TimeInterval = 0,
         playCount: Int = 0, isFavorite: Bool = false, lastPlayed: Date? = nil, isExplicit: Bool = false) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artistID = artistID
        self.album = album
        self.albumID = albumID
        self.genre = genre
        self.year = year
        self.duration = duration
        self.playCount = playCount
        self.isFavorite = isFavorite
        self.lastPlayed = lastPlayed
        self.isExplicit = isExplicit
    }

    init(song: DisplayableSong) {
        let explicit = song.explicitStatus?.lowercased()
        self.init(id: song.id, title: song.title, artist: song.artist, artistID: song.artistId,
                  album: song.albumName, albumID: song.albumId, genre: song.genre, year: song.year,
                  duration: song.duration, playCount: song.libraryPlayCount ?? 0,
                  isFavorite: song.libraryStarred != nil, lastPlayed: song.libraryLastPlayed,
                  isExplicit: explicit == "explicit" || explicit == "e")
    }

    /// Artist identity for spacing and caps (ID when known, else the normalised name).
    var artistKey: String {
        if let artistID, !artistID.isEmpty { return "id:" + artistID }
        return "name:" + PlaylistText.artistKey(artist ?? "")
    }

    /// Same recording on another album or edition ("Song (Remastered)", live, Atmos variant).
    var recordingKey: String {
        PlaylistText.normalize(PlaylistCurator.baseTitle(title)) + "|" + PlaylistText.artistKey(artist ?? "")
    }

    var genreFamilies: Set<String> { PlaylistGenreLexicon.families(forGenre: genre) }

    /// 0 (calm) … 1 (intense), from the genre families; 0.5 when unknown.
    var estimatedEnergy: Double { PlaylistGenreLexicon.energy(for: genreFamilies) ?? 0.5 }
}

/// Deterministic ranking, selection and sequencing for generated playlists.
///
/// The model (when available) only chooses from the curator's ranked shortlist,
/// so every pick is a real library song; without the model the curator's
/// selection is the playlist.
nonisolated enum PlaylistCurator {
    /// At most this many songs by one artist, unless the request is about that artist.
    static let maxPerArtist = 3
    static let maxPerAlbum = 2

    // MARK: Scoring

    /// Higher is a better fit. `nil` means the song must not appear (hard exclusion).
    static func score(_ song: PlaylistCandidate, intent: PlaylistIntent, now: Date = Date()) -> Double? {
        let artistKey = PlaylistText.artistKey(song.artist ?? "")
        let excludedArtists = Set(intent.excludeArtists.map(PlaylistText.artistKey))
        if excludedArtists.contains(artistKey) { return nil }
        if intent.excludeExplicit, song.isExplicit { return nil }
        let families = song.genreFamilies
        if !families.isDisjoint(with: Set(intent.excludedGenres)) { return nil }

        let included = Set(intent.includeArtists.map(PlaylistText.artistKey))
        if intent.onlyIncludedArtists, !included.isEmpty, !included.contains(artistKey) { return nil }

        var score = 0.0
        if included.contains(artistKey) { score += 6 }
        if Set(intent.similarArtists.map(PlaylistText.artistKey)).contains(artistKey) { score += 3 }

        // Genres: explicit genres outweigh mood-implied ones.
        let wanted = Set(intent.genres)
        if !wanted.isEmpty {
            if !families.isDisjoint(with: wanted) { score += 4 }
            else if hasConcreteGenreRequest(intent) { score -= 3 }
        }
        let moodGenres = Set(intent.moods.flatMap { PlaylistMoodProfile.profile(for: $0).genres })
        if !moodGenres.isEmpty, !families.isDisjoint(with: moodGenres) { score += 1.5 }

        if let energy = intent.effectiveEnergy {
            // 0 when far, up to 2.5 when the genre energy matches.
            score += 2.5 * max(0, 1 - abs(song.estimatedEnergy - energy) * 2)
        }

        if let years = intent.yearRange {
            if let year = song.year {
                if years.contains(year) { score += 3 }
                else {
                    let distance = Double(min(abs(year - years.lowerBound), abs(year - years.upperBound)))
                    score -= min(4, distance / 3)
                }
            } else {
                score -= 1
            }
        }

        switch intent.language {
        case .any: break
        case .korean: score += textHas(song, PlaylistText.containsHangul) ? 2 : -1.5
        case .japanese: score += textHas(song, PlaylistText.containsKana) ? 2 : -1.5
        case .english: score += textHas(song, { PlaylistText.containsHangul($0) || PlaylistText.containsKana($0) }) ? -1.5 : 1
        case .instrumental:
            let hay = PlaylistText.normalize([song.title, song.genre ?? "", song.album ?? ""].joined(separator: " "))
            if hay.contains("instrumental") || hay.contains("inst") || families.contains("classical")
                || families.contains("ambient") || families.contains("lo-fi") { score += 2 } else { score -= 1 }
        }

        if !intent.keywords.isEmpty {
            let hay = PlaylistText.padded(PlaylistText.normalize(
                [song.title, song.artist ?? "", song.album ?? "", song.genre ?? ""].joined(separator: " ")))
            let hits = intent.keywords.filter { PlaylistText.contains(hay, term: $0) }.count
            score += Double(hits) * 2
        }

        // Listening history. Familiar requests lean on favourites and play counts;
        // discovery requests prefer songs the listener has rarely or never played.
        let plays = Double(song.playCount)
        switch intent.familiarity {
        case .familiar:
            score += min(3, log2(plays + 1) * 0.6) + (song.isFavorite ? 2 : 0)
        case .discovery:
            score += song.playCount == 0 ? 2 : -min(3, log2(plays + 1) * 0.5)
            if let lastPlayed = song.lastPlayed, now.timeIntervalSince(lastPlayed) > 180 * 86_400 { score += 1 }
        case .balanced:
            score += min(1, log2(plays + 1) * 0.2) + (song.isFavorite ? 0.75 : 0)
        }
        return score
    }

    /// The request names something a song must match (artist, genre, era or a keyword).
    static func hasConcreteGenreRequest(_ intent: PlaylistIntent) -> Bool {
        !intent.genres.isEmpty
    }

    private static func textHas(_ song: PlaylistCandidate, _ test: (String) -> Bool) -> Bool {
        test(song.title) || test(song.artist ?? "") || test(song.album ?? "")
    }

    /// Ranked candidates, best first. Ties keep a stable, prompt-seeded order so the
    /// same request is reproducible but different requests do not all start alike.
    static func rank(_ songs: [PlaylistCandidate], intent: PlaylistIntent, seed: UInt64 = 0,
                     now: Date = Date()) -> [(PlaylistCandidate, Double)] {
        songs.compactMap { song in score(song, intent: intent, now: now).map { (song, $0) } }
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return PlaylistText.stableHash(lhs.0.id, seed: seed) < PlaylistText.stableHash(rhs.0.id, seed: seed)
            }
    }

    // MARK: Selection

    /// Picks `intent.targetCount` songs (or enough for `targetDuration`): `preferred`
    /// first in their order, then the ranked list, never repeating a recording and
    /// respecting the artist and album caps.
    static func select(preferred: [PlaylistCandidate] = [], ranked: [PlaylistCandidate],
                       intent: PlaylistIntent) -> [PlaylistCandidate] {
        let focusArtists = Set((intent.includeArtists + intent.similarArtists).map(PlaylistText.artistKey))
        let artistCap = intent.onlyIncludedArtists || (focusArtists.count == 1 && intent.includeArtists.count == 1)
            ? Int.max : maxPerArtist
        var chosen: [PlaylistCandidate] = []
        var recordings = Set<String>()
        var ids = Set<String>()
        var perArtist: [String: Int] = [:]
        var perAlbum: [String: Int] = [:]
        var total: TimeInterval = 0

        func full() -> Bool {
            if let duration = intent.targetDuration { return total >= duration }
            return chosen.count >= intent.targetCount
        }

        func accept(_ song: PlaylistCandidate, relaxed: Bool) -> Bool {
            guard !ids.contains(song.id), !recordings.contains(song.recordingKey) else { return false }
            let named = focusArtists.contains(PlaylistText.artistKey(song.artist ?? ""))
            if !relaxed {
                if !named, perArtist[song.artistKey, default: 0] >= artistCap { return false }
                if let album = song.albumID, perAlbum[album, default: 0] >= maxPerAlbum, !named { return false }
            }
            ids.insert(song.id)
            recordings.insert(song.recordingKey)
            perArtist[song.artistKey, default: 0] += 1
            if let album = song.albumID { perAlbum[album, default: 0] += 1 }
            total += song.duration > 0 ? song.duration : PlaylistIntent.averageTrackSeconds
            chosen.append(song)
            return true
        }

        for song in preferred where !full() { _ = accept(song, relaxed: false) }
        for song in ranked where !full() { _ = accept(song, relaxed: false) }
        // A small or narrow library: relax the caps rather than return a short list.
        for song in ranked where !full() { _ = accept(song, relaxed: true) }
        return chosen
    }

    // MARK: Sequencing

    /// Orders the selection along the intent's energy arc and keeps one artist from
    /// playing twice in a row where another order exists.
    static func sequence(_ songs: [PlaylistCandidate], intent: PlaylistIntent) -> [PlaylistCandidate] {
        guard songs.count > 2 else { return songs }
        let arc = intent.resolvedArc
        var ordered: [PlaylistCandidate]
        switch arc {
        case .automatic, .steady:
            ordered = songs
        case .rising:
            ordered = songs.enumerated().sorted { ($0.element.estimatedEnergy, $0.offset) < ($1.element.estimatedEnergy, $1.offset) }
                .map(\.element)
        case .falling:
            ordered = songs.enumerated().sorted { ($0.element.estimatedEnergy, -$0.offset) > ($1.element.estimatedEnergy, -$1.offset) }
                .map(\.element)
        case .wave:
            // Warm-up, peak around two thirds, calm close: assign the energy-sorted
            // songs to slots ordered by a target curve.
            let byEnergy = songs.enumerated().sorted { ($0.element.estimatedEnergy, $0.offset) < ($1.element.estimatedEnergy, $1.offset) }
                .map(\.element)
            let n = songs.count
            let slots = (0..<n).map { index -> (Int, Double) in
                let x = Double(index) / Double(max(1, n - 1))
                let target = x <= 0.66 ? 0.35 + 0.65 * (x / 0.66) : 1 - 0.6 * ((x - 0.66) / 0.34)
                return (index, target)
            }.sorted { $0.1 < $1.1 }
            var placed = [PlaylistCandidate?](repeating: nil, count: n)
            for (rank, slot) in slots.enumerated() { placed[slot.0] = byEnergy[rank] }
            ordered = placed.compactMap { $0 }
        }
        return spreadArtists(ordered)
    }

    /// Moves a song that repeats the previous artist to the next position with a
    /// different artist, preserving the overall order as far as possible.
    static func spreadArtists(_ songs: [PlaylistCandidate]) -> [PlaylistCandidate] {
        var result = songs
        guard result.count > 2 else { return result }
        for index in 1..<result.count where result[index].artistKey == result[index - 1].artistKey {
            let previous = result[index - 1].artistKey
            guard index + 1 < result.count,
                  let swap = (index + 1..<result.count).first(where: { result[$0].artistKey != previous })
            else { continue }
            let moved = result.remove(at: swap)
            result.insert(moved, at: index)
        }
        return result
    }

    // MARK: Titles

    /// Strips edition suffixes so variants of one recording share a key.
    static func baseTitle(_ title: String) -> String {
        var value = title
        let patterns = [#"\s*[\(\[][^\)\]]*(remaster|remastered|live|ver\.?|version|edit|mix|mono|stereo|atmos|deluxe|acoustic|inst|instrumental|explicit|clean)[^\)\]]*[\)\]]"#,
                        #"\s+-\s+(remaster(ed)?|live|radio edit|single version).*$"#]
        for pattern in patterns {
            value = value.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A short title from the request when the model is unavailable. The prompt
    /// itself, trimmed, reads more naturally than a generated label.
    static func fallbackTitle(prompt: String) -> String {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 40 else { return trimmed }
        return String(trimmed.prefix(40)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
