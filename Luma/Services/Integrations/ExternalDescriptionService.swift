// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// Structured MusicBrainz fields for the artist info page (origin / birthday).

nonisolated struct ArtistProfileFacts: Sendable, Equatable {
    var origin: String?
    var formattedBirthDate: String?
}

/// Fetches album / artist descriptions from free public sources
/// (Wikipedia REST summary → MusicBrainz Wikipedia link).
actor ExternalDescriptionService {
    static let shared = ExternalDescriptionService()

    private let urlSession: URLSession
    // Bounded, and they remember misses for a while. They used to be `[String: String?]`, where
    // `cache[key] = nil` removes the key, so a miss was never remembered: every reopen of a song,
    // album or artist without a description re-ran up to 14 Wikipedia and 3 rate-limited
    // MusicBrainz requests, and hits grew without limit for the life of the process.
    private var albumCache = DescriptionLookupCache()
    private var artistCache = DescriptionLookupCache()
    private var labelCache = DescriptionLookupCache()
    private let musicBrainzGate: MusicBrainzRequestGate

    init(session: URLSession? = nil) {
        urlSession = session ?? .shared
        musicBrainzGate = session == nil ? .shared : MusicBrainzRequestGate()
    }

    // MARK: - Public

    /// Research notes for Song Info AI: song page → album → artist (Wikipedia / MusicBrainz).
    struct SongResearchContext: Sendable {
        var songExtract: String?
        var albumExtract: String?
        var artistExtract: String?

        var isEmpty: Bool {
            [songExtract, albumExtract, artistExtract]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .isEmpty
        }

        /// Compact source block for the language model (capped).
        var sourceBlock: String {
            let blocks: [(heading: String, extract: String?, limit: Int)] = [
                ("SONG RESEARCH", songExtract, 1_800),
                ("ALBUM RESEARCH", albumExtract, 1_400),
                ("ARTIST RESEARCH", artistExtract, 1_400),
            ]
            return blocks
                .compactMap { block -> String? in
                    guard let extract = block.extract, !extract.isEmpty else { return nil }
                    return "\(block.heading):\n\(Self.clip(extract, max: block.limit))"
                }
                .joined(separator: "\n\n")
        }

        private static func clip(_ text: String, max: Int) -> String {
            guard text.count > max else { return text }
            return String(text.prefix(max)) + "…"
        }
    }

    func researchSong(title: String, artistName: String?, albumName: String?) async -> SongResearchContext {
        async let song = songDescription(title: title, artistName: artistName)
        async let album: String? = {
            guard let albumName, !albumName.isEmpty else { return nil }
            return await albumDescription(albumName: albumName, artistName: artistName)
        }()
        async let artist: String? = {
            guard let artistName, !artistName.isEmpty else { return nil }
            return await artistDescription(artistName: artistName)
        }()
        return SongResearchContext(
            songExtract: await song,
            albumExtract: await album,
            artistExtract: await artist
        )
    }

    func songDescription(title: String, artistName: String?) async -> String? {
        let key = "song|\(title)|\(artistName ?? "")".lowercased()
        if let cached = albumCache.cached(key) { return cached } // reuse map; keyed distinctly

        for wikiTitle in Self.songWikipediaTitles(title: title, artist: artistName) {
            if let text = await wikipediaSummary(title: wikiTitle) {
                albumCache.store(text, forKey: key)
                return text
            }
        }

        if let text = await musicBrainzRecordingWikipedia(title: title, artistName: artistName) {
            albumCache.store(text, forKey: key)
            return text
        }

        albumCache.storeMiss(key)
        return nil
    }

    /// Record label (phonogram copyright owner) resolved from MusicBrainz when the server
    /// didn't provide an OpenSubsonic `recordLabels` value. Free, no API key required.
    func albumRecordLabel(albumName: String, artistName: String?) async -> String? {
        let key = "label|\(albumName)|\(artistName ?? "")".lowercased()
        if let cached = labelCache.cached(key) { return cached }

        guard let mbid = await resolveReleaseGroupMBID(
            albumName: albumName,
            artistName: artistName
        ) else {
            labelCache.storeMiss(key)
            return nil
        }

        guard let url = URL(string: "https://musicbrainz.org/ws/2/release?release-group=\(mbid)&limit=1&inc=labels&fmt=json") else {
            labelCache.storeMiss(key)
            return nil
        }
        do {
            let data = try await mbData(url: url)
            let search = try JSONDecoder().decode(MBReleaseSearch.self, from: data)
            let rawName = search.releases?.first?.labelInfo?.first?.label?.name
            let trimmedName = rawName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let result: String? = trimmedName.isEmpty ? nil : trimmedName
            labelCache.store(result, forKey: key)
            return result
        } catch {
            logLookupFailure("MusicBrainz label resolve failed", error: error)
            labelCache.storeMiss(key)
            return nil
        }
    }

    /// Resolve a release-group MBID from album + optional artist name (score-ranked).
    private func resolveReleaseGroupMBID(albumName: String, artistName: String?) async -> String? {
        var query = "releasegroup:\"\(albumName)\""
        if let artistName, !artistName.isEmpty {
            query += " AND artist:\"\(artistName)\""
        }
        guard let url = Self.musicBrainzSearchURL("release-group", query: query, limit: 5) else { return nil }
        do {
            let data = try await mbData(url: url)
            let groups = try JSONDecoder().decode(MBReleaseGroupSearch.self, from: data).releaseGroups ?? []
            return Self.bestScored(groups)?.id
        } catch {
            logLookupFailure("MusicBrainz release-group search failed", error: error)
            return nil
        }
    }

    func albumDescription(
        albumName: String,
        artistName: String?,
        musicBrainzId: String? = nil
    ) async -> String? {
        let key = "\(albumName)|\(artistName ?? "")|\(musicBrainzId ?? "")".lowercased()
        // A remembered miss still checks the on-disk cache, which another source may have
        // filled since; only the network lookups are skipped.
        let cachedLookup = albumCache.cached(key)
        if let cachedLookup, let text = cachedLookup { return text }
        let onDisk = await DescriptionCache.shared.lookup(kind: .album, name: albumName, artist: artistName, musicBrainzId: musicBrainzId)
        if let disk = onDisk, !disk.needsRefresh {
            albumCache.store(disk.text, forKey: key)
            return disk.text
        } else if cachedLookup != nil {
            return nil
        } else {
            albumCache.remove(key)
        }

        if let mbid = musicBrainzId?.trimmingCharacters(in: .whitespacesAndNewlines), !mbid.isEmpty,
           let text = await wikipediaExtract(fromMusicBrainzAlbumID: mbid) {
            await keepAlbumDescription(text, key: key, album: albumName, artist: artistName, musicBrainzId: musicBrainzId)
            return text
        }

        for title in Self.albumWikipediaTitles(album: albumName, artist: artistName) {
            if let text = await wikipediaSummary(title: title) {
                await keepAlbumDescription(text, key: key, album: albumName, artist: artistName, musicBrainzId: musicBrainzId)
                return text
            }
        }

        if let text = await musicBrainzReleaseGroupWikipedia(albumName: albumName, artistName: artistName) {
            await keepAlbumDescription(text, key: key, album: albumName, artist: artistName, musicBrainzId: musicBrainzId)
            return text
        }

        albumCache.storeMiss(key)
        return nil
    }

    /// Remembers a found album description in memory and in the on-disk description cache.
    private func keepAlbumDescription(_ text: String, key: String, album: String, artist: String?, musicBrainzId: String?) async {
        albumCache.store(text, forKey: key)
        await DescriptionCache.shared.store(text, kind: .album, name: album, artist: artist,
                                            musicBrainzId: musicBrainzId, source: .external)
    }

    func artistDescription(artistName: String, musicBrainzId: String? = nil) async -> String? {
        let key = "\(artistName)|\(musicBrainzId ?? "")".lowercased()
        // A remembered miss still checks the on-disk cache, which another source may have
        // filled since; only the network lookups are skipped.
        let cachedLookup = artistCache.cached(key)
        if let cachedLookup, let text = cachedLookup { return text }
        if let disk = await DescriptionCache.shared.lookup(
            kind: .artist,
            name: artistName,
            musicBrainzId: musicBrainzId
        ), !disk.needsRefresh {
            artistCache.store(disk.text, forKey: key)
            return disk.text
        } else if cachedLookup != nil {
            return nil
        } else {
            artistCache.remove(key)
        }

        if let mbid = musicBrainzId?.trimmingCharacters(in: .whitespacesAndNewlines), !mbid.isEmpty,
           let text = await wikipediaExtract(fromMusicBrainzArtist: mbid) {
            artistCache.store(text, forKey: key)
            await DescriptionCache.shared.store(
                text,
                kind: .artist,
                name: artistName,
                musicBrainzId: musicBrainzId,
                source: .external
            )
            return text
        }

        for title in Self.artistWikipediaTitles(artist: artistName) {
            if let text = await wikipediaSummary(title: title) {
                artistCache.store(text, forKey: key)
                await DescriptionCache.shared.store(
                    text,
                    kind: .artist,
                    name: artistName,
                    musicBrainzId: musicBrainzId,
                    source: .external
                )
                return text
            }
        }

        if let text = await musicBrainzArtistWikipedia(artistName: artistName) {
            artistCache.store(text, forKey: key)
            await DescriptionCache.shared.store(
                text,
                kind: .artist,
                name: artistName,
                musicBrainzId: musicBrainzId,
                source: .external
            )
            return text
        }

        artistCache.storeMiss(key)
        return nil
    }

    // MARK: - Artist profile facts (origin / birthday)

    private var profileCache = ExpiringBoundedCache<String, ArtistProfileFacts>(
        countLimit: 256, costLimit: 256, lifetime: DescriptionLookupCache.hitLifetime
    )
    /// Empty facts can come from a network error, so they are only remembered briefly
    /// instead of blanking origin and birthday until the next launch.
    private var emptyProfileCache = ExpiringBoundedCache<String, Bool>(
        countLimit: 256, costLimit: 256, lifetime: DescriptionLookupCache.missLifetime
    )

    func artistProfileFacts(artistName: String, musicBrainzId: String?) async -> ArtistProfileFacts {
        let key = "profile|\(artistName)|\(musicBrainzId ?? "")".lowercased()
        if let cached = profileCache.value(forKey: key) { return cached }
        if emptyProfileCache.value(forKey: key) != nil { return ArtistProfileFacts() }

        var mbid = musicBrainzId?.trimmingCharacters(in: .whitespacesAndNewlines)
        if mbid == nil || mbid?.isEmpty == true {
            mbid = await resolveArtistMBID(artistName: artistName)
        }
        guard let mbid, !mbid.isEmpty else {
            emptyProfileCache.insert(true, forKey: key, cost: 1)
            return ArtistProfileFacts()
        }

        let facts = await fetchArtistProfile(mbid: mbid)
        if facts == ArtistProfileFacts() {
            emptyProfileCache.insert(true, forKey: key, cost: 1)
        } else {
            profileCache.insert(facts, forKey: key, cost: 1)
        }
        return facts
    }

    private func resolveArtistMBID(artistName: String) async -> String? {
        guard let url = Self.musicBrainzArtistSearchURL(artistName) else { return nil }
        do {
            return try await bestArtistMBID(searching: url)
        } catch {
            Logger.library.debug(
                "MB artist MBID resolve failed: \(error.logSummary, privacy: .public)"
            )
            return nil
        }
    }

    private func fetchArtistProfile(mbid: String) async -> ArtistProfileFacts {
        guard let url = URL(string: "https://musicbrainz.org/ws/2/artist/\(mbid)?fmt=json") else {
            return ArtistProfileFacts()
        }
        do {
            let data = try await mbData(url: url)
            let detail = try JSONDecoder().decode(MBArtistDetail.self, from: data)
            let origin = Self.preferredOrigin(area: detail.area, beginArea: detail.beginArea)
            // `life-span.begin` is a birthday for a Person, but a formation/debut date for a
            // Group/Band/Orchestra/etc. Only surface it as a birthday for persons (unknown type
            // defaults to person so solo artists without a type still show their birth date).
            let birthday: String?
            if detail.isGroup {
                birthday = nil
            } else {
                birthday = Self.formatLifeSpanBegin(detail.lifeSpan?.begin)
            }
            return ArtistProfileFacts(origin: origin, formattedBirthDate: birthday)
        } catch {
            Logger.library.debug(
                "MB artist profile failed: \(error.logSummary, privacy: .public)"
            )
            return ArtistProfileFacts()
        }
    }

    private static func preferredOrigin(area: MBArea?, beginArea: MBArea?) -> String? {
        // Prefer country / area of activity (Apple Music “Origin”), then birth place.
        if let name = area?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return Self.expandedCountryName(name)
        }
        if let name = beginArea?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return nil
    }

    private static func expandedCountryName(_ name: String) -> String {
        switch name {
        case "United States", "US", "USA":
            return "United States of America"
        case "United Kingdom", "UK", "GB":
            return "United Kingdom"
        default:
            return name
        }
    }

    private static func formatLifeSpanBegin(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let pieces = raw.split(separator: "-").map(String.init)
        guard let year = pieces.first.flatMap(Int.init) else { return raw }

        var dateParts = DateComponents(year: year)
        if pieces.count >= 2, let month = Int(pieces[1]) { dateParts.month = month }
        if pieces.count >= 3, let day = Int(pieces[2]) { dateParts.day = day }
        guard let date = Calendar(identifier: .gregorian).date(from: dateParts) else { return raw }

        // Show as much of the date as MusicBrainz gave: day, month or only the year.
        let template: String
        switch pieces.count {
        case 3...: template = "MMMMd yyyy"
        case 2: template = "MMMM yyyy"
        default: template = "yyyy"
        }
        let birthFormatter = DateFormatter()
        birthFormatter.locale = .autoupdatingCurrent
        birthFormatter.setLocalizedDateFormatFromTemplate(template)
        return birthFormatter.string(from: date)
    }

    // MARK: - Wikipedia

    private func wikipediaSummary(title: String) async -> String? {
        let encoded = title.replacingOccurrences(of: " ", with: "_")
        guard let path = encoded.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        for host in Self.wikipediaHosts {
            guard !Task.isCancelled else { return nil }
            guard let url = URL(string: "https://\(host)/api/rest_v1/page/summary/\(path)") else {
                continue
            }
            let summaryRequest = Self.metadataRequest(for: url, acceptsJSON: true)
            do {
                let (body, reply) = try await urlSession.data(for: summaryRequest)
                guard let http = reply as? HTTPURLResponse, http.statusCode == 200 else { continue }
                let decoded = try JSONDecoder().decode(WikipediaSummary.self, from: body)
                if decoded.type == "disambiguation" { continue }
                if let extract = Self.usableExtract(decoded.extract) {
                    Logger.library.debug(
                        "Wikipedia summary hit host=\(host, privacy: .public) title=\(title, privacy: .private)"
                    )
                    return extract
                }
            } catch {
                guard !Task.isCancelled, !UserFacingError.isCancellation(error) else { return nil }
                logLookupFailure("Wikipedia summary failed host=\(host)", error: error)
            }
        }
        return nil
    }

    private static var wikipediaHosts: [String] {
        var hosts: [String] = []
        // Prefer the app/device UI language (per-app language setting included).
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? ""
        let lang = preferred.split(separator: "-").first.map(String.init)
            ?? Locale.current.language.languageCode?.identifier
        if let lang, lang != "en" {
            hosts.append("\(lang).wikipedia.org")
        }
        hosts.append("en.wikipedia.org")
        return hosts
    }

    private static func songWikipediaTitles(title: String, artist: String?) -> [String] {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        var titles: [String] = []
        if let artist, !artist.isEmpty {
            titles.append("\(cleaned) (\(artist) song)")
            titles.append("\(cleaned) (\(artist))")
            titles.append("\(cleaned) (\(artist)의 노래)")
            titles.append("\(artist)의 \(cleaned)")
        }
        titles.append("\(cleaned) (song)")
        titles.append("\(cleaned) (노래)")
        titles.append(cleaned)
        // Deduplicate while preserving order.
        var seen = Set<String>()
        return titles.filter { seen.insert($0.lowercased()).inserted }
    }

    private static func albumWikipediaTitles(album: String, artist: String?) -> [String] {
        let cleaned = album.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        var titles: [String] = []
        if let artist, !artist.isEmpty {
            titles.append("\(cleaned) (\(artist) album)")
            titles.append("\(cleaned) (\(artist))")
        }
        titles.append("\(cleaned) (album)")
        titles.append(cleaned)
        return titles
    }

    private static func artistWikipediaTitles(artist: String) -> [String] {
        let cleaned = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        return [
            "\(cleaned) (band)",
            "\(cleaned) (musician)",
            "\(cleaned) (singer)",
            cleaned,
        ]
    }

    private static func usableExtract(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 80 else { return nil }
        let lowered = text.lowercased()
        if lowered.hasPrefix("may refer to") || lowered.contains("may refer to:") { return nil }
        return text
    }

    // MARK: - MusicBrainz → Wikipedia

    private func musicBrainzRecordingWikipedia(title: String, artistName: String?) async -> String? {
        var query = "recording:\"\(title)\""
        if let artistName, !artistName.isEmpty {
            query += " AND artist:\"\(artistName)\""
        }
        guard let url = Self.musicBrainzSearchURL("recording", query: query, limit: 5) else { return nil }
        do {
            let data = try await mbData(url: url)
            let recordings = try JSONDecoder().decode(MBRecordingSearch.self, from: data).recordings ?? []
            guard let mbid = Self.bestScored(recordings)?.id else { return nil }
            return await wikipediaExtract(fromMBEntityPath: "recording/\(mbid)")
        } catch {
            logLookupFailure("MusicBrainz recording search failed", error: error)
            return nil
        }
    }

    private func musicBrainzReleaseGroupWikipedia(
        albumName: String,
        artistName: String?
    ) async -> String? {
        guard let mbid = await resolveReleaseGroupMBID(albumName: albumName, artistName: artistName) else {
            return nil
        }
        return await wikipediaExtract(fromMusicBrainzAlbumID: mbid)
    }

    private func musicBrainzArtistWikipedia(artistName: String) async -> String? {
        guard let url = Self.musicBrainzArtistSearchURL(artistName) else { return nil }
        do {
            guard let mbid = try await bestArtistMBID(searching: url) else { return nil }
            return await wikipediaExtract(fromMusicBrainzArtist: mbid)
        } catch {
            Logger.library.debug(
                "MB artist search failed: \(error.logSummary, privacy: .public)"
            )
            return nil
        }
    }

    /// Subsonic `AlbumInfo.musicBrainzId` may be a release-group or a release MBID.
    private func wikipediaExtract(fromMusicBrainzAlbumID mbid: String) async -> String? {
        if let text = await wikipediaExtract(fromMBEntityPath: "release-group/\(mbid)") {
            return text
        }
        // Release MBIDs: read release url-rels, then follow the linked release-group.
        guard let url = URL(string: "https://musicbrainz.org/ws/2/release/\(mbid)?inc=url-rels+release-groups&fmt=json") else {
            return nil
        }
        do {
            let data = try await mbData(url: url)
            let decoded = try JSONDecoder().decode(MBReleaseDetail.self, from: data)
            if let text = await wikipediaExtract(fromRelations: decoded.relations) {
                return text
            }
            if let rgid = decoded.releaseGroup?.id {
                return await wikipediaExtract(fromMBEntityPath: "release-group/\(rgid)")
            }
        } catch {
            return nil
        }
        return nil
    }

    private func wikipediaExtract(fromMBEntityPath path: String) async -> String? {
        guard let url = URL(string: "https://musicbrainz.org/ws/2/\(path)?inc=url-rels&fmt=json") else {
            return nil
        }
        do {
            let data = try await mbData(url: url)
            let decoded = try JSONDecoder().decode(MBEntityWithRelations.self, from: data)
            return await wikipediaExtract(fromRelations: decoded.relations)
        } catch {
            return nil
        }
    }

    private func wikipediaExtract(fromMusicBrainzArtist mbid: String) async -> String? {
        guard let url = URL(string: "https://musicbrainz.org/ws/2/artist/\(mbid)?inc=url-rels&fmt=json") else {
            return nil
        }
        do {
            let data = try await mbData(url: url)
            let decoded = try JSONDecoder().decode(MBEntityWithRelations.self, from: data)
            return await wikipediaExtract(fromRelations: decoded.relations)
        } catch {
            return nil
        }
    }

    private func wikipediaExtract(fromRelations relations: [MBURLRelation]?) async -> String? {
        guard let relations else { return nil }
        // Prefer Wikipedia page titles; fall back through Wikidata sitelinks.
        for rel in relations where rel.type == "wikipedia" {
            if let resource = rel.url?.resource,
               let title = Self.wikipediaTitle(from: resource),
               let text = await wikipediaSummary(title: title) {
                return text
            }
        }
        for rel in relations where rel.type == "wikidata" {
            if let resource = rel.url?.resource,
               let entityID = resource.components(separatedBy: "/").last,
               entityID.hasPrefix("Q"),
               let text = await wikipediaExtract(fromWikidata: entityID) {
                return text
            }
        }
        return nil
    }

    private func wikipediaExtract(fromWikidata entityID: String) async -> String? {
        var wikidataQuery = URLComponents(string: "https://www.wikidata.org/w/api.php")!
        wikidataQuery.queryItems = [
            URLQueryItem(name: "action", value: "wbgetentities"),
            URLQueryItem(name: "ids", value: entityID),
            URLQueryItem(name: "props", value: "sitelinks"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = wikidataQuery.url else { return nil }
        do {
            let (data, _) = try await urlSession.data(for: Self.metadataRequest(for: url))
            let decoded = try JSONDecoder().decode(WikidataSitelinksResponse.self, from: data)
            let sitelinks = decoded.entities[entityID]?.sitelinks ?? [:]
            let preferredKeys: [String] = {
                var keys: [String] = []
                if let lang = Locale.current.language.languageCode?.identifier {
                    keys.append("\(lang)wiki")
                }
                keys.append("enwiki")
                return keys
            }()
            for key in preferredKeys {
                if let title = sitelinks[key]?.title,
                   let text = await wikipediaSummary(title: title) {
                    return text
                }
            }
        } catch {
            logLookupFailure("Wikidata sitelinks failed for \(entityID)", error: error)
        }
        return nil
    }

    private static func wikipediaTitle(from resource: String) -> String? {
        // https://en.wikipedia.org/wiki/Thriller_(Michael_Jackson_album)
        guard let url = URL(string: resource),
              url.host?.contains("wikipedia.org") == true else { return nil }
        let last = url.pathComponents.last ?? ""
        guard !last.isEmpty, last != "/" else { return nil }
        return last.removingPercentEncoding?.replacingOccurrences(of: "_", with: " ")
    }

    private func mbData(url: URL) async throws -> Data {
        let gatedRequest = Self.metadataRequest(for: url)
        return try await musicBrainzGate.data(for: gatedRequest) { [urlSession] in
            try await urlSession.data(for: $0)
        }
    }

    /// The best MusicBrainz artist match behind a search URL built by `musicBrainzArtistSearchURL`.
    private func bestArtistMBID(searching url: URL) async throws -> String? {
        let data = try await mbData(url: url)
        let candidates = try JSONDecoder().decode(MBArtistSearch.self, from: data).artists ?? []
        return Self.bestScored(candidates)?.id
    }

    // MARK: - Request building

    /// A GET request for a public metadata service, sent with Luma's user agent and a
    /// 12-second timeout; `acceptsJSON` adds an `Accept: application/json` header.
    private static func metadataRequest(for url: URL, acceptsJSON: Bool = false) -> URLRequest {
        var outgoing = URLRequest(url: url)
        outgoing.setValue(LumaURLs.metadataUserAgent, forHTTPHeaderField: "User-Agent")
        if acceptsJSON {
            outgoing.setValue("application/json", forHTTPHeaderField: "Accept")
        }
        outgoing.timeoutInterval = 12
        return outgoing
    }

    /// `https://musicbrainz.org/ws/2/<entity>` with the `query`, `limit` and `fmt=json` items.
    private static func musicBrainzSearchURL(_ entity: String, query: String, limit: Int) -> URL? {
        guard var search = URLComponents(string: "https://musicbrainz.org/ws/2/\(entity)") else { return nil }
        search.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "fmt", value: "json"),
        ]
        return search.url
    }

    /// Artist search for an exact artist name, three results.
    private static func musicBrainzArtistSearchURL(_ artistName: String) -> URL? {
        musicBrainzSearchURL("artist", query: "artist:\"\(artistName)\"", limit: 3)
    }

    /// The first search result scoring at least 80, otherwise simply the first result.
    private static func bestScored(_ candidates: [MBScoredEntity]) -> MBScoredEntity? {
        candidates.first { ($0.score ?? 0) >= 80 } ?? candidates.first
    }

    private func logLookupFailure(_ message: String, error: Error) {
        guard !Task.isCancelled, !UserFacingError.isCancellation(error) else { return }
        Logger.library.debug("\(message, privacy: .public): \(error.logSummary, privacy: .public)")
    }
}

