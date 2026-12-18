// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
@testable import Luma

// MARK: - Fixtures

/// Gregorian calendar fixed to UTC, so period boundaries never follow the host's zone.
private let utcCalendar: Calendar = {
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = TimeZone(identifier: "UTC")!
    return gregorian
}()

/// A wall-clock instant expressed in UTC (seconds always zero).
private func instant(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
    let parts = DateComponents(timeZone: TimeZone(identifier: "UTC")!, year: year, month: month, day: day,
                               hour: hour, minute: minute, second: 0)
    return Calendar(identifier: .gregorian).date(from: parts)!
}

/// Moves `date` by `amount` units using the device calendar.
private func shift(_ date: Date, _ unit: Calendar.Component, by amount: Int) -> Date {
    Calendar.current.date(byAdding: unit, value: amount, to: date)!
}

private func freshStats() throws -> StatsService {
    try StatsService(modelContainer: ModelContainer.luma(inMemory: true))
}

/// One completed listen. When `length` is omitted the track is ten seconds longer
/// than what was heard, so no duration cap kicks in.
private func heardEvent(
    track: String = "t1",
    title: String = "Track 1",
    artist: String? = "a1",
    artistName: String = "Artist 1",
    album: String? = "alb1",
    albumTitle: String? = "Album 1",
    genre: String? = nil,
    at moment: Date,
    seconds heard: TimeInterval = 180,
    length: TimeInterval? = nil,
    server: String = "srv"
) -> PlaybackEventDTO {
    let fullLength = length ?? (heard + 10)
    return PlaybackEventDTO(
        trackId: track, trackTitle: title,
        albumId: album, albumTitle: albumTitle,
        artistId: artist, artistName: artistName,
        genre: genre, timestamp: moment,
        durationListened: heard, trackDuration: fullLength,
        wasCompleted: true, serverId: server
    )
}

/// Wrapped summary of March 2026 for one server, computed in UTC.
private func marchSummary(_ stats: StatsService, server: String = "srv") async -> WrappedData {
    await stats.wrappedData(for: .month(year: 2026, month: 3), serverId: server, calendar: utcCalendar)
}

/// Whether March 2026 holds any listen for the default server, in UTC.
private func marchHasListens(_ stats: StatsService) async -> Bool {
    await stats.hasEventsInPeriod(.month(year: 2026, month: 3), serverId: "srv", calendar: utcCalendar)
}

// MARK: - Suite

@Suite("WrappedAggregation")
struct WrappedAggregationTests {

    // MARK: Totals and top lists

    @Test func noListens_everyFigureIsEmpty() async throws {
        let stats = try freshStats()
        let summary = await stats.wrappedData(
            for: WrappedPeriod.month(year: 2026, month: 1), serverId: "srv", calendar: utcCalendar
        )

        #expect(summary.totalTracksPlayed == 0)
        #expect(summary.totalSecondsListened == 0)
        #expect(summary.totalUniqueTracks == 0)
        #expect(summary.totalUniqueArtists == 0)
        #expect(summary.totalUniqueAlbums == 0)
        #expect(summary.topTracks.isEmpty)
        #expect(summary.topAlbums.isEmpty)
        #expect(summary.topArtists.isEmpty)
        #expect(summary.dominantGenre == nil)
        #expect(summary.streakDays == 0)
        #expect(summary.firstTrackOfPeriod == nil)
        #expect(summary.lastTrackOfPeriod == nil)
    }

    @Test func oneListen_fillsTotalsAndEachTopList() async throws {
        let stats = try freshStats()
        await stats.recordPlayback(heardEvent(at: instant(2026, 3, 10), seconds: 240))

        let summary = await marchSummary(stats)

        #expect(summary.totalTracksPlayed == 1)
        #expect(summary.totalSecondsListened == 240)
        #expect(summary.totalUniqueTracks == 1)
        #expect(summary.topTracks.count == 1)
        let only = summary.topTracks[0]
        #expect(only.rank == 1)
        #expect(only.playCount == 1)
        #expect(only.totalSecondsListened == 240)
        #expect(summary.topAlbums.count == 1)
        #expect(summary.topArtists.count == 1)
    }

    @Test func repeatedTrack_collapsesIntoOneEntry() async throws {
        let stats = try freshStats()
        let firstDay = instant(2026, 3, 1)
        for dayOffset in 0..<3 {
            await stats.recordPlayback(heardEvent(at: shift(firstDay, .day, by: dayOffset), seconds: 100))
        }

        let summary = await marchSummary(stats)

        #expect(summary.totalTracksPlayed == 3)
        #expect(summary.totalUniqueTracks == 1)
        #expect(summary.topTracks.count == 1)
        let merged = summary.topTracks[0]
        #expect(merged.playCount == 3)
        #expect(merged.totalSecondsListened == 300)
    }

