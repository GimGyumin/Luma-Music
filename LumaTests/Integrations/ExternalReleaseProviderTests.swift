// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Helpers

/// Shorthand for running the template validator.
private func verdict(for template: String) -> ExternalReleaseProvider.ValidationResult {
    ExternalReleaseProvider.validate(urlTemplate: template)
}

/// A name exactly `length` characters long.
private func letters(_ length: Int) -> String {
    String(repeating: "a", count: length)
}

// MARK: - Template validation

@Suite("ExternalReleaseProvider — validate(urlTemplate:)")
struct ExternalReleaseProviderValidationTests {

    @Test("An https template with one placeholder is accepted")
    func httpsTemplateAccepted() {
        #expect(verdict(for: "https://bandcamp.com/search?q=%s") == .valid)
    }

    @Test("An http template with one placeholder is accepted")
    func httpTemplateAccepted() {
        #expect(verdict(for: "http://example.com/search?q=%s") == .valid)
    }

    @Test("A template without %s is reported as missing its placeholder")
    func templateWithoutPlaceholder() {
        #expect(verdict(for: "https://bandcamp.com/search?q=artist") == .missingPlaceholder)
    }

    @Test("A template with two %s is reported as having several placeholders")
    func templateWithTwoPlaceholders() {
        #expect(verdict(for: "https://example.com?a=%s&b=%s") == .multiplePlaceholders)
    }

    @Test("A javascript: template is refused as an invalid scheme (security)")
    func javascriptSchemeRefused() {
        #expect(verdict(for: "javascript:alert(1)%s") == .invalidScheme)
    }

    @Test("The javascript: check ignores letter case")
    func javascriptSchemeRefusedInAnyCase() {
        #expect(verdict(for: "JavaScript:alert(1)%s") == .invalidScheme)
    }

    @Test("An ftp:// template is refused as an invalid scheme")
    func ftpSchemeRefused() {
        #expect(verdict(for: "ftp://example.com/search?q=%s") == .invalidScheme)
    }

    @Test("A template with an unusable host is reported as malformed")
    func bracketHostIsMalformed() {
        #expect(verdict(for: "https://[invalid]/q=%s") == .malformed)
    }
}

// MARK: - Name validation

@Suite("ExternalReleaseProvider — validate(name:)")
struct ExternalReleaseProviderNameValidationTests {

    @Test("A plain name is accepted")
    func ordinaryNameAccepted() {
        #expect(ExternalReleaseProvider.validate(name: "Bandcamp"))
    }

    @Test("Empty and whitespace-only names are refused", arguments: ["", "   "])
    func blankNameRefused(candidate: String) {
        #expect(!ExternalReleaseProvider.validate(name: candidate))
    }

    @Test("A name of exactly 50 characters is accepted")
    func fiftyCharactersAccepted() {
        #expect(ExternalReleaseProvider.validate(name: letters(50)))
    }

    @Test("A name of 51 characters is refused")
    func fiftyOneCharactersRefused() {
        #expect(!ExternalReleaseProvider.validate(name: letters(51)))
    }
}

// MARK: - URL building

@Suite("ExternalReleaseProvider — buildURL")
struct ExternalReleaseProviderBuildURLTests {

    private let searchProvider = ExternalReleaseProvider(name: "Test", urlTemplate: "https://example.com/search?q=%s")

    /// The built search link as text, or an empty string when no URL could be made.
    private func link(_ artist: String, _ album: String) -> String {
        searchProvider.buildURL(artistName: artist, albumTitle: album)?.absoluteString ?? ""
    }

    @Test("Artist and album are joined with an encoded space")
    func artistAndAlbumJoined() {
        #expect(link("Daft Punk", "Discovery") == "https://example.com/search?q=Daft%20Punk%20Discovery")
    }

    @Test("An ampersand becomes %26")
    func ampersandIsEscaped() {
        let built = link("Simon & Garfunkel", "Bridge")
        #expect(built.contains("%26"), "Expected %26 for & character")
        #expect(!built.contains("=Simon & Garfunkel"), "Raw & must not appear in query value")
    }

    @Test("An apostrophe still yields a usable URL")
    func apostropheStillBuilds() {
        let made = searchProvider.buildURL(artistName: "Guns N' Roses", albumTitle: "Appetite for Destruction")
        #expect(made != nil)
    }

    @Test("Accented letters are percent-encoded as UTF-8")
    func accentsAreEscaped() {
        let built = link("Stromaé", "Racine Carrée")
        // UTF-8 for "é" is C3 A9.
        #expect(built.contains("%C3%A9"), "Accented 'é' must be percent-encoded")
    }

    @Test("A slash becomes %2F")
    func slashIsEscaped() {
        let built = link("AC/DC", "Back in Black")
        #expect(built.contains("%2F"), "Slash must be encoded as %2F")
        #expect(!built.contains("AC/DC"), "Raw slash must not appear in query value")
    }

    @Test("Surrounding whitespace is trimmed before encoding")
    func surroundingSpacesAreTrimmed() {
        let padded = searchProvider.buildURL(artistName: "  Daft Punk  ", albumTitle: "  Discovery  ")
        let tidy = searchProvider.buildURL(artistName: "Daft Punk", albumTitle: "Discovery")
        // Padding must not change the encoded search term.
        #expect(padded?.absoluteString == tidy?.absoluteString)
    }
}