// MARK: - Models
// `nonisolated` so Decodable conformances stay usable inside this actor under
// Swift 6 default MainActor isolation.

nonisolated private struct WikipediaSummary: Decodable, Sendable {
    let type: String?
    let extract: String?
}

nonisolated private struct MBRecordingSearch: Decodable, Sendable {
    let recordings: [MBScoredEntity]?
}

nonisolated private struct MBReleaseGroupSearch: Decodable, Sendable {
    let releaseGroups: [MBScoredEntity]?

    enum CodingKeys: String, CodingKey { case releaseGroups = "release-groups" }
}

nonisolated private struct MBReleaseSearch: Decodable, Sendable {
    let releases: [MBRelease]?
}

nonisolated private struct MBRelease: Decodable, Sendable {
    let labelInfo: [MBLabelInfo]?

    enum CodingKeys: String, CodingKey { case labelInfo = "label-info" }
}

nonisolated private struct MBLabelInfo: Decodable, Sendable {
    let label: MBLabel?
}

nonisolated private struct MBLabel: Decodable, Sendable {
    let name: String?
}

nonisolated private struct MBArtistSearch: Decodable, Sendable {
    let artists: [MBScoredEntity]?
}

/// A search hit: MusicBrainz id plus its relevance score (0–100).
nonisolated private struct MBScoredEntity: Decodable, Sendable {
    let id: String, score: Int?
}