    @Test func topTracks_keepTenLongestInRankOrder() async throws {
        let stats = try freshStats()
        let firstDay = instant(2026, 3, 1)
        // Track n is heard for n × 10 s, so "t15" carries the most listening time.
        for n in 1...15 {
            await stats.recordPlayback(heardEvent(
                track: "t\(n)", title: "Track \(n)",
                at: shift(firstDay, .hour, by: n),
                seconds: TimeInterval(n * 10)
            ))
        }

        let summary = await marchSummary(stats)
        let tops = summary.topTracks

        #expect(tops.count == 10)
        #expect(tops[0].rank == 1)
        #expect(tops[0].trackId == "t15")
        // t15 down to t6 make the cut, so the tenth slot is t6.
        #expect(tops[9].rank == 10)
        #expect(tops[9].trackId == "t6")
        #expect(tops.map(\.rank) == Array(1...10))
    }

    @Test func topTracks_equalTimeFallsBackToTrackIdOrder() async throws {
        let stats = try freshStats()
        let moment = instant(2026, 3, 1)
        for id in ["tz", "ta", "tm"] {
            await stats.recordPlayback(heardEvent(track: id, title: id, at: moment, seconds: 200))
        }

        let summary = await marchSummary(stats)

        #expect(summary.topTracks.count == 3)
        #expect(summary.topTracks.map(\.trackId) == ["ta", "tm", "tz"])
    }

    // MARK: Dominant genre

    @Test func dominantGenre_isTheMostListenedGenre() async throws {
        let stats = try freshStats()
        let moment = instant(2026, 3, 1)
        await stats.recordPlayback(heardEvent(genre: "Rock", at: moment, seconds: 300))
        await stats.recordPlayback(heardEvent(track: "t2", genre: "Jazz", at: shift(moment, .hour, by: 1), seconds: 100))
        await stats.recordPlayback(heardEvent(track: "t3", genre: "Pop", at: shift(moment, .hour, by: 2), seconds: 200))

        let summary = await marchSummary(stats)
        #expect(summary.dominantGenre == "Rock")
    }

    @Test func dominantGenre_equalTimePicksAlphabeticallyFirst() async throws {
        let stats = try freshStats()
        let moment = instant(2026, 3, 1)
        await stats.recordPlayback(heardEvent(genre: "Rock", at: moment, seconds: 200))
        await stats.recordPlayback(heardEvent(track: "t2", genre: "Jazz", at: shift(moment, .hour, by: 1), seconds: 200))

        let summary = await marchSummary(stats)
        // "Jazz" sorts before "Rock".
        #expect(summary.dominantGenre == "Jazz")
    }

    @Test func dominantGenre_absentWhenNoListenHasAGenre() async throws {
        let stats = try freshStats()
        await stats.recordPlayback(heardEvent(genre: nil, at: instant(2026, 3, 1)))

        let summary = await marchSummary(stats)
        #expect(summary.dominantGenre == nil)
    }

    // MARK: First / last track

    @Test func firstAndLastTrack_followTimestampsNotInsertionOrder() async throws {
        let stats = try freshStats()
        // Recorded out of order on purpose: middle, last, then first.
        await stats.recordPlayback(heardEvent(track: "mid", title: "Mid", at: instant(2026, 3, 15, hour: 10), seconds: 100))
        await stats.recordPlayback(heardEvent(track: "last", title: "Last", at: instant(2026, 3, 28, hour: 22), seconds: 120))
        await stats.recordPlayback(heardEvent(track: "first", title: "First", at: instant(2026, 3, 1, hour: 8), seconds: 80))

        let summary = await marchSummary(stats)
        let opener = summary.firstTrackOfPeriod
        let closer = summary.lastTrackOfPeriod

        #expect(opener?.trackId == "first")
        #expect(opener?.totalSecondsListened == 80)
        #expect(closer?.trackId == "last")
        #expect(closer?.totalSecondsListened == 120)
        #expect(opener?.rank == 0)
        #expect(closer?.rank == 0)
    }

    // MARK: Scoping

    @Test func listensOutsideThePeriod_areLeftOut() async throws {
        let stats = try freshStats()
        await stats.recordPlayback(heardEvent(track: "in", at: instant(2026, 3, 15), seconds: 300))
        await stats.recordPlayback(heardEvent(track: "before", at: instant(2026, 2, 28), seconds: 999))
        await stats.recordPlayback(heardEvent(track: "after", at: instant(2026, 4, 1), seconds: 999))

        let summary = await marchSummary(stats)

        #expect(summary.totalTracksPlayed == 1)
        #expect(summary.totalSecondsListened == 300)
        #expect(summary.topTracks[0].trackId == "in")
    }

