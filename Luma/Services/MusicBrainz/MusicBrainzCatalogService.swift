// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// ISRC lookup via MusicBrainz (no Spotify credentials required).
actor MusicBrainzCatalogService {
    static let shared = MusicBrainzCatalogService()

    private let session: URLSession
    private var isrcCache: [String: String] = [:]
    private var blockedUntil: Date = .distantPast
    private var lookupCooldown: [String: Date] = [:]
    private let requestGate: MusicBrainzRequestGate
    private let retryBaseDelay: TimeInterval

    init(session: URLSession? = nil, requestInterval: TimeInterval = 1.1, retryBaseDelay: TimeInterval = 0.8) {
        requestGate = session == nil && requestInterval == 1.1
            ? .shared : MusicBrainzRequestGate(interval: requestInterval)
        self.retryBaseDelay = retryBaseDelay
        // Dedicated session — avoids sharing a flaky connection pool with other hosts.
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 30
            config.waitsForConnectivity = true
            config.httpAdditionalHeaders = [
                "User-Agent": LumaURLs.metadataUserAgent,
                "Accept": "application/json",
            ]
            self.session = URLSession(configuration: config)
        }
    }

    func catalogISRC(title: String, artist: String?, album: String?) async -> String? {
        let key = "isrc|\(title)|\(artist ?? "")|\(album ?? "")".lowercased()
        if let cached = isrcCache[key] { return cached }
        if let until = lookupCooldown[key], Date() < until { return nil }

        let titleQ = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !titleQ.isEmpty else { return nil }

        // Tight query first, then looser (no album) if empty/failed.
        let queries: [String] = {
            var list: [String] = []
            var tight: [String] = ["recording:\"\(Self.escape(titleQ))\""]
            if let artist, !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                tight.append("artist:\"\(Self.escape(artist.trimmingCharacters(in: .whitespacesAndNewlines)))\"")
            }
            if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                var withAlbum = tight
                withAlbum.append("release:\"\(Self.escape(album.trimmingCharacters(in: .whitespacesAndNewlines)))\"")
                list.append(withAlbum.joined(separator: " AND "))
            }
            list.append(tight.joined(separator: " AND "))
            return list
        }()

        do {
            for query in queries {
                if let isrc = try await searchISRC(query: query, title: titleQ, artist: artist) {
                    isrcCache[key] = isrc
                    return isrc
                }
            }
        } catch {
            guard !Task.isCancelled, !UserFacingError.isCancellation(error) else { return nil }
            Logger.library.warning("MusicBrainz ISRC lookup failed: \(error.logSummary, privacy: .public)")
        }
        lookupCooldown = lookupCooldown.filter { $0.value > Date() }
        if lookupCooldown.count >= 256 { lookupCooldown.removeAll(keepingCapacity: true) }
        lookupCooldown[key] = max(Date().addingTimeInterval(60), blockedUntil)
        return nil
    }

    private func searchISRC(query: String, title: String, artist: String?) async throws -> String? {
        guard var components = URLComponents(string: "https://musicbrainz.org/ws/2/recording") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "8"),
        ]
        guard let url = components.url else { return nil }

        let data = try await getWithRetry(url)
        let page = try JSONDecoder().decode(MBRecordingSearch.self, from: data)
        // Rank only hits that MusicBrainz and the local title/artist agree on; a lower-ranked
        // same-titled cover would otherwise donate its ISRC to this song.
        let accepted = (page.recordings ?? []).compactMap { recording -> (MBRecording, Int)? in
            let candidate = Self.candidate(recording)
            guard MusicBrainzMatchPolicy.accepts(candidate, title: title, artist: artist) else { return nil }
            return (recording, MusicBrainzMatchPolicy.localScore(candidate, title: title, artist: artist))
        }
        for (recording, _) in accepted.sorted(by: { $0.1 > $1.1 }) {
            if let isrc = recording.isrcs?.first(where: MusicBrainzMatchPolicy.isValidISRC) {
                Logger.library.debug(
                    "MusicBrainz ISRC ok isrc=\(isrc, privacy: .private) title=\(recording.title ?? "", privacy: .private)"
                )
                return isrc
            }
            if let id = recording.id, MusicBrainzMatchPolicy.isValidMBID(id),
               let isrc = try await fetchISRCs(recordingID: id).first(where: MusicBrainzMatchPolicy.isValidISRC) {
                Logger.library.debug(
                    "MusicBrainz ISRC ok (detail) isrc=\(isrc, privacy: .private) id=\(id, privacy: .public)"
                )
                return isrc
            }
        }
        return nil
    }

    private func fetchISRCs(recordingID: String) async throws -> [String] {
        guard let url = URL(string: "https://musicbrainz.org/ws/2/recording/\(recordingID)?inc=isrcs&fmt=json") else {
            return []
        }
        let data = try await getWithRetry(url)
        let detail = try JSONDecoder().decode(MBRecordingDetail.self, from: data)
        return detail.isrcs ?? []
    }

    private func getWithRetry(_ url: URL) async throws -> Data {
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try await get(url)
            } catch {
                lastError = error
                if Task.isCancelled || UserFacingError.isCancellation(error) { throw CancellationError() }
                let ns = error as NSError
                let http = error as? HTTPTransferFailure
                let retryable = http.map { $0.statusCode == 429 || (500...599).contains($0.statusCode) } ?? (ns.domain == NSURLErrorDomain
                    && [
                        NSURLErrorTimedOut,
                        NSURLErrorNetworkConnectionLost,
                        NSURLErrorNotConnectedToInternet,
                        NSURLErrorCannotConnectToHost,
                        NSURLErrorSecureConnectionFailed, // -1200 TLS
                        NSURLErrorCannotLoadFromNetwork,
                    ].contains(ns.code))
                let delay = max(retryBaseDelay * pow(2, Double(attempt)), http?.retryAfter ?? 0)
                if retryable {
                    blockedUntil = max(blockedUntil, Date().addingTimeInterval(delay))
                    await requestGate.deferRequests(for: delay)
                }
                guard retryable, attempt < 2 else { throw error }
            }
        }
        throw lastError ?? URLError(.unknown)
    }

    private func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(LumaURLs.metadataUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await requestGate.data(for: request) { [session] in
            try await session.data(for: $0)
        }
    }

    private static func candidate(_ recording: MBRecording) -> MusicBrainzMatchPolicy.Candidate {
        MusicBrainzMatchPolicy.Candidate(
            title: recording.title,
            artistNames: (recording.artistCredit ?? []).compactMap(\.name),
            hasISRC: recording.isrcs?.isEmpty == false,
            searchScore: recording.score
        )
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

}

// MARK: - DTOs
// `nonisolated` so Decodable conformances stay usable inside this actor under
// SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor.

nonisolated private struct MBRecordingSearch: Decodable, Sendable {
    let recordings: [MBRecording]?
}

nonisolated private struct MBRecording: Decodable, Sendable {
    let id: String?
    let title: String?
    let isrcs: [String]?
    let artistCredit: [MBArtistCredit]?
    /// MusicBrainz's own relevance score for the hit (0–100).
    let score: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, isrcs, score
        case artistCredit = "artist-credit"
    }
}

nonisolated private struct MBArtistCredit: Decodable, Sendable {
    let name: String?
}

nonisolated private struct MBRecordingDetail: Decodable, Sendable {
    let isrcs: [String]?
}
