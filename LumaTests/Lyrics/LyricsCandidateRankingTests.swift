// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Lyrics candidate ranking")
struct LyricsCandidateRankingTests {
    private func match(title: String = "Dreams", artist: String? = "Fleetwood Mac",
                       album: String? = "Rumours", duration: Int = 257) -> LyricsMatchInfo {
        LyricsMatchInfo(title: title, artist: artist, album: album, durationSeconds: duration)
    }

    private func candidate(title: String, artist: String = "Fleetwood Mac",
                           album: String? = "Rumours", duration: Double? = 257,
                           synced: Bool = true, lines: Int = 40) -> LyricsCandidateRanking.Candidate {
        .init(title: title, artist: artist, album: album, duration: duration,
              hasSynced: synced, syncedLineCount: lines)
    }

    @Test func queryCleanupRemovesVersionAndFeatureMarkers() {
        #expect(LyricsCandidateRanking.queryTitle("Dreams (Remastered 2011)") == "dreams")
        #expect(LyricsCandidateRanking.queryTitle("Dreams - Live") == "dreams")
        #expect(LyricsCandidateRanking.queryTitle("Dreams (feat. Stevie Nicks)") == "dreams")
        // A parenthetical that is part of the title is not a version marker.
        #expect(LyricsCandidateRanking.queryTitle("(I Can't Get No) Satisfaction")
            == "i cant get no satisfaction")
        #expect(LyricsCandidateRanking.queryArtist("Fleetwood Mac feat. Christine McVie")
            == "fleetwood mac")
    }

    @Test func versionMarkersArePreservedAndMismatchedArrangementsAreRejected() {
        let studio = LyricsCandidateRanking.VersionTraits(title: "Song")
        let live = LyricsCandidateRanking.VersionTraits(title: "Song (Live)")
        let remix = LyricsCandidateRanking.VersionTraits(title: "Song - Remix")
        #expect(!studio.arrangementChanging)
        #expect(live.live && live.arrangementChanging)
        #expect(remix.remix && remix.arrangementChanging)
        #expect(studio.penalty(against: live) == nil)
        #expect(live.penalty(against: studio) == nil)
        #expect(live.penalty(against: live) != nil)
        #expect(studio.penalty(against: LyricsCandidateRanking.VersionTraits(title: "Song (Remastered)")) != nil)
        // "Live Forever" is a title, not a live-recording marker.
        #expect(!LyricsCandidateRanking.VersionTraits(title: "Live Forever").arrangementChanging)

        let studioMatch = match(title: "Song", artist: "Artist", album: nil, duration: 240)
        let candidates = [
            candidate(title: "Song (Live)", artist: "Artist", album: nil, duration: 240),
            candidate(title: "Song", artist: "Artist", album: nil, duration: 240),
        ]
        #expect(LyricsCandidateRanking.bestIndex(candidates, match: studioMatch) == 1)
        #expect(LyricsCandidateRanking.bestIndex(
            [candidate(title: "Song (Remix)", artist: "Artist", album: nil, duration: 240)],
            match: studioMatch
        ) == nil)

        let liveMatch = match(title: "Song - Live", artist: "Artist", album: nil, duration: 240)
        #expect(LyricsCandidateRanking.bestIndex(
            [candidate(title: "Song", artist: "Artist", album: nil, duration: 240)],
            match: liveMatch
        ) == nil)
        #expect(LyricsCandidateRanking.bestIndex(candidates, match: liveMatch) == 0)

        let remasterMatch = match(title: "Song", artist: "Artist", album: nil, duration: 240)
        #expect(LyricsCandidateRanking.bestIndex(
            [candidate(title: "Song (Remastered 2011)", artist: "Artist", album: nil, duration: 240)],
            match: remasterMatch
        ) == 0)
    }

    @Test func exactRecordingBeatsLiveAndDifferentArtistCandidates() {
        let candidates = [
            candidate(title: "Dreams"),
            candidate(title: "Dreams - Live", album: "Live", duration: 320, lines: 50),
            candidate(title: "Dreams", artist: "The Cranberries", album: nil, duration: 257),
        ]
        #expect(LyricsCandidateRanking.bestIndex(candidates, match: match()) == 0)
    }

    @Test func versionWordsInsideNamesAndEditionLabelsDoNotChangeLyricTiming() {
        #expect(LyricsCandidateRanking.queryTitle("Song (Liverpool)") == "song liverpool")
        let namedRemix = LyricsCandidateRanking.VersionTraits(title: "Song (Oliver Nelson Remix)")
        #expect(namedRemix.remix && !namedRemix.live)
        let studio = match(title: "Dreams")
        #expect(LyricsCandidateRanking.bestIndex([candidate(title: "Dreams (Deluxe Edition)")], match: studio) == 0)
        #expect(LyricsCandidateRanking.bestIndex([candidate(title: "Dreams (Radio Edit)")], match: studio) == nil)
    }

    @Test func wrongTitleIsRejectedInsteadOfReturningWrongLyrics() {
        let candidates = [candidate(title: "Nightmares", duration: 257)]
        #expect(LyricsCandidateRanking.bestIndex(candidates, match: match()) == nil)
    }

    @Test func syncedEditsWithADifferentTimelineAreNotAttachedToTheAlbumVersion() {
        let album = match(title: "Song", artist: "Artist", album: nil, duration: 240)
        #expect(LyricsCandidateRanking.bestIndex([
            candidate(title: "Song (Radio Edit)", artist: "Artist", album: nil, duration: 180),
        ], match: album) == nil)
        #expect(LyricsCandidateRanking.bestIndex([
            candidate(title: "Song (Extended Edit)", artist: "Artist", album: nil, duration: 360),
        ], match: album) == nil)
        #expect(LyricsCandidateRanking.bestIndex([
            candidate(title: "Song (Remastered 2011)", artist: "Artist", album: nil, duration: 240),
        ], match: album) == 0)
    }

    @Test func durationBreaksATitleAndArtistTie() {
        let candidates = [
            candidate(title: "Dreams", album: nil, duration: 320),
            candidate(title: "Dreams", album: nil, duration: 256),
        ]
        #expect(LyricsCandidateRanking.bestIndex(candidates, match: match()) == 1)
    }

    @Test func catalogueTakesAndRerecordingsKeepTheirOwnLyrics() {
        let take = match(title: "Let It Be (Take 28)", artist: "The Beatles", album: "Let It Be (2021 Super Deluxe)")
        let album = candidate(title: "Let It Be", artist: "The Beatles", album: "Let It Be (2021 Super Deluxe)")
        #expect(LyricsCandidateRanking.bestIndex([album], match: take) == nil)
        let alternate = candidate(title: "Let It Be (Take 28)", artist: "The Beatles", album: "Let It Be (2021 Super Deluxe)")
        #expect(LyricsCandidateRanking.bestIndex([album, alternate], match: take) == 1)
        let singleMix = LyricsCandidateRanking.VersionTraits(title: "Let It Be (Single Version) [2021 Mix]")
        #expect(singleMix.penalty(against: .init(title: "Let It Be (2021 Mix)")) == nil)

        let original = candidate(title: "Love Story", artist: "Taylor Swift", album: "Fearless", duration: 235)
        let rerecording = match(title: "Love Story (Taylor’s Version)", artist: "Taylor Swift",
            album: "Fearless (Taylor's Version)", duration: 235)
        let rerecordedCandidate = candidate(title: "Love Story (Taylor's Version)", artist: "Taylor Swift",
            album: "Fearless (Taylor's Version)", duration: 235)
        #expect(LyricsCandidateRanking.queryTitle(rerecording.title) == "love story")
        #expect(LyricsCandidateRanking.bestIndex([original], match: rerecording) == nil)
        #expect(LyricsCandidateRanking.bestIndex([original, rerecordedCandidate], match: rerecording) == 1)
    }

    @Test func syncedVersionWinsWhenEverythingElseIsEqual() {
        let candidates = [
            candidate(title: "Dreams", synced: false, lines: 0),
            candidate(title: "Dreams", synced: true, lines: 40),
        ]
        #expect(LyricsCandidateRanking.bestIndex(candidates, match: match()) == 1)
    }

    @Test func catalogueRemixesRejectDifferentNamedMixes() {
        // Apple Music tracks 1654041879 and 1654041874 share the same single.
        let playback = match(title: "Anti-Hero (Kungs Remix)", artist: "Taylor Swift",
                             album: "Anti-Hero (Remixes) - Single", duration: 0)
        let wrong = candidate(title: "Anti-Hero (Roosevelt Remix)", artist: "Taylor Swift",
                              album: "Anti-Hero (Remixes) - Single", duration: nil)
        let right = candidate(title: "Anti-Hero - Kungs Remix", artist: "Taylor Swift",
                              album: "Anti-Hero (Remixes) - Single", duration: nil)
        #expect(LyricsCandidateRanking.bestIndex([wrong], match: playback) == nil)
        #expect(LyricsCandidateRanking.bestIndex([wrong, right], match: playback) == 1)
        let generic = LyricsCandidateRanking.VersionTraits(title: "Anti-Hero (Remix)")
        let named = LyricsCandidateRanking.VersionTraits(title: playback.title)
        #expect(generic.penalty(against: named) != nil)
    }

    @Test func catalogueRecordingPairsRejectOnlyTheDifferentRecording() {
        let versions = [
            ("Nirvana", "About a Girl (Live at The Paramount, 1991)",
             "About a Girl (Live At the Paramount)", "About a Girl (Live at Pine Street Theatre)"),
            ("Dee Dee Warwick", "Sweet Dreams (Alternate Take)",
             "Sweet Dreams (Alternate Take)", "Sweet Dreams"),
            ("The Beatles", "Strawberry Fields Forever (Take 1)",
             "Strawberry Fields Forever (Take 1)", "Strawberry Fields Forever (Take 7)"),
            ("Taylor Swift", "Love Story (Taylor’s Version)", "Love Story (Taylor's Version)", "Love Story"),
            ("Duran Duran", "Ordinary World (Single Version)", "Ordinary World (Single Version)", "Ordinary World"),
        ]
        for (artist, title, sameRecording, otherRecording) in versions {
            let playback = match(title: title, artist: artist, album: nil, duration: 0)
            let same = candidate(title: sameRecording, artist: artist, album: nil, duration: nil)
            let other = candidate(title: otherRecording, artist: artist, album: nil, duration: nil)
            #expect(LyricsCandidateRanking.bestIndex([other], match: playback) == nil, "\(otherRecording)")
            #expect(LyricsCandidateRanking.bestIndex([other, same], match: playback) == 1, "\(title)")
        }
        #expect(LyricsCandidateRanking.queryTitle("Sweet Dreams (Alternate Take)") == "sweet dreams")
    }

    @Test func diacriticsDoNotChangeTheMatch() {
        let candidates = [candidate(title: "Beyonce", artist: "Beyonce", album: nil, duration: 240)]
        #expect(LyricsCandidateRanking.bestIndex(
            candidates, match: match(title: "Beyoncé", artist: "Beyoncé", album: nil, duration: 240)
        ) == 0)
    }

    @Test func noArtistStillRequiresATitleMatch() {
        let candidates = [candidate(title: "Dreams", artist: "Unknown")]
        #expect(LyricsCandidateRanking.bestIndex(
            candidates, match: match(artist: nil)
        ) == 0)
        #expect(LyricsCandidateRanking.bestIndex(
            [candidate(title: "Nightmares")], match: match(artist: nil)
        ) == nil)
    }
}
