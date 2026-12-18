// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
@testable import Luma

@Suite("MusicBrainz match policy")
struct MusicBrainzMatchPolicyTests {

    private func candidate(
        _ title: String?,
        artist: String? = nil,
        hasISRC: Bool = true,
        score: Int? = 100
    ) -> MusicBrainzMatchPolicy.Candidate {
        MusicBrainzMatchPolicy.Candidate(
            title: title,
            artistNames: artist.map { [$0] } ?? [],
            hasISRC: hasISRC,
            searchScore: score
        )
    }

    @Test func anExactTitleWithTheArtistIsAccepted() {
        #expect(MusicBrainzMatchPolicy.accepts(candidate("Midnight Rain", artist: "Taylor Swift"),
                                               title: "Midnight Rain", artist: "Taylor Swift"))
    }

    @Test func aLowRelevanceHitIsRejectedEvenWithAnExactTitle() {
        // MusicBrainz returns partial-word hits with a low score; the title alone must not carry it.
        #expect(!MusicBrainzMatchPolicy.accepts(candidate("Midnight Rain", artist: "Taylor Swift", score: 60),
                                                title: "Midnight Rain", artist: "Taylor Swift"))
    }

    @Test func aCoverFromAnotherArtistIsRejectedWhenTheArtistIsKnown() {
        // "Midnight Rain" exists as many songs; an ISRC and an exact title are not enough when the
        // credited artist disagrees.
        let cover = MusicBrainzMatchPolicy.Candidate(title: "Midnight Rain", artistNames: ["Someone Else"],
                                                     hasISRC: true, searchScore: 100)
        #expect(!MusicBrainzMatchPolicy.accepts(cover, title: "Midnight Rain", artist: "Taylor Swift"))
        #expect(MusicBrainzMatchPolicy.accepts(cover, title: "Midnight Rain", artist: nil))
    }

    @Test func isrcValuesMustMatchIso3901() {
        #expect(MusicBrainzMatchPolicy.isValidISRC("USUM71703861"))
        #expect(MusicBrainzMatchPolicy.isValidISRC("usum71703861"))
        #expect(!MusicBrainzMatchPolicy.isValidISRC("USUM7170386"))
        #expect(!MusicBrainzMatchPolicy.isValidISRC("USUM717038611"))
        #expect(!MusicBrainzMatchPolicy.isValidISRC("1SUM71703861"))
        #expect(!MusicBrainzMatchPolicy.isValidISRC("USUM7170386X"))
        #expect(!MusicBrainzMatchPolicy.isValidISRC(""))
    }

    @Test func recordingIdentifiersMustBeUuids() {
        #expect(MusicBrainzMatchPolicy.isValidMBID("1f3a9f4b-8d3e-4a2e-9f61-6c1b0d5b8a11"))
        #expect(!MusicBrainzMatchPolicy.isValidMBID("1f3a9f4b8d3e4a2e9f616c1b0d5b8a11"))
        #expect(!MusicBrainzMatchPolicy.isValidMBID("../artist"))
        #expect(!MusicBrainzMatchPolicy.isValidMBID("1f3a9f4b-8d3e-4a2e-9f61-6c1b0d5b8a1z"))
    }
}
