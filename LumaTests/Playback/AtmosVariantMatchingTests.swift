// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import Testing
@testable import Luma

/// Phase 11: stereo and Dolby Atmos files of one recording become one logical
/// song; different versions stay separate.
@Suite("Atmos variant matching")
struct AtmosVariantMatchingTests {
    private func song(_ id: String, title: String, artist: String = "Michael Jackson",
                      album: String = "Bad", albumID: String = "a", duration: Double = 247,
                      atmos: Bool = false, isrc: String? = nil, mbid: String? = nil,
                      track: Int = 1) -> DisplayableSong {
        DisplayableSong(id: id, title: title, artist: artist, albumId: albumID,
                        albumName: atmos ? album + " (Dolby Atmos)" : album, artistId: artist,
                        duration: duration, trackNumber: track, audioFormat: atmos ? "M4A" : "FLAC",
                        contentType: atmos ? "audio/mp4" : "audio/flac", channelCount: 2,
                        comment: atmos ? "Dolby Atmos" : nil, isrc: isrc, musicBrainzRecordingID: mbid)
    }

    private typealias C = AtmosVariantCatalogue.VariantMatchConfidence

    @Test(arguments: [
        "Bad (Dolby Atmos Mix)", "Bad [Atmos]", "Bad - Dolby Atmos", "Bad (2023 Dolby Atmos Mix)",
        "Bad (Spatial Audio)", "Bad (Dolby Atmos Mix) [2012 Remaster]",
    ])
    func deliveryLabelsAreRemovedAnywhere(_ title: String) {
        let expected = title.contains("Remaster") ? "Bad [2012 Remaster]" : "Bad"
        #expect(AtmosVariantCatalogue.trackTitle(title) == expected)
    }

    @Test(arguments: ["Bad (Live)", "Bad (Remix)", "Bad - Radio Edit", "Bad (Acoustic)", "Bad (Instrumental)"])
    func recordingLabelsAreKept(_ title: String) {
        #expect(AtmosVariantCatalogue.trackTitle(title) == title)
    }

    @Test func albumEditionSpellingsPair() {
        for name in ["Bad (Dolby Atmos)", "Bad [Dolby Atmos]", "Bad - Dolby Atmos", "Bad (Dolby Atmos Edition)",
                     "Bad (Spatial Audio)"] {
            #expect(AtmosAlbumPolicy.baseName(name) == "Bad")
        }
        #expect(AtmosAlbumPolicy.baseName("Bad (Deluxe)") == "Bad (Deluxe)")
    }

    @Test func featuredCreditNeedsCorroboration() {
        let stereo = song("s", title: "Song", artist: "A feat. B")
        let atmos = song("x", title: "Song (Dolby Atmos)", artist: "A", albumID: "b", atmos: true)
        #expect(AtmosVariantCatalogue.confidence(stereo, atmos) == .uncertain)
        let withISRC = song("x2", title: "Song", artist: "A", albumID: "b", atmos: true, isrc: "USAAA1234567")
        let stereoISRC = song("s2", title: "Song", artist: "A feat. B", isrc: "US-AAA-12-34567")
        #expect(AtmosVariantCatalogue.confidence(stereoISRC, withISRC) == .certain)
    }

    @Test func lengthMustBeCloseEvenWithASharedRecordingID() {
        let stereo = song("s", title: "Bad", duration: 247)
        let close = song("c", title: "Bad", albumID: "b", duration: 251, atmos: true)
        let longer = song("x", title: "Bad", albumID: "b", duration: 290, atmos: true)
        #expect(AtmosVariantCatalogue.confidence(stereo, close) == .high)
        #expect(AtmosVariantCatalogue.confidence(stereo, longer) == .differentVersion)
        let mb = "11111111-2222-3333-4444-555555555555"
        let stereoMB = song("s2", title: "Bad", duration: 247, mbid: mb)
        let longerMB = song("x2", title: "Bad", albumID: "b", duration: 290, atmos: true, mbid: mb)
        #expect(AtmosVariantCatalogue.confidence(stereoMB, longerMB) == .differentVersion)
    }

    @Test func liveReleaseStaysSeparateWithoutRecordingIdentity() {
        let stereo = song("s", title: "Bad", album: "Bad")
        let live = song("x", title: "Bad", album: "Live at Wembley", albumID: "w", atmos: true)
        #expect(!AtmosVariantCatalogue.compatible(stereo, live))
    }

    @Test func searchResultsFoldMatchedVariants() {
        let stereo = song("s", title: "Bad")
        let atmos = song("x", title: "Bad (Dolby Atmos)", albumID: "b", atmos: true)
        let other = song("o", title: "Smooth Criminal", track: 2)
        #expect(AtmosVariantCatalogue.presentedSongs([stereo, atmos, other]).map(\.id) == ["s", "o"])
    }
}
