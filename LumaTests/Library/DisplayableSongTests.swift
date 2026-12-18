// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Testing
@testable import Luma

@Suite("Displayable song")
struct DisplayableSongTests {
    @Test func albumArtworkFallbackPreservesExplicitAlternateCoversAndMetadata() {
        let missing = DisplayableSong(id: "one", title: "One", albumId: "album", duration: 120, coverArtId: " ", bitRate: 1400)
        let resolved = missing.withFallbackCoverArtID(" album-cover ")
        #expect(resolved.explicitCoverArtId == "album-cover")
        #expect(resolved.id == missing.id && resolved.duration == missing.duration && resolved.bitRate == missing.bitRate)
        let alternate = DisplayableSong(id: "two", title: "Two", coverArtId: "different-cover")
        #expect(alternate.withFallbackCoverArtID("album-cover") == alternate)
        #expect(missing.withFallbackCoverArtID(" ") == missing)
    }

    @Test func missingCoverIdentifierFallsBackToTheSong() {
        let blankCover = DisplayableSong(
            id: "song-fallback",
            title: "Song",
            coverArtId: "  \n"
        )
        #expect(blankCover.explicitCoverArtId == nil)
        #expect(blankCover.effectiveCoverArtId == "song-fallback")

        let explicitCover = DisplayableSong(
            id: "song-id",
            title: "Song",
            coverArtId: " album-cover "
        )
        #expect(explicitCover.explicitCoverArtId == "album-cover")
        #expect(explicitCover.effectiveCoverArtId == "album-cover")
    }

    @Test func explicitAdvisoryFollowsTheLocale() {
        let explicit = DisplayableSong(
            id: "explicit",
            title: "Explicit Track",
            explicitStatus: "explicit"
        )
        #expect(explicit.contentAdvisoryLabel(locale: Locale(identifier: "ko_KR")) == "19")
        #expect(explicit.contentAdvisoryLabel(locale: Locale(identifier: "en_US")) == "E")

        let literalE = DisplayableSong(id: "e", title: "E Track", explicitStatus: "E")
        let clean = DisplayableSong(id: "clean", title: "Clean Track", explicitStatus: "notExplicit")
        #expect(literalE.contentAdvisoryLabel(locale: Locale(identifier: "ko_KR")) == "E")
        #expect(clean.contentAdvisoryLabel(locale: Locale(identifier: "ko_KR")) == nil)
    }
}
