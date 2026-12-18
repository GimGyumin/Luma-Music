// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// Matches library tracks to the Apple Music catalog for ISRC (Music Haptics / Now Playing).
/// Uses a developer media token (JWT) from Settings — no MusicKit user auth required for catalog search.
actor AppleMusicCatalogService {
    static let shared = AppleMusicCatalogService()

    private let session: URLSession
    private var isrcCache: [String: String] = [:]
    private var editorialCache: [String: String] = [:]
    private var developerToken: String = ""
    private var storefront: String = ""
    /// After 401/403, skip further Apple Music calls until the token changes.
    private var authRejected = false
    private var loggedAuthRejection = false
    private var cacheGeneration = 0

    init(session: URLSession = AppleArtworkHTTP.session) {
        self.session = session
    }

    func clearMetadataCache() {
        cacheGeneration &+= 1
        isrcCache.removeAll()
        editorialCache.removeAll()
    }

    func setCredentials(developerToken: String, storefront: String) {
        let token = Self.sanitize(developerToken)
        let sf = Self.sanitizeStorefront(storefront)
        let changed = token != self.developerToken || sf != self.storefront
        self.developerToken = token
        self.storefront = sf
        if changed {
            isrcCache.removeAll(keepingCapacity: true)
            editorialCache.removeAll(keepingCapacity: true)
            authRejected = false
            loggedAuthRejection = false
        }
    }

    /// A recording may appear on the original release, a single, and several compilations.
    /// Count distinct local recordings per release; use edition evidence only to resolve ties.
    func albumID(byRecordings match: AppleAlbumMatch, storefront: String) async throws -> String? {
        guard !match.recordingCodes.isEmpty, await ensureCredentialsLoaded(), !authRejected else { return nil }
        var songs: [AppleMusicSong] = []
        for start in stride(from: 0, to: match.recordingCodes.count, by: 25) {
            try Task.checkCancellation()
            guard AppleArtworkNetworkAccess.isEnabled else { return nil }
            let batch = match.recordingCodes.dropFirst(start).prefix(25)
            var components = URLComponents(string: "https://api.music.apple.com/v1/catalog/\(storefront)/songs")!
            components.queryItems = [.init(name: "filter[isrc]", value: batch.joined(separator: ",")),
                                     .init(name: "include", value: "albums")]
            guard let url = components.url else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.allowsConstrainedNetworkAccess = false
            request.setValue("Bearer \(developerToken)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if http.statusCode == 401 || http.statusCode == 403 {
                handleHTTPFailure(status: http.statusCode, body: data)
                return nil
            }
            guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
            let result = try JSONDecoder().decode(AppleMusicSongList.self, from: data)
            songs += result.data ?? []
        }
        return Self.recordingAlbumID(match, songs: songs)
    }

    nonisolated static func recordingAlbumID(_ match: AppleAlbumMatch, songs: [AppleMusicSong]) -> String? {
        let codes = Set(match.recordingCodes)
        let titles = match.matchingTitles
        var evidence: [String: Set<String>] = [:]
        var editionScores: [String: Int] = [:]
        for song in songs {
            guard let code = song.attributes?.isrc?.uppercased(), codes.contains(code) else { continue }
            for album in song.relationships?.albums?.data ?? [] {
                guard let id = album.id, !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { continue }
                let attributes = album.attributes
                let title = attributes?.name ?? song.attributes?.albumName ?? ""
                let matchesTitle = titles.contains(AppleMusicArtworkProvider.normalize(title))
                let matchesCount = match.trackCount != nil && attributes?.trackCount == match.trackCount
                let year = attributes?.releaseDate.flatMap { Int($0.prefix(4)) }
                let matchesYear = year != nil && (year == match.year || year == match.originalYear)
                evidence[id, default: []].insert(code)
                let score = (matchesTitle ? 4 : 0) + (matchesCount ? 2 : 0) + (matchesYear ? 1 : 0)
                editionScores[id] = max(editionScores[id] ?? 0, score)
            }
        }
        guard let count = evidence.values.map(\.count).max() else { return nil }
        let releases = evidence.keys.filter { evidence[$0]?.count == count }
        let best = releases.compactMap { editionScores[$0] }.max()
        let winners = releases.filter { editionScores[$0] == best }
        return winners.count == 1 ? winners.first : nil
    }

    func albumEditorialNotes(catalog: MotionArtworkCatalogID, language: AppLanguage) async -> String? {
        let generation = cacheGeneration
        let key = "\(catalog.storefront)|\(catalog.id)|\(language.code)"
        if let cached = editorialCache[key] { return cached }
        guard await ensureCredentialsLoaded(), !authRejected, AppleArtworkNetworkAccess.isEnabled,
              var components = URLComponents(string: "https://api.music.apple.com/v1/catalog/\(catalog.storefront)/albums/\(catalog.id)") else { return nil }
        components.queryItems = [.init(name: "l", value: language.editorialLocale)]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.allowsConstrainedNetworkAccess = false
        request.setValue("Bearer \(developerToken)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            guard generation == cacheGeneration, let http = response as? HTTPURLResponse else { return nil }
            guard http.statusCode == 200 else {
                handleHTTPFailure(status: http.statusCode, body: data)
                return nil
            }
            let albums = try JSONDecoder().decode(AppleMusicAlbumList.self, from: data)
            let notes = albums.data?.first { $0.id == catalog.id }?.attributes?.editorialNotes?.preferredText
            editorialCache[key] = notes
            return notes
        } catch { return nil }
    }

    /// Best-effort ISRC from Apple Music Catalog Search API.
    func catalogISRC(title: String, artist: String?, album: String?) async -> String? {
        let generation = cacheGeneration
        let key = "isrc|\(title)|\(artist ?? "")|\(album ?? "")".lowercased()
        if let cached = isrcCache[key] { return cached }

        guard await ensureCredentialsLoaded() else {
            Logger.library.debug("Apple Music ISRC skipped — developer token not set")
            return nil
        }
        if authRejected || !AppleArtworkNetworkAccess.isEnabled {
            return nil
        }

        let term = Self.searchTerm(title: title, artist: artist, album: album)
        guard !term.isEmpty else { return nil }

        let sf = resolvedStorefront()
        var components = URLComponents(string: "https://api.music.apple.com/v1/catalog/\(sf)/search")
        components?.queryItems = [
            URLQueryItem(name: "types", value: "songs"),
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "limit", value: "10"),
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Bearer \(developerToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: request)
            guard generation == cacheGeneration else { return nil }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                handleHTTPFailure(status: http.statusCode, body: data)
                return nil
            }
            let decoded = try JSONDecoder().decode(AppleMusicSearchResponse.self, from: data)
            let songs = decoded.results?.songs?.data ?? []
            let ranked = songs.sorted {
                Self.matchScore($0, title: title, artist: artist, album: album)
                    > Self.matchScore($1, title: title, artist: artist, album: album)
            }
            for song in ranked {
                if let isrc = song.attributes?.isrc?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !isrc.isEmpty {
                    isrcCache[key] = isrc
                    Logger.library.debug(
                        "Apple Music ISRC ok isrc=\(isrc, privacy: .private) title=\(song.attributes?.name ?? "", privacy: .private)"
                    )
                    return isrc
                }
            }
            Logger.library.debug(
                "Apple Music ISRC: no ISRC in \(songs.count, privacy: .public) hit(s) for \(title, privacy: .private)"
            )
        } catch is CancellationError {
            // Navigation / track change — ignore.
        } catch {
            Logger.library.warning(
                "Apple Music ISRC lookup failed: \(error.logSummary, privacy: .public)"
            )
        }
        return nil
    }

    // MARK: - Credentials

    private func handleHTTPFailure(status: Int, body: Data) {
        let snippet = String(data: body, encoding: .utf8)?
            .replacingOccurrences(of: "\n", with: " ")
            .prefix(160) ?? ""
        if status == 401 || status == 403 {
            authRejected = true
            if !loggedAuthRejection {
                loggedAuthRejection = true
                Logger.library.error(
                    "Apple Music developer token rejected (HTTP \(status, privacy: .public)). Replace the MusicKit JWT in Account. Falling back to MusicBrainz until then. \(snippet, privacy: .public)"
                )
            }
            return
        }
        Logger.library.warning(
            "Apple Music ISRC HTTP \(status, privacy: .public): \(snippet, privacy: .public)"
        )
    }

    private func ensureCredentialsLoaded() async -> Bool {
        let token = Self.sanitize(
            SensitiveSettingsStore.string(forKey: AppleMusicSettings.appleMusicDeveloperTokenKey) ?? ""
        )
        let sf = Self.sanitizeStorefront(
            UserDefaults.standard.string(forKey: AppleMusicSettings.appleMusicStorefrontKey) ?? ""
        )
        if token != developerToken || sf != storefront {
            setCredentials(developerToken: token, storefront: sf)
        }
        return !developerToken.isEmpty
    }

    private func resolvedStorefront() -> String {
        if !storefront.isEmpty { return storefront }
        return (Locale.current.region?.identifier ?? "us").lowercased()
    }

    private static func sanitize(_ raw: String) -> String {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.lowercased().hasPrefix("bearer ") {
            key = String(key.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return key
    }

    private static func sanitizeStorefront(_ raw: String) -> String {
        sanitize(raw).lowercased()
    }

    private static func searchTerm(title: String, artist: String?, album: String?) -> String {
        [title, artist, album]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func matchScore(
        _ song: AppleMusicSong,
        title: String,
        artist: String?,
        album: String?
    ) -> Int {
        var score = 0
        let name = song.attributes?.name ?? ""
        if name.caseInsensitiveCompare(title) == .orderedSame { score += 8 }
        else if name.localizedCaseInsensitiveContains(title) || title.localizedCaseInsensitiveContains(name) {
            score += 4
        }
        if let artist,
           let artists = song.attributes?.artistName,
           artists.localizedCaseInsensitiveContains(artist) {
            score += 4
        }
        if let album,
           let albumName = song.attributes?.albumName,
           albumName.localizedCaseInsensitiveContains(album) {
            score += 2
        }
        if song.attributes?.isrc?.isEmpty == false { score += 1 }
        return score
    }


}

// MARK: - DTOs

nonisolated private struct AppleMusicSearchResponse: Decodable, Sendable {
    let results: AppleMusicSearchResults?
}

nonisolated private struct AppleMusicSearchResults: Decodable, Sendable {
    let songs: AppleMusicSongList?
    let albums: AppleMusicAlbumList?
}

nonisolated private struct AppleMusicSongList: Decodable, Sendable {
    let data: [AppleMusicSong]?
}

nonisolated struct AppleMusicAlbumList: Decodable, Sendable {
    let data: [AppleMusicAlbum]?
}

nonisolated struct AppleMusicSong: Decodable, Sendable {
    let id: String?
    let attributes: AppleMusicSongAttributes?
    let relationships: Relationships?

    struct Relationships: Decodable, Sendable {
        let albums: AppleMusicAlbumList?
    }
}

nonisolated struct AppleMusicSongAttributes: Decodable, Sendable {
    let name: String?
    let artistName: String?
    let albumName: String?
    let isrc: String?
}

nonisolated struct AppleMusicAlbum: Decodable, Sendable {
    let id: String?
    let attributes: AppleMusicAlbumAttributes?
}

nonisolated struct AppleMusicAlbumAttributes: Decodable, Sendable {
    let name: String?
    let artistName: String?
    let releaseDate: String?
    let trackCount: Int?
    let editorialNotes: AppleMusicEditorialNotes?
}

nonisolated struct AppleMusicEditorialNotes: Decodable, Sendable {
    let standard: String?
    let short: String?

    var preferredText: String? {
        let candidates = [standard, short]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return candidates.first
    }
}
