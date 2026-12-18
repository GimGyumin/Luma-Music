// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
@testable import Luma

// MARK: - Fixtures

private let utcZone = TimeZone(identifier: "UTC")!
private let parisZone = TimeZone(identifier: "Europe/Paris")!

/// A Gregorian calendar whose days are cut in `zone`.
private func gregorian(in zone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar
}

/// The instant at which the wall clock in `zone` shows the given date and time (seconds zero).
private func wallClock(
    _ zone: TimeZone,
    _ year: Int, _ month: Int, _ day: Int,
    hour: Int = 12, minute: Int = 0
) -> Date {
    let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: 0)
    return gregorian(in: zone).date(from: parts)!
}

/// Midnight UTC at the start of the given day, built with an explicit zone on the components.
private func utcMidnight(_ year: Int, _ month: Int, _ day: Int, using calendar: Calendar) -> Date {
    let parts = DateComponents(timeZone: utcZone, year: year, month: month, day: day,
                               hour: 0, minute: 0, second: 0)
    return calendar.date(from: parts)!
}

private func emptyStats() throws -> StatsService {
    try StatsService(modelContainer: ModelContainer.luma(inMemory: true))
}

/// Records one listen of a 200 s track on the default server.
private func logListen(_ stats: StatsService, _ trackId: String, at moment: Date) async {
    await stats.recordPlayback(PlaybackEventDTO(
        trackId: trackId, trackTitle: "Track",
        albumId: nil, albumTitle: nil,
        artistId: nil, artistName: "Artist",
        genre: nil, timestamp: moment,
        durationListened: 180, trackDuration: 200,
        wasCompleted: true, serverId: "srv"
    ))
}

/// Streak length reported for `period` on the default server (UTC days unless told otherwise).
private func streak(
    _ stats: StatsService,
    over period: WrappedPeriod,
    calendar: Calendar? = nil
) async -> Int {
    let dayCutter = calendar ?? gregorian(in: utcZone)
    let summary = await stats.wrappedData(for: period, serverId: "srv", calendar: dayCutter)
    return summary.streakDays
}

// MARK: - Suite

/// Every streak test looks at a period that is already over, so the streak is
/// anchored on the period's last day rather than on today's date.
@Suite("WrappedStreak")
struct WrappedStreakTests {

    @Test func fiveDaysEndingOnLastDay_giveStreakOfFive() async throws {
        let stats = try emptyStats()
        // January 2025 ends on the 31st; listen on each of its final five days.
        for day in 27...31 {
            await logListen(stats, "t\(day)", at: wallClock(utcZone, 2025, 1, day))
        }
        let days = await streak(stats, over: .month(year: 2025, month: 1))
        #expect(days == 5)
    }

    @Test func missingSecondToLastDay_cutsStreakToOne() async throws {
        let stats = try emptyStats()
        // The 31st and the 29th have listens; the 30th breaks the run.
        await logListen(stats, "t31", at: wallClock(utcZone, 2025, 1, 31))
        await logListen(stats, "t29", at: wallClock(utcZone, 2025, 1, 29))

        let days = await streak(stats, over: .month(year: 2025, month: 1))
        // Counting back from the 31st stops at the empty 30th.
        #expect(days == 1)
    }

    @Test func silentLastDay_meansNoStreak() async throws {
        let stats = try emptyStats()
        // Listens on the 28th and 29th only; the 31st itself is empty.
        await logListen(stats, "t28", at: wallClock(utcZone, 2025, 1, 28))
        await logListen(stats, "t29", at: wallClock(utcZone, 2025, 1, 29))

        let days = await streak(stats, over: .month(year: 2025, month: 1))
        #expect(days == 0)
    }

    /// 23:30 UTC on 31 January is already 00:30 on 1 February in Paris, so the
    /// calendar passed in decides which month the listen belongs to.
    @Test func calendarZone_decidesWhichDayAListenFallsOn() async throws {
        let stats = try emptyStats()
        await logListen(stats, "late", at: wallClock(utcZone, 2025, 1, 31, hour: 23, minute: 30))

        // In UTC it lands on 31 January, the last day of the month.
        let utcDays = await streak(stats, over: .month(year: 2025, month: 1), calendar: gregorian(in: utcZone))
        #expect(utcDays == 1)

        // In Paris it lands on 1 February, outside January altogether.
        let parisDays = await streak(stats, over: .month(year: 2025, month: 1), calendar: gregorian(in: parisZone))
        #expect(parisDays == 0)
    }

    @Test func yearPeriod_countsFinalThreeDaysOfDecember() async throws {
        let stats = try emptyStats()
        for day in 29...31 {
            await logListen(stats, "d\(day)", at: wallClock(utcZone, 2025, 12, day))
        }
        let days = await streak(stats, over: .year(2025))
        #expect(days == 3)
    }

    @Test func severalListensOnOneDay_countOnce() async throws {
        let stats = try emptyStats()
        // Three listens on the 31st and two on the 30th still make a two-day run.
        let listens: [(day: Int, hours: [Int])] = [(31, [9, 14, 20]), (30, [10, 18])]
        for entry in listens {
            for hour in entry.hours {
                await logListen(stats, "jan\(entry.day)h\(hour)", at: wallClock(utcZone, 2025, 1, entry.day, hour: hour))
            }
        }
        let days = await streak(stats, over: .month(year: 2025, month: 1))
        #expect(days == 2)
    }

    // MARK: WrappedPeriod

    @Test func monthRange_spansFirstOfMonthToFirstOfNext() {
        let calendar = gregorian(in: utcZone)
        let bounds = WrappedPeriod.month(year: 2026, month: 3).dateRange(in: calendar)

        #expect(bounds.start == utcMidnight(2026, 3, 1, using: calendar))
        #expect(bounds.end == utcMidnight(2026, 4, 1, using: calendar))
    }

    @Test func yearRange_spansNewYearToNextNewYear() {
        let calendar = gregorian(in: utcZone)
        let bounds = WrappedPeriod.year(2025).dateRange(in: calendar)

        #expect(bounds.start == utcMidnight(2025, 1, 1, using: calendar))
        #expect(bounds.end == utcMidnight(2026, 1, 1, using: calendar))
    }

    @Test func monthDisplayName_mentionsTheYear() {
        // The month name depends on the device locale, so only the year is checked.
        let label = WrappedPeriod.month(year: 2026, month: 11).displayName
        #expect(label.contains("2026"))
    }

    @Test func yearDisplayName_isJustTheYear() {
        let label = WrappedPeriod.year(2025).displayName
        #expect(label == "2025")
    }
}