nonisolated private struct MBArtistDetail: Decodable, Sendable {
    let type: String?
    let area: MBArea?
    let beginArea: MBArea?
    let lifeSpan: MBLifeSpan?

    enum CodingKeys: String, CodingKey {
        case type, area
        case beginArea = "begin-area", lifeSpan = "life-span"
    }

    /// MusicBrainz marks groups/bands/orchestras with a non-person `type`; their
    /// `life-span.begin` is a formation date, not a birthday.
    var isGroup: Bool {
        switch type?.lowercased() {
        case "group", "band", "orchestra", "choir", "ensemble", "character", "other":
            return true
        case "person", "", .none:
            return false
        default:
            return false
        }
    }
}

nonisolated private struct MBArea: Decodable, Sendable {
    let name: String?
    let type: String?
}

nonisolated private struct MBLifeSpan: Decodable, Sendable {
    let begin: String?
    let end: String?
}

nonisolated private struct MBEntityWithRelations: Decodable, Sendable {
    let relations: [MBURLRelation]?
}

nonisolated private struct MBReleaseDetail: Decodable, Sendable {
    let relations: [MBURLRelation]?
    let releaseGroup: MBScoredEntity?

    enum CodingKeys: String, CodingKey { case relations, releaseGroup = "release-group" }
}

/// A URL relationship of a MusicBrainz entity, such as its "wikipedia" or "wikidata" link.
nonisolated private struct MBURLRelation: Decodable, Sendable {
    let type: String, url: MBURLResource?
}

nonisolated private struct MBURLResource: Decodable, Sendable {
    let resource: String
}

nonisolated private struct WikidataSitelinksResponse: Decodable, Sendable {
    let entities: [String: WikidataEntity]
}

nonisolated private struct WikidataEntity: Decodable, Sendable {
    let sitelinks: [String: WikidataSitelink]?
}

nonisolated private struct WikidataSitelink: Decodable, Sendable {
    let title: String
}
