// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// Wraps Navidrome's `createShare` API and returns the link to hand out.
enum ShareService {
    /// Luma's share page (`web/share/index.html`).
    static let sharePageAddress = "https://gimgyumin.github.io/luma-share/"

    /// Links open Luma's share page, which shows the server's share. When off, they open the
    /// server's own page.
    static let usesSharePage = true

    /// Creates a share and returns its page URL. Navidrome takes quality and
    /// download choices only through its own API, so that is used when the
    /// account can sign in to it; other servers get a plain Subsonic share.
    static func createShare(
        id: String,
        options: ShareOptions,
        serverService: any ServerServiceProtocol
    ) async throws -> URL {
        guard let server = await MainActor.run(body: { serverService.state.activeServer }) else {
            throw ShareError.invalidShareURL
        }
        // One account owns the client, password and headers throughout.
        let context = try await serverService.requestContext(serverID: server.id)
        let trimmed = options.description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = trimmed?.isEmpty == false ? trimmed : nil

        var publicURL: URL?
        if let baseURL = URL(string: server.baseURL),
           !context.credentials.password.isEmpty,
           (try? await context.client.loadCapabilities())?.serverType?.lowercased() == "navidrome" {
            do {
                publicURL = try await createNavidromeShare(
                    id: id, options: options, description: description,
                    baseURL: baseURL, username: server.username, context: context)
            } catch {
                try Task.checkCancellation()
                if options.requiresNativeShare { throw error }
            }
        }
        if publicURL == nil {
            let shares = try await context.client.createShare(
                ids: [id], description: description, expires: options.expires)
            publicURL = validatedPublicURL(shares.first?.url)
        }
        guard let publicURL else { throw ShareError.invalidShareURL }
        guard usesSharePage else { return publicURL }
        let song = try? await context.client.getSong(id: id)
        try Task.checkCancellation()
        let extras: SharePageExtras?
        if let song {
            let lyrics = try? await context.client.getLyricsBySongId(id: song.id)
            extras = lyrics.flatMap(ShareLyrics.init).map { SharePageExtras(l: $0) }
        } else {
            extras = SharePageExtras(songs: await collectionSongs(id: id, client: context.client), quality: options.quality)
        }
        try Task.checkCancellation()
        return pageURL(for: publicURL, title: description,
                       details: song.map { ShareSongDetails(song: $0, quality: options.quality) }, extras: extras)
    }

    /// The songs of a shared album or playlist. The id alone does not say which it is.
    private static func collectionSongs(id: String, client: SwiftSonicClient) async -> [Song] {
        if let songs = try? await client.getAlbum(id: id).song, !songs.isEmpty { return songs }
        return (try? await client.getPlaylist(id: id).entry) ?? []
    }

    private static func createNavidromeShare(
        id: String,
        options: ShareOptions,
        description: String?,
        baseURL: URL,
        username: String,
        context: ServerRequestContext
    ) async throws -> URL {
        let api = NavidromeNativeAPI(transport: CustomHeadersTransport(headers: context.credentials.customHeaders))
        let token = try await api.authenticate(
            baseURL: baseURL, username: username, password: context.credentials.password)
        // Navidrome replaces a missing expiry with its default (one year), so
        // "never" has to be a date.
        let expires = options.expires ?? Calendar.current.date(byAdding: .year, value: 100, to: Date())
        let created = try await api.createShare(
            baseURL: baseURL, token: token, resourceIDs: [id], description: description,
            downloadAllowed: options.allowDownloads, expires: expires,
            format: options.quality.format, maxBitRate: options.quality.maxBitRate)
        // The server may publish shares under another address than the one the
        // app connects to (`ShareURL`); prefer what it reports.
        let listed = try? await context.client.getShares()
        return validatedPublicURL(listed?.first { $0.id == created.lastPathComponent }?.url) ?? created
    }

    /// The share page showing `shareURL`. Everything travels in the fragment, so
    /// the page's host never receives it. The title is carried along because the
    /// page cannot read an `http` server and would otherwise have nothing to show.
    static func pageURL(for shareURL: URL, title: String?, details: ShareSongDetails? = nil,
                        extras: SharePageExtras? = nil) -> URL {
        func encode(_ value: String) -> String? {
            value.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        }
        guard let address = encode(shareURL.absoluteString) else { return shareURL }
        var fragment = "u=\(address)"
        if let title, !title.isEmpty, let encoded = encode(title) {
            fragment += "&t=\(encoded)"
        }
        if let details, let data = try? JSONEncoder().encode(details),
           let encoded = encode(String(decoding: data, as: UTF8.self)) {
            fragment += "&m=\(encoded)"
        }
        if let packed = extras?.packed() { fragment += "&z=\(packed)" }
        return URL(string: "\(sharePageAddress)#\(fragment)") ?? shareURL
    }

