// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

// MARK: - HTTP client protocol (testable)

/// Minimal transport used by the resolver, so tests can script responses.
protocol ArtistImageHTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: ArtistImageHTTPClient {}

// MARK: - Actor

/// Finds a photo for an artist who is not in the library by following MusicBrainz to the
/// artist's Wikidata item and from there to its image on Wikimedia Commons.
///
/// Recommendations that carry a MusicBrainz ID go straight to the lookup; the rest (for
/// instance those from the Subsonic provider, which has no MBIDs) are first matched by name
/// through a MusicBrainz search. Answers stay in memory, failures are remembered briefly, and
/// simultaneous requests for one artist share a single lookup.
actor ExternalArtistImageResolver {
    private let httpClient: any ArtistImageHTTPClient
    /// MusicBrainz rate limiting. The default client shares the app-wide gate; an injected
    /// client gets its own so that tests do not wait on each other.
    private let musicBrainzGate: MusicBrainzRequestGate
    /// Resolved image URLs, keyed by "mbid:<mbid>" or "name:<lower-cased name>". Bounded so a
    /// long session of browsing recommendations cannot grow it without end.
    private var resolved = CostBoundedCache<String, URL>(countLimit: 512, costLimit: 512)
    /// Lookups that found nothing; retried only after their lifetime ends. Thirty seconds sent
    /// the same artists back through the shared one-request-a-second MusicBrainz queue every
    /// time a page was reopened.
    private var recentMisses = ExpiringBoundedCache<String, Bool>(countLimit: 256, costLimit: 256, lifetime: 300)
    private var pendingLookups: [String: PendingLookup] = [:]

    /// A running lookup and how many callers are still waiting for it. When the last one goes
    /// away (its view disappeared), the lookup is cancelled so it stops holding MusicBrainz
    /// request slots that other lookups are queued behind.
    private struct PendingLookup {
        let task: Task<URL?, Never>
        var waiters: Int
    }

    init(httpClient: (any ArtistImageHTTPClient)? = nil) {
        if let httpClient {
            self.httpClient = httpClient
            musicBrainzGate = MusicBrainzRequestGate()
        } else {
            self.httpClient = URLSession.shared
            musicBrainzGate = .shared
        }
    }

    // MARK: - Public API

    /// Looks up by MBID when the recommendation has a non-blank one, otherwise by name.
    func resolveImageURL(for recommendation: SimilarArtistRecommendation) async -> URL? {
        let mbid = recommendation.mbid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard mbid.isEmpty else {
            return await resolveImageURL(forArtistMBID: mbid)
        }
        return await resolveImageURL(forArtistName: recommendation.name)
    }

    /// MusicBrainz ID → Wikidata item → Commons image.
    func resolveImageURL(forArtistMBID mbid: String) async -> URL? {
        let identifier = mbid.trimmingCharacters(in: .whitespacesAndNewlines)
        if identifier.isEmpty {
            Logger.artistArtwork.debug("Skipped resolution: empty MBID")
            return nil
        }
        return await sharedLookup(key: "mbid:" + identifier) {
            await self.commonsImageURL(forMBID: identifier)
        }
    }

    /// Finds the artist's MBID with a MusicBrainz search, then continues as for an MBID.
    func resolveImageURL(forArtistName name: String) async -> URL? {
        let key = "name:" + name.lowercased().trimmingCharacters(in: .whitespaces)
        return await sharedLookup(key: key) {
            guard let mbid = await self.bestMatchingMBID(for: name) else { return nil }
            return await self.commonsImageURL(forMBID: mbid)
        }
    }

    /// Evidence for linking an artist to Apple Music. Only an MBID that came from the user's
    /// server may be used to establish that link.
    func appleMusicEvidence(forArtistMBID id: UUID) async -> AppleArtistMatch.MusicBrainzEvidence? {
        if Task.isCancelled { return nil }
        guard let artist = try? await musicBrainzArtist(mbid: id.uuidString.lowercased(), includeAliases: true),
              let returnedID = artist.id,
              UUID(uuidString: returnedID) == id else { return nil }

        let appleIDs = Set((artist.relations ?? []).compactMap { relation -> String? in
            guard let resource = relation.url?.resource, let link = URL(string: resource) else { return nil }
            return AppleArtistMatch.MusicBrainzEvidence.artistID(from: link)
        })
        var names: [String] = []
        if let primaryName = artist.name { names.append(primaryName) }
        names += (artist.aliases ?? []).map { $0.name }
        return .init(names: names, appleArtistID: appleIDs.count == 1 ? appleIDs.first : nil)
    }

    // MARK: - Cache / dedup helper

    /// Answers from the cache when possible, joins an identical lookup already running, and
    /// otherwise starts `work`, recording its result (or, unless cancelled, its miss).
    private func sharedLookup(key: String, work: @escaping @Sendable () async -> URL?) async -> URL? {
        if let known = resolved.value(forKey: key) { return known }
        guard recentMisses.value(forKey: key) == nil else { return nil }
        if Task.isCancelled { return nil }

        let lookup: Task<URL?, Never>
        if var running = pendingLookups[key] {
            running.waiters += 1
            pendingLookups[key] = running
            lookup = running.task
        } else {
            lookup = Task<URL?, Never> { await work() }
            pendingLookups[key] = PendingLookup(task: lookup, waiters: 1)
        }
        let outcome = await withTaskCancellationHandler {
            await lookup.value
        } onCancel: {
            Task { await self.waiterLeft(key: key, lookup: lookup) }
        }
        finish(key: key, lookup: lookup, outcome: outcome)
        return outcome
    }

    private func waiterLeft(key: String, lookup: Task<URL?, Never>) {
        guard var running = pendingLookups[key], running.task == lookup else { return }
        running.waiters -= 1
        if running.waiters > 0 {
            pendingLookups[key] = running
        } else {
            pendingLookups[key] = nil
            lookup.cancel()
        }
    }

    /// Records the answer once, whichever waiter sees it first. A cancelled lookup records
    /// nothing, so the next request tries again.
    private func finish(key: String, lookup: Task<URL?, Never>, outcome: URL?) {
        guard pendingLookups[key]?.task == lookup else { return }
        pendingLookups[key] = nil
        if let outcome {
            resolved.insert(outcome, forKey: key, cost: 1)
        } else if !lookup.isCancelled {
            recentMisses.insert(true, forKey: key, cost: 1)
        }
    }

    // MARK: - Pipeline stages

    private func commonsImageURL(forMBID mbid: String) async -> URL? {
        guard let itemID = await wikidataItemID(forMBID: mbid),
              let fileName = await commonsFileName(forItem: itemID),
              let escapedName = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        else { return nil }
        return URL(string: "https://commons.wikimedia.org/wiki/Special:FilePath/\(escapedName)?width=500")
    }

    /// Top MusicBrainz search hit that is trustworthy enough: a score of 90 or more, or a
    /// score in the 80s together with an exact (case- and accent-insensitive) name match.
    private func bestMatchingMBID(for name: String) async -> String? {
        let wantedName = Self.comparableName(name)

        guard var components = URLComponents(string: "https://musicbrainz.org/ws/2/artist") else { return nil }
        components.queryItems = [("query", "artist:\"\(name)\""), ("limit", "3"), ("fmt", "json")]
            .map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let searchURL = components.url else { return nil }

        do {
            let payload = try await throttledData(for: Self.musicBrainzRequest(searchURL))
            let hits = try JSONDecoder().decode(MusicBrainzSearchPage.self, from: payload).artists ?? []
            guard let match = hits.first(where: { Self.isTrustworthy($0, forName: wantedName) }) else {
                Logger.artistArtwork.debug("MB search no match for '\(name, privacy: .private)' (best score=\(hits.first?.score ?? 0, privacy: .public))")
                return nil
            }
            Logger.artistArtwork.debug("MB search resolved '\(name, privacy: .private)' → MBID=\(match.id, privacy: .public) score=\(match.score ?? 0, privacy: .public)")
            return match.id
        } catch {
            if Task.isCancelled || UserFacingError.isCancellation(error) { return nil }
            Logger.artistArtwork.warning("MB search failed for '\(name, privacy: .private)': \(error.logSummary, privacy: .public)")
            return nil
        }
    }

    private func musicBrainzArtist(mbid: String, includeAliases: Bool = false) async throws -> MusicBrainzArtistRecord {
        let includes = includeAliases ? "url-rels+aliases" : "url-rels"
        guard let lookupURL = URL(string: "https://musicbrainz.org/ws/2/artist/\(mbid)?inc=\(includes)&fmt=json") else {
            throw URLError(.badURL)
        }
        let payload = try await throttledData(for: Self.musicBrainzRequest(lookupURL))
        return try JSONDecoder().decode(MusicBrainzArtistRecord.self, from: payload)
    }

    private func wikidataItemID(forMBID mbid: String) async -> String? {
        do {
            let artist = try await musicBrainzArtist(mbid: mbid)
            let wikidataLink = artist.relations?.first { relation in
                relation.type == "wikidata" && relation.url?.resource.contains("wikidata.org/wiki/Q") == true
            }
            guard let itemID = wikidataLink?.url?.resource.components(separatedBy: "/").last,
                  itemID.hasPrefix("Q") else {
                Logger.artistArtwork.debug("No Wikidata relation for MBID=\(mbid, privacy: .public)")
                return nil
            }
            Logger.artistArtwork.debug("MBID=\(mbid, privacy: .public) → Wikidata=\(itemID, privacy: .public)")
            return itemID
        } catch {
            if Task.isCancelled || UserFacingError.isCancellation(error) { return nil }
            Logger.artistArtwork.warning("MB fetch failed for MBID=\(mbid, privacy: .public): \(error.logSummary, privacy: .public)")
            return nil
        }
    }

    /// Commons file name from the item's P18 (image) claim.
    private func commonsFileName(forItem itemID: String) async -> String? {
        let address = "https://www.wikidata.org/w/api.php?action=wbgetentities&ids=\(itemID)&props=claims&format=json"
        guard let entitiesURL = URL(string: address) else {
            Logger.artistArtwork.warning("fetchCommonsFilename: could not build URL for Wikidata=\(itemID, privacy: .public)")
            return nil
        }

        do {
            let (payload, _) = try await httpClient.data(for: URLRequest(url: entitiesURL, timeoutInterval: 10))
            let items = try JSONDecoder().decode(WikidataEntities.self, from: payload).entities
            guard let fileName = items[itemID]?.claims?["P18"]?.first?.mainsnak.datavalue?.value else {
                Logger.artistArtwork.debug("No P18 for Wikidata=\(itemID, privacy: .public)")
                return nil
            }
            Logger.artistArtwork.debug("Wikidata=\(itemID, privacy: .public) P18=\(fileName, privacy: .private)")
            return fileName
        } catch {
            Logger.artistArtwork.warning("Wikidata fetch failed for \(itemID, privacy: .public): \(error.logSummary, privacy: .public)")
            return nil
        }
    }

    // MARK: - Request helpers

    /// Sends a MusicBrainz request through the shared rate-limit gate.
    private func throttledData(for request: URLRequest) async throws -> Data {
        try await musicBrainzGate.data(for: request) { [httpClient] outgoing in
            try await httpClient.data(for: outgoing)
        }
    }

    /// MusicBrainz asks clients to identify themselves; requests give up after 10 seconds.
    nonisolated private static func musicBrainzRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(LumaURLs.metadataUserAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    nonisolated private static func isTrustworthy(_ hit: MusicBrainzSearchHit, forName wantedName: String) -> Bool {
        let score = hit.score ?? 0
        if score >= 90 { return true }
        guard score >= 80 else { return false }
        return comparableName(hit.name) == wantedName
    }

    /// Lower-cased, trimmed and accent-folded form used to compare artist names.
    nonisolated private static func comparableName(_ name: String) -> String {
        name.lowercased()
            .trimmingCharacters(in: .whitespaces)
            .folding(options: .diacriticInsensitive, locale: .current)
    }
}

// MARK: - MusicBrainz response models

nonisolated private struct MusicBrainzSearchPage: Decodable {
    let artists: [MusicBrainzSearchHit]?
}

nonisolated private struct MusicBrainzSearchHit: Decodable {
    let id: String
    let name: String
    let score: Int?
}

nonisolated private struct MusicBrainzArtistRecord: Decodable {
    struct Alias: Decodable { let name: String }

    let id: String?
    let name: String?
    let aliases: [Alias]?
    let relations: [MusicBrainzRelation]?
}

nonisolated private struct MusicBrainzRelation: Decodable {
    let type: String
    let url: MusicBrainzLink?
}

nonisolated private struct MusicBrainzLink: Decodable {
    let resource: String
}

// MARK: - Wikidata response models

nonisolated private struct WikidataEntities: Decodable {
    let entities: [String: WikidataItem]
}

nonisolated private struct WikidataItem: Decodable {
    let claims: [String: [WikidataClaim]]?
}

nonisolated private struct WikidataClaim: Decodable {
    let mainsnak: WikidataSnak
}

nonisolated private struct WikidataSnak: Decodable {
    let datavalue: WikidataValue?
}

nonisolated private struct WikidataValue: Decodable {
    /// Image claims (P18) hold a plain string, the Commons file name. Other properties store
    /// structured objects here; those decode to `nil` instead of failing the whole response.
    let value: String?

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        value = try? fields.decode(String.self, forKey: .value)
    }

    private enum CodingKeys: String, CodingKey { case value }
}