    @Test func listensFromAnotherServer_areLeftOut() async throws {
        let stats = try freshStats()
        let moment = instant(2026, 3, 10)
        await stats.recordPlayback(heardEvent(track: "t1", at: moment, seconds: 200, server: "srv-A"))
        await stats.recordPlayback(heardEvent(track: "t2", at: moment, seconds: 500, server: "srv-B"))

        let summary = await marchSummary(stats, server: "srv-A")

        #expect(summary.totalTracksPlayed == 1)
        #expect(summary.topTracks[0].trackId == "t1")
    }

    @Test func listenWithoutAlbumId_countsInTotalButNotInTopAlbums() async throws {
        let stats = try freshStats()
        let moment = instant(2026, 3, 10)
        await stats.recordPlayback(heardEvent(album: nil, albumTitle: nil, at: moment, seconds: 400))
        await stats.recordPlayback(heardEvent(
            track: "t2", album: "alb2", albumTitle: "Album 2",
            at: shift(moment, .hour, by: 1), seconds: 100
        ))

        let summary = await marchSummary(stats)

        #expect(summary.totalSecondsListened == 500)
        #expect(summary.totalTracksPlayed == 2)
        #expect(summary.topAlbums.count == 1)
        #expect(summary.topAlbums[0].albumId == "alb2")
    }

    @Test func listenWithoutArtistId_countsInTotalButNotInTopArtists() async throws {
        let stats = try freshStats()
        let moment = instant(2026, 3, 10)
        await stats.recordPlayback(heardEvent(artist: nil, at: moment, seconds: 400))
        await stats.recordPlayback(heardEvent(
            track: "t2", artist: "a2", artistName: "Artist 2",
            at: shift(moment, .hour, by: 1), seconds: 100
        ))

        let summary = await marchSummary(stats)

        #expect(summary.totalSecondsListened == 500)
        #expect(summary.totalUniqueArtists == 1)
        #expect(summary.topArtists.count == 1)
        #expect(summary.topArtists[0].artistId == "a2")
    }

    // MARK: hasEventsInPeriod

    @Test func hasEvents_isFalseForAnEmptyStore() async throws {
        let stats = try freshStats()
        let found = await marchHasListens(stats)
        #expect(found == false)
    }

    @Test func hasEvents_isTrueWhenAListenFallsInside() async throws {
        let stats = try freshStats()
        await stats.recordPlayback(heardEvent(at: instant(2026, 3, 15)))
        let found = await marchHasListens(stats)
        #expect(found == true)
    }

    @Test func hasEvents_isFalseWhenTheOnlyListenIsEarlier() async throws {
        let stats = try freshStats()
        await stats.recordPlayback(heardEvent(at: instant(2026, 2, 15)))
        let found = await marchHasListens(stats)
        #expect(found == false)
    }

    // MARK: Listening-time cap (paused time must not inflate totals)

    @Test func overlongListen_isClampedToTrackLength() async throws {
        let stats = try freshStats()
        // A 3-minute song whose measured time grew to an hour because playback sat paused.
        await stats.recordPlayback(heardEvent(at: instant(2026, 3, 10), seconds: 3600, length: 180))

        let summary = await marchSummary(stats)
        #expect(summary.totalSecondsListened == 180)
        #expect(summary.topTracks[0].totalSecondsListened == 180)
        #expect(summary.topArtists[0].totalSecondsListened == 180)
    }

    @Test func unknownTrackLength_clampsToTenMinutes() async throws {
        let stats = try freshStats()
        // A zero length means the duration metadata was missing when the listen was saved.
        await stats.recordPlayback(heardEvent(at: instant(2026, 3, 10), seconds: 900, length: 0))

        let summary = await marchSummary(stats)
        #expect(summary.totalSecondsListened == 600)
    }

    @Test func listenShorterThanTrack_isKeptAsIs() async throws {
        let stats = try freshStats()
        await stats.recordPlayback(heardEvent(at: instant(2026, 3, 10), seconds: 150, length: 180))

        let summary = await marchSummary(stats)
        #expect(summary.totalSecondsListened == 150)
    }

    @Test func clampIsAppliedToEachListenSeparately() async throws {
        let stats = try freshStats()
        let firstDay = instant(2026, 3, 1)
        for dayOffset in 0..<3 {
            await stats.recordPlayback(heardEvent(at: shift(firstDay, .day, by: dayOffset), seconds: 600, length: 180))
        }

        let summary = await marchSummary(stats)
        // Three listens of 180 s each once clamped.
        #expect(summary.totalSecondsListened == 540)
        #expect(summary.topTracks[0].totalSecondsListened == 540)
        #expect(summary.topArtists[0].totalSecondsListened == 540)
    }
}