    static func validatedPublicURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }
}

/// What the share page shows about a song and the server's share document does
/// not carry. Short keys keep the link short; `web/share/index.html` reads them.
nonisolated struct ShareSongDetails: Encodable, Sendable {
    var y: Int?
    var g: String?
    var n: Int?
    var d: Int?
    var f: String?
    var b: Int?
    var bd: Int?
    var sr: Int?
    /// Streaming bit-rate cap, `0` for the original file.
    var s: Int
    var c: [[String]]?

    init(song: Song, quality: ShareQuality) {
        y = song.year
        g = song.genre
        n = song.track
        d = song.discNumber
        f = song.suffix
        b = song.bitRate
        bd = song.bitDepth.flatMap { $0 > 0 ? $0 : nil }
        sr = song.samplingRate
        s = quality.maxBitRate
        var credits = (song.contributors ?? []).prefix(8).map { [$0.role, $0.artist.name] }
        if credits.isEmpty, let composer = song.displayComposer, !composer.isEmpty {
            credits = [["composer", composer]]
        }
        c = credits.isEmpty ? nil : credits
    }
}

/// Lyrics from the server, for the share page. A synced line is `[milliseconds, text]`.
nonisolated struct ShareLyrics: Encodable, Sendable, Equatable {
    struct Line: Encodable, Sendable, Equatable {
        let start: Int?
        let text: String

        func encode(to encoder: any Encoder) throws {
            if let start {
                var pair = encoder.unkeyedContainer()
                try pair.encode(start)
                try pair.encode(text)
            } else {
                var value = encoder.singleValueContainer()
                try value.encode(text)
            }
        }
    }

    /// Whether the lines carry times.
    var s: Bool
    var x: [Line]

    init?(_ list: LyricsList) {
        let main = list.structuredLyrics.filter { $0.kind == nil || $0.kind == .main }
        let sets = main.isEmpty ? list.structuredLyrics : main
        guard let chosen = sets.first(where: \.synced) ?? sets.first,
              chosen.line.contains(where: { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        let synced = chosen.synced && chosen.line.allSatisfy { $0.start != nil }
        s = synced
        // A positive offset means the lyrics appear sooner.
        let lines = chosen.line.map {
            Line(start: synced ? $0.start.map { max(0, $0 - chosen.offset) } : nil, text: $0.value)
        }
        x = synced ? lines.sorted { ($0.start ?? 0) < ($1.start ?? 0) } : lines
    }
}

/// What is too long to travel as plain text: every song's credits, or one song's lyrics.
/// The page reads it from the fragment as deflated JSON in URL-safe Base64.
nonisolated struct SharePageExtras: Encodable, Sendable {
    struct Entry: Encodable, Sendable {
        let title: String
        var details: ShareSongDetails?
        private enum CodingKeys: String, CodingKey { case title = "t" }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(title, forKey: .title)
            try details?.encode(to: encoder)
        }
    }

    /// Longer links stop working in some messengers.
    static let maximumLength = 6_000

    var k: [Entry]?
    var l: ShareLyrics?

    init(l: ShareLyrics) { self.l = l }

    init?(songs: [Song], quality: ShareQuality) {
        guard !songs.isEmpty else { return nil }
        k = songs.map { Entry(title: $0.title, details: ShareSongDetails(song: $0, quality: quality)) }
    }

    /// Nil when it would make the link too long. The page then shows what the server's
    /// share says.
    func packed() -> String? {
        guard let json = try? JSONEncoder().encode(self),
              let deflated = try? (json as NSData).compressed(using: .zlib) as Data else { return nil }
        let value = deflated.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return value.count <= Self.maximumLength ? value : nil
    }
}

enum ShareError: LocalizedError {
    case invalidShareURL

    var errorDescription: String? {
        switch self {
        case .invalidShareURL:
            return String(localized: "Couldn’t create the share link.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale, comment: "Error: share link creation failed")
        }
    }
}
