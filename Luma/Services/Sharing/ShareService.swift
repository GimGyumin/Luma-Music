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

    /// Off for now: links open the server's own share page.
    static let usesSharePage = false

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
        // Only a song has these; album and playlist ids simply answer nothing.
        let song = try? await context.client.getSong(id: id)
        try Task.checkCancellation()
        return pageURL(for: publicURL, title: description,
                       details: song.map { ShareSongDetails(song: $0, quality: options.quality) })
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
    static func pageURL(for shareURL: URL, title: String?, details: ShareSongDetails? = nil) -> URL {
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
struct ShareSongDetails: Encodable, Sendable {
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

enum ShareError: LocalizedError {
    case invalidShareURL

    var errorDescription: String? {
        switch self {
        case .invalidShareURL:
            return String(localized: "Couldn’t create the share link.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale, comment: "Error: share link creation failed")
        }
    }
}
