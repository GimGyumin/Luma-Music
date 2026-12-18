// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// A web service the user added for finding a release elsewhere. `urlTemplate` contains one
/// `%s`, which is replaced by the escaped search term "artist album".
nonisolated struct ExternalReleaseProvider: Sendable, Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var urlTemplate: String

    init(id providerID: UUID = UUID(), name displayName: String, urlTemplate template: String) {
        id = providerID
        name = displayName
        urlTemplate = template
    }

    /// Fills the template with the trimmed artist name and album title joined by a space.
    /// Returns `nil` when the term cannot be escaped or the result does not parse as a URL.
    func buildURL(artistName: String, albumTitle: String) -> URL? {
        let searchTerm = [artistName, albumTitle]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: " ")
        guard let escapedTerm = searchTerm.addingPercentEncoding(withAllowedCharacters: Self.searchTermEncoding) else {
            return nil
        }
        return URL(string: urlTemplate.replacingOccurrences(of: Self.placeholder, with: escapedTerm))
    }

    /// Checks whether a template may be stored; anything other than `.valid` says why not.
    static func validate(urlTemplate: String) -> ValidationResult {
        let normalized = urlTemplate.trimmingCharacters(in: .whitespaces).lowercased()

        // Only web links are accepted. `javascript:` is rejected by name as well, so that
        // this guarantee does not hinge on the generic scheme check that follows.
        if normalized.hasPrefix("javascript:") { return .invalidScheme }
        let webSchemes = ["http://", "https://"]
        guard webSchemes.contains(where: { normalized.hasPrefix($0) }) else { return .invalidScheme }

        switch urlTemplate.components(separatedBy: placeholder).count - 1 {
        case 0:
            return .missingPlaceholder
        case 1:
            break
        default:
            return .multiplePlaceholders
        }

        // Try a filled-in template. `URL(string:)` alone is too forgiving here: it accepts
        // hosts such as `[invalid]`, so the host is read through URLComponents instead, and a
        // bracket in it is treated as malformed because no real domain contains one.
        let sample = urlTemplate.replacingOccurrences(of: placeholder, with: "test")
        guard let host = URLComponents(string: sample)?.percentEncodedHost,
              !host.isEmpty,
              !host.contains("[") else { return .malformed }
        return .valid
    }

    /// A name must contain something other than spaces and be at most 50 characters long.
    static func validate(name: String) -> Bool {
        guard name.count <= maximumNameLength else { return false }
        return !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    enum ValidationResult: Equatable {
        case valid
        case invalidScheme
        case missingPlaceholder
        case multiplePlaceholders
        case malformed
    }

    private static let placeholder = "%s"
    private static let maximumNameLength = 50

    /// URL query characters minus the ones that delimit query parameters, so that `&`, `/`
    /// and friends inside a search term are escaped (`&` becomes `%26`, `/` becomes `%2F`).
    private static let searchTermEncoding = CharacterSet.urlQueryAllowed
        .subtracting(CharacterSet(charactersIn: "&=+/?#%;,"))
}
