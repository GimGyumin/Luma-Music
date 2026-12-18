// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

// MARK: - WrappedPeriod

/// A calendar month or a calendar year that a Replay summary covers.
nonisolated enum WrappedPeriod: Hashable, Codable, Sendable {
    case month(year: Int, month: Int), year(Int)

    /// Midnight on the first day of the period, and the unit the period lasts for.
    private var opening: (components: DateComponents, span: Calendar.Component) {
        var start = DateComponents(year: calendarYear, month: 1, day: 1, hour: 0, minute: 0, second: 0)
        guard case .month(_, let monthNumber) = self else { return (start, .year) }
        start.month = monthNumber
        return (start, .month)
    }

    /// The half-open interval `[start, end)` the period occupies in `calendar`.
    func dateRange(in calendar: Calendar) -> (start: Date, end: Date) {
        let (components, span) = opening
        if let first = calendar.date(from: components),
           let next = calendar.date(byAdding: span, value: 1, to: first) {
            return (first, next)
        }
        let now = Date()
        return (now, now)
    }

    /// "March 2026" style for a month (current calendar), the bare number for a year.
    var displayName: String {
        switch self {
        case .year:
            return String(calendarYear)
        case .month(let year, let month):
            let monthTitleFormatter = DateFormatter()
            monthTitleFormatter.dateFormat = "MMMM yyyy"
            let anchor = Calendar.current.date(from: DateComponents(year: year, month: month)) ?? Date()
            return monthTitleFormatter.string(from: anchor)
        }
    }

    /// Gregorian calendar pinned to UTC, the frame the server records plays in.
    static var serverCalendar: Calendar {
        var gregorianUTC = Calendar(identifier: .gregorian)
        gregorianUTC.timeZone = .gmt
        return gregorianUTC
    }

    static func currentMonth(calendar: Calendar = .current) -> WrappedPeriod {
        let today = Date()
        return .month(year: calendar.component(.year, from: today), month: calendar.component(.month, from: today))
    }

    static func currentYear(calendar: Calendar = .current) -> WrappedPeriod {
        .year(calendar.component(.year, from: Date()))
    }

    /// The year the period falls in.
    var calendarYear: Int {
        switch self {
        case .month(let year, _), .year(let year):
            return year
        }
    }
}

// MARK: - Entry types

/// One ranked track of a summary. `rank` is 1-based; the opening and closing tracks
/// of a period carry rank 0.
nonisolated struct TopTrackEntry: Codable, Identifiable, Sendable {
    let rank: Int, trackId: String
    let title: String
    let artistName: String
    let albumTitle: String?
    /// Listening time in seconds, followed by the number of plays.
    let totalSecondsListened: Double, playCount: Int

    var id: String { self.trackId }
}

/// One ranked album of a summary.
nonisolated struct TopAlbumEntry: Codable, Identifiable, Sendable {
    let rank: Int, albumId: String
    let title: String
    let artistName: String
    /// Listening time in seconds, number of plays and distinct tracks heard.
    let totalSecondsListened: Double, playCount: Int, uniqueTracks: Int

    var id: String { self.albumId }
}

/// One ranked artist of a summary.
nonisolated struct TopArtistEntry: Codable, Identifiable, Sendable {
    let rank: Int, artistId: String
    let name: String
    /// Listening time in seconds, number of plays and distinct tracks heard.
    let totalSecondsListened: Double, playCount: Int, uniqueTracks: Int

    var id: String { self.artistId }
}

// MARK: - WrappedData

/// Everything a Replay screen shows for one period. The optional trailing fields are only
/// filled when the summary was built from the server's play history.
nonisolated struct WrappedData: Codable, Sendable {
    // Which period and server the summary belongs to, and when it was built.
    let period: WrappedPeriod, serverId: String, generatedAt: Date

    // Headline totals.
    let totalSecondsListened: Double
    let totalTracksPlayed: Int, totalUniqueTracks: Int
    let totalUniqueArtists: Int, totalUniqueAlbums: Int

    // Rankings, best first.
    let topTracks: [TopTrackEntry], topAlbums: [TopAlbumEntry], topArtists: [TopArtistEntry]

    let dominantGenre: String?, streakDays: Int

    let firstTrackOfPeriod: TopTrackEntry?, lastTrackOfPeriod: TopTrackEntry?
    var serverSyncedAt: Date? = nil
    var dailyPlays: [Date: Int]? = nil
    var unlinkedLocalListens: Int? = nil
    /// Most-listened genres, best first (at most five).
    var topGenres: [String]? = nil
}
