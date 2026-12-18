// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// Talks to the ListenBrainz HTTP API.
///
/// The actor keeps nothing but its transport: no cache and no stored configuration. Usernames
/// and tokens never reach the log; only status codes and rate-limit headers are written there.
actor ListenBrainzClient {
    private let http: any ListenBrainzTransport

    init(transport: any ListenBrainzTransport) {
        http = transport
    }

    // MARK: - Token validation

    /// Asks the server at `rootURL` whether `token` is accepted (`/1/validate-token`).
    ///
    /// A token the server rejects, whether with `valid: false` or with HTTP 401, is reported as
    /// `isValid == false` rather than thrown: it is something the user fixes by entering
    /// another token. The token itself is never logged or placed in an error.
    func validateToken(_ token: String, rootURL: URL) async throws -> ListenBrainzValidation {
        let target = try endpoint("/1/validate-token", under: rootURL)
        let request = makeRequest(method: "GET", url: target, headers: ["Authorization": "Token \(token)"])
        let (body, reply) = try await exchange(request)
        logStatus(of: reply, during: "validateToken")

        switch reply.statusCode {
        case 200:
            let verdict = try decode(LBTokenStatusReply.self, from: body)
            return ListenBrainzValidation(isValid: verdict.accepted, username: verdict.accountName)
        case 401:
            // A rejected token is the user's to fix, so it is an answer rather than an error.
            return ListenBrainzValidation(isValid: false, username: nil)
        default:
            throw failure(for: reply)
        }
    }

    // MARK: - Username validation

    /// Returns `true` when ListenBrainz knows `username`.
    ///
    /// The check calls the JSON endpoint `/1/user/{username}/listen-count`, which answers 200
    /// for an existing account and 404 otherwise. (`/1/user/{name}` is a web page that
    /// redirects to HTML, so it cannot be used here.) Malformed names are rejected locally,
    /// before anything is sent.
    func validateUsername(_ username: String) async throws -> Bool {
        guard ListenBrainzUsernameRule.accepts(username),
              let target = userEndpoint(for: username, resource: "listen-count") else {
            throw ListenBrainzError.invalidUsername
        }

        let (body, reply) = try await exchange(makeRequest(method: "GET", url: target))
        logRemainingBudget(of: reply, during: "validateUsername")
        logStatus(of: reply, during: "validateUsername")

        switch reply.statusCode {
        case 200:
            let listenCount = try decode(LBListenCountResponse.self, from: body).payload.count
            Logger.listenBrainz.debug("validateUsername listen-count=\(listenCount, privacy: .public)")
            return true
        case 401:
            throw ListenBrainzError.unauthorized
        case 404:
            throw ListenBrainzError.userNotFound
        default:
            throw failure(for: reply)
        }
    }

    // MARK: - Fresh releases

    /// Returns the personalised fresh releases of `username`.
    ///
    /// - Parameters:
    ///   - daysWindow: How many days around today to cover.
    ///   - includePast: Whether releases from the last `daysWindow` days are included (default `true`).
    ///   - includeFuture: Whether announced releases within `daysWindow` days are included (default `false`).
    ///
    /// The username is never logged.
    func freshReleases(
        forUser username: String,
        daysWindow: Int = 90,
        includePast: Bool = true,
        includeFuture: Bool = false
    ) async throws -> [LBFreshReleaseDTO] {
        let filters = [
            URLQueryItem(name: "days", value: String(daysWindow)),
            URLQueryItem(name: "past", value: String(includePast)),
            URLQueryItem(name: "future", value: String(includeFuture)),
        ]
        guard let target = userEndpoint(for: username, resource: "fresh_releases", query: filters) else {
            throw ListenBrainzError.invalidUsername
        }

        let startedAt = Date()
        let (body, reply) = try await exchange(makeRequest(method: "GET", url: target))
        let seconds = String(format: "%.2f", Date().timeIntervalSince(startedAt))
        Logger.listenBrainz.debug("freshReleases HTTP \(reply.statusCode, privacy: .public) in \(seconds, privacy: .public)s")
        logRemainingBudget(of: reply, during: "freshReleases")

        if reply.statusCode == 404 {
            throw ListenBrainzError.userNotFound
        }
        guard reply.statusCode == 200 else {
            throw failure(for: reply)
        }

        let releases = try decode(LBFreshReleasesResponse.self, from: body).payload.releases
        Logger.listenBrainz.debug("freshReleases parsed \(releases.count, privacy: .public) releases")
        return releases
    }

    // MARK: - Similar artists

    /// Returns the artists ListenBrainz considers similar to the artist with MusicBrainz ID `mbid`.
    ///
    /// This uses `POST https://listenbrainz.org/artist/{mbid}/`, the data endpoint behind the
    /// website's artist page rather than a versioned public API. It lists at most 18 artists,
    /// most similar first. An artist ListenBrainz does not know (HTTP 404) yields an empty list.
    func similarArtists(mbid: String) async throws -> [LBSimilarArtistDTO] {
        guard let target = URL(string: "https://listenbrainz.org/artist/\(mbid)/") else {
            return []
        }

        let request = makeRequest(method: "POST", url: target, headers: ["Accept": "application/json"])
        let (body, reply) = try await exchange(request)
        Logger.listenBrainz.debug("similarArtists HTTP \(reply.statusCode, privacy: .public) for mbid=\(mbid, privacy: .public)")

        if reply.statusCode == 404 {
            Logger.listenBrainz.debug("similarArtists: artist not found in LB for mbid=\(mbid, privacy: .public)")
            return []
        }
        guard reply.statusCode == 200 else {
            throw failure(for: reply)
        }

        let artists = try decode(LBSimilarArtistsResponse.self, from: body).similarArtists.artists
        Logger.listenBrainz.debug("similarArtists: parsed \(artists.count, privacy: .public) artists")
        return artists
    }

    // MARK: - Submit listens

    /// Tells ListenBrainz that `track` has started playing. No timestamp is sent.
    func submitPlayingNow(track: LBTrackMetadata, rootURL: URL, token: String) async throws {
        let entry = LBListenSubmissionEntry(listenedAt: nil, track: track)
        try await post(LBListenSubmission(kind: "playing_now", entries: [entry]), rootURL: rootURL, token: token)
    }

    /// Records one finished listen that happened at the Unix time `listenedAt`.
    func submitListen(track: LBTrackMetadata, listenedAt: Int, rootURL: URL, token: String) async throws {
        let entry = LBListenSubmissionEntry(listenedAt: listenedAt, track: track)
        try await post(LBListenSubmission(kind: "single", entries: [entry]), rootURL: rootURL, token: token)
    }

    /// Records several finished listens in one "import" request, each with its own timestamp.
    /// The offline queue uses this when it flushes.
    func submitImport(listens: [(listenedAt: Int, track: LBTrackMetadata)], rootURL: URL, token: String) async throws {
        var entries: [LBListenSubmissionEntry] = []
        entries.reserveCapacity(listens.count)
        for listen in listens {
            entries.append(LBListenSubmissionEntry(listenedAt: listen.listenedAt, track: listen.track))
        }
        try await post(LBListenSubmission(kind: "import", entries: entries), rootURL: rootURL, token: token)
    }

    /// Sends `submission` to `/1/submit-listens`. Only HTTP 200 counts as success.
    private func post(_ submission: LBListenSubmission, rootURL: URL, token: String) async throws {
        let target = try endpoint("/1/submit-listens", under: rootURL)
        let payload = try JSONEncoder().encode(submission)
        let request = makeRequest(
            method: "POST",
            url: target,
            headers: [
                "Content-Type": "application/json",
                "Authorization": "Token \(token)",
            ],
            body: payload
        )

        let reply = try await exchange(request).1
        logStatus(of: reply, during: "submitListens")

        if reply.statusCode == 200 { return }
        if reply.statusCode == 401 { throw ListenBrainzError.unauthorized }
        throw failure(for: reply)
    }

    // MARK: - Request plumbing

    /// Appends `path` to the path of `rootURL`, dropping one trailing slash from the root first,
    /// so self-hosted servers mounted under a sub-path keep working.
    private func endpoint(_ path: String, under rootURL: URL) throws -> URL {
        let malformed = ListenBrainzError.network(URLError(.badURL))
        guard var parts = URLComponents(url: rootURL, resolvingAgainstBaseURL: false) else {
            throw malformed
        }
        var prefix = parts.path
        if prefix.hasSuffix("/") {
            prefix.removeLast()
        }
        parts.path = prefix + path
        guard let resolved = parts.url else {
            throw malformed
        }
        return resolved
    }

    /// Builds `https://api.listenbrainz.org/1/user/{username}/{resource}`.
    private func userEndpoint(for username: String, resource: String, query: [URLQueryItem]? = nil) -> URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "api.listenbrainz.org"
        parts.path = "/1/user/\(username)/\(resource)"
        parts.queryItems = query
        return parts.url
    }

    private func makeRequest(
        method: String,
        url target: URL,
        headers: [String: String] = [:],
        body: Data? = nil
    ) -> URLRequest {
        var outgoing = URLRequest(url: target)
        outgoing.httpMethod = method
        for (field, value) in headers {
            outgoing.setValue(value, forHTTPHeaderField: field)
        }
        outgoing.httpBody = body
        return outgoing
    }

    /// Sends `request`. Errors that are already `ListenBrainzError` pass through; anything
    /// else the transport throws is reported as `.network`.
    private func exchange(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await http.send(request)
        } catch let known as ListenBrainzError {
            throw known
        } catch let underlying {
            throw ListenBrainzError.network(underlying)
        }
    }

    /// Decodes `body`, reporting any failure as `.decoding`.
    private func decode<Payload: Decodable>(_ type: Payload.Type, from body: Data) throws -> Payload {
        do {
            return try JSONDecoder().decode(type, from: body)
        } catch let underlying {
            throw ListenBrainzError.decoding(underlying)
        }
    }

    /// The error for a status the caller does not handle itself: 429 becomes `.rateLimited`
    /// (with the `Retry-After` delay in seconds when the header holds a number), anything else
    /// becomes `.httpError`.
    private func failure(for reply: HTTPURLResponse) -> ListenBrainzError {
        let status = reply.statusCode
        guard status == 429 else {
            return .httpError(statusCode: status)
        }
        guard let header = reply.value(forHTTPHeaderField: "Retry-After") else {
            return .rateLimited(retryAfter: nil)
        }
        return .rateLimited(retryAfter: TimeInterval(header))
    }

    // MARK: - Logging

    private func logStatus(of reply: HTTPURLResponse, during operation: String) {
        Logger.listenBrainz.debug("\(operation, privacy: .public) HTTP \(reply.statusCode, privacy: .public)")
    }

    private func logRemainingBudget(of reply: HTTPURLResponse, during operation: String) {
        guard let remaining = reply.value(forHTTPHeaderField: "X-RateLimit-Remaining") else { return }
        Logger.listenBrainz.debug("\(operation, privacy: .public) X-RateLimit-Remaining: \(remaining, privacy: .public)")
    }
}

/// Body of a 200 answer from `/1/validate-token`.
private nonisolated struct LBTokenStatusReply: Decodable, Sendable {
    let accepted: Bool
    let accountName: String?

    private enum CodingKeys: String, CodingKey {
        case accepted = "valid"
        case accountName = "user_name"
    }
}
