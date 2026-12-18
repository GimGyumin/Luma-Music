// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Playlist intent and curation")
struct PlaylistCuratorTests {
    private func song(_ id: String, title: String? = nil, artist: String, album: String? = nil,
                      genre: String? = nil, year: Int? = nil, plays: Int = 0, favorite: Bool = false,
                      explicit: Bool = false) -> PlaylistCandidate {
        PlaylistCandidate(id: id, title: title ?? "Song \(id)", artist: artist, album: album ?? "\(artist) LP",
                          albumID: album ?? "\(artist)-lp", genre: genre, year: year, duration: 200,
                          playCount: plays, isFavorite: favorite, isExplicit: explicit)
    }

    @Test func parsesGenreEraExclusionAndLength() {
        let intent = PlaylistIntentParser.parse("90s hip hop for a 1 hour drive, no Drake",
                                                knownArtists: ["Drake", "Nas"],
                                                now: Date(timeIntervalSince1970: 1_790_000_000))
        #expect(intent.genres.contains("hip hop"))
        #expect(intent.yearRange == 1990...1999)
        #expect(intent.moods.contains(.drive))
        #expect(intent.excludeArtists.map { $0.lowercased() } == ["drake"])
        #expect(intent.targetDuration != nil || intent.targetCount != PlaylistIntent.defaultTrackCount)
    }

    @Test func parsesKoreanMoodAndFamiliarity() {
        let intent = PlaylistIntentParser.parse("비 오는 날 듣기 좋은 잔잔한 발라드, 자주 듣는 곡 위주로")
        #expect(intent.genres.contains("ballad"))
        #expect(intent.moods.contains(.sad) || intent.moods.contains(.chill))
        #expect(intent.familiarity == .familiar)
    }

    @Test func hardExclusionsRemoveSongs() {
        var intent = PlaylistIntent()
        intent.excludeArtists = ["Drake"]
        intent.excludeExplicit = true
        #expect(PlaylistCurator.score(song("1", artist: "Drake"), intent: intent) == nil)
        #expect(PlaylistCurator.score(song("2", artist: "Nas", explicit: true), intent: intent) == nil)
        #expect(PlaylistCurator.score(song("3", artist: "Nas"), intent: intent) != nil)
    }

    @Test func genreAndEraMatchesRankFirst() {
        var intent = PlaylistIntent()
        intent.genres = ["jazz"]
        intent.yearRange = 1955...1965
        let ranked = PlaylistCurator.rank([
            song("pop", artist: "A", genre: "Pop", year: 2020),
            song("jazz-old", artist: "B", genre: "Jazz", year: 1959),
            song("jazz-new", artist: "C", genre: "Jazz", year: 2015),
        ], intent: intent).map(\.0.id)
        #expect(ranked.first == "jazz-old")
        #expect(ranked.last == "pop")
    }

    @Test func familiarAndDiscoveryUseListeningHistory() {
        let played = song("played", artist: "A", plays: 80, favorite: true)
        let fresh = song("fresh", artist: "B", plays: 0)
        var familiar = PlaylistIntent()
        familiar.familiarity = .familiar
        var discovery = PlaylistIntent()
        discovery.familiarity = .discovery
        #expect(PlaylistCurator.rank([fresh, played], intent: familiar).first?.0.id == "played")
        #expect(PlaylistCurator.rank([played, fresh], intent: discovery).first?.0.id == "fresh")
    }

    @Test func selectionCapsArtistsAlbumsAndEditions() {
        var intent = PlaylistIntent()
        intent.targetCount = 6
        var ranked: [PlaylistCandidate] = (0..<6).map { song("a\($0)", artist: "Solo", album: "Album \($0 % 2)") }
        ranked.append(song("dup", title: "Song a0 (Remastered 2011)", artist: "Solo", album: "Deluxe"))
        ranked += (0..<6).map { song("o\($0)", artist: "Other \($0)") }
        let chosen = PlaylistCurator.select(ranked: ranked, intent: intent)
        #expect(chosen.count == 6)
        #expect(chosen.filter { $0.artist == "Solo" }.count <= PlaylistCurator.maxPerArtist)
        #expect(!chosen.contains { $0.id == "dup" })
        let albums = Dictionary(grouping: chosen.compactMap(\.albumID), by: { $0 })
        #expect(albums.values.allSatisfy { $0.count <= PlaylistCurator.maxPerAlbum })
    }

    @Test func narrowLibraryRelaxesCapsInsteadOfReturningFewSongs() {
        var intent = PlaylistIntent()
        intent.targetCount = 5
        let ranked = (0..<5).map { song("s\($0)", artist: "Only Artist", album: "Album \($0)") }
        #expect(PlaylistCurator.select(ranked: ranked, intent: intent).count == 5)
    }

    @Test func modelPicksLeadTheSelection() {
        var intent = PlaylistIntent()
        intent.targetCount = 3
        let ranked = (0..<5).map { song("r\($0)", artist: "Artist \($0)") }
        let chosen = PlaylistCurator.select(preferred: [ranked[4]], ranked: ranked, intent: intent)
        #expect(chosen.first?.id == "r4")
        #expect(chosen.count == 3)
    }

    @Test func sequencingFollowsArcAndSpacesArtists() {
        var rising = PlaylistIntent()
        rising.arc = .rising
        let songs = [song("metal", artist: "M", genre: "Metal"), song("ambient", artist: "A", genre: "Ambient"),
                     song("pop", artist: "P", genre: "Pop")]
        #expect(PlaylistCurator.sequence(songs, intent: rising).map(\.id) == ["ambient", "pop", "metal"])

        let clustered = [song("1", artist: "X"), song("2", artist: "X"), song("3", artist: "Y"), song("4", artist: "Z")]
        let spread = PlaylistCurator.spreadArtists(clustered)
        for index in 1..<spread.count {
            #expect(spread[index].artistKey != spread[index - 1].artistKey)
        }
    }

    @Test func baseTitleRemovesEditionSuffixes() {
        #expect(PlaylistCurator.baseTitle("Yesterday (Remastered 2009)") == "Yesterday")
        #expect(PlaylistCurator.baseTitle("Song - Live") == "Song")
        #expect(PlaylistCurator.baseTitle("Plain Title") == "Plain Title")
    }
}
