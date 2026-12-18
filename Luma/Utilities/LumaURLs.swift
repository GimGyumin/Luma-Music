// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

nonisolated enum LumaURLs {
    static let listenBrainz = URL(string: "https://listenbrainz.org")!

    // Official Luma Music project endpoints. Guides are fetched only from this repository.
    static let repository = URL(string: "https://github.com/GimGyumin/Luma-Music")!

    /// User-Agent for public metadata services (MusicBrainz, Wikimedia, LRCLIB).
    /// Their API policies ask for `Application/version ( contact )`; the contact is
    /// the project's public repository, never anything about the user.
    static let metadataUserAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "Luma/\(version) ( \(repository.absoluteString) )"
    }()

    static func newIssue(title: String, body: String) -> URL? {
        var components = URLComponents(string: "https://github.com/GimGyumin/Luma-Music/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: body)
        ]
        return components?.url
    }

    static func isTrustedGitHubURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host == "www.github.com" || host == "raw.githubusercontent.com"
    }
}
