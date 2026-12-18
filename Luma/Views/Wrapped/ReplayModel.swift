// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import OSLog
import SwiftSonic

/// Everything the Replay page shows. The selected period loads first; the
/// year-only sections (months, last year, milestones) follow.
@MainActor
@Observable
final class ReplayModel {
    struct Month: Identifiable {
        let month: Int
        let data: WrappedData
        var id: Int { month }
    }

    var period: WrappedPeriod
    private(set) var data: WrappedData?
    private(set) var months: [Month] = []
    private(set) var previousYear: WrappedData?
    private(set) var milestones: [ReplayMilestone] = []
    private(set) var playlistID: String?
    private(set) var firstYear: Int?
    private(set) var isLoading = true
    private(set) var failed = false
    var syncStatus = ""

    @ObservationIgnored private var songs: [String: DisplayableSong] = [:]
    @ObservationIgnored private var albumCovers: [String: String] = [:]
    @ObservationIgnored private var generation = 0

    init(period: WrappedPeriod) { self.period = period }

    var year: Int { period.calendarYear }

    /// The year first, then its months up to now.
    var periods: [WrappedPeriod] {
        let calendar = Calendar.current
        let now = Date()
        let last = year == calendar.component(.year, from: now) ? calendar.component(.month, from: now) : 12
        return [.year(year)] + (1...max(1, last)).map { .month(year: year, month: $0) }
    }

    var years: [Int] {
        let current = Calendar.current.component(.year, from: Date())
        return Array(stride(from: current, through: min(current, firstYear ?? current), by: -1))
    }

    func selectYear(_ newYear: Int) {
        guard newYear != year else { return }
        period = .year(newYear)
    }

    /// A full song for a ranked entry, so rows have artwork and a complete menu.
    func song(for entry: TopTrackEntry) -> DisplayableSong {
        songs[entry.trackId] ?? DisplayableSong(id: entry.trackId, title: entry.title, artist: entry.artistName,
                                                albumName: entry.albumTitle, coverArtId: entry.trackId)
    }

    func coverID(forAlbum id: String) -> String { albumCovers[id] ?? id }

    /// Loads the selected period. `quiet` keeps the current content on screen.
    func load(container: AppContainer, quiet: Bool = false) async {
        #if DEBUG
        if let fake = Self.debugData() {
            data = fake
            period = fake.period
            isLoading = false
            return
        }
        #endif
        guard let account = container.serverState.activeServer else {
            isLoading = false
            failed = true
            return
        }
        generation &+= 1
        let request = generation
        let period = period
        let serverID = account.id.uuidString
        if !quiet {
            data = nil
            months = []
            previousYear = nil
            milestones = []
            playlistID = nil
            isLoading = true
        }
        failed = false
        indexSongs(container: container, serverID: account.id)
        let result = await container.statsService.wrappedData(for: period, serverId: serverID, calendar: .current)
        guard !Task.isCancelled, request == generation, result.period == period,
              container.serverState.activeServer?.id == account.id else { return }
        data = result
        isLoading = false
        let first = await container.statsService.firstHistoryDate(for: account)
        guard !Task.isCancelled, request == generation else { return }
        firstYear = first.map { Calendar.current.component(.year, from: $0) }
        guard case .year(let year) = period else { return }

        let playlist = await container.wrappedPlaylistService.playlistId(year: year, serverId: serverID)
        let reached = await container.statsService.milestones(year: year, serverId: serverID, calendar: .current)
        guard !Task.isCancelled, request == generation else { return }
        playlistID = playlist
        milestones = reached

        var loaded: [Month] = []
        for case .month(_, let month) in periods.dropFirst() {
            let monthData = await container.statsService.wrappedData(
                for: .month(year: year, month: month), serverId: serverID, calendar: .current)
            guard !Task.isCancelled, request == generation else { return }
            if monthData.totalTracksPlayed > 0 { loaded.append(Month(month: month, data: monthData)) }
        }
        months = loaded

        let previous = await container.statsService.wrappedData(for: .year(year - 1), serverId: serverID, calendar: .current)
        guard !Task.isCancelled, request == generation else { return }
        previousYear = previous.totalTracksPlayed > 0 ? previous : nil
    }

    private func indexSongs(container: AppContainer, serverID: UUID) {
        songs = container.libraryIndexService.replaySongs(for: serverID)
        var covers: [String: String] = [:]
        for song in songs.values {
            if let album = song.albumId, let cover = song.coverArtId, covers[album] == nil { covers[album] = cover }
        }
        albumCovers = covers
    }

    #if DEBUG
    /// Developer settings can replace the report with a sample.
    private static func debugData() -> WrappedData? {
        guard UserDefaults.standard.bool(forKey: "debug.wrappedFakeDataActive"),
              let json = UserDefaults.standard.string(forKey: "debug.wrappedFakeDataJSON")?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(WrappedData.self, from: json)
    }
    #endif
}

/// Replay's wording and numbers in the app's chosen language.
@MainActor
enum ReplayFormat {
    static func text(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    static func number(_ value: Int) -> String {
        value.formatted(.number.locale(AppUILanguage.locale))
    }

    private static func date(year: Int, month: Int = 1) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: 15)) ?? Date()
    }

    static func yearName(_ year: Int) -> String {
        date(year: year).formatted(.dateTime.year().locale(AppUILanguage.locale))
    }

    static func monthName(_ month: Int, year: Int) -> String {
        date(year: year, month: month).formatted(.dateTime.month(.wide).locale(AppUILanguage.locale))
    }

    static func periodName(_ period: WrappedPeriod) -> String {
        switch period {
        case .year(let year): yearName(year)
        case .month(let year, let month): monthName(month, year: year)
        }
    }

    static func day(_ value: Date) -> String {
        value.formatted(.dateTime.month().day().locale(AppUILanguage.locale))
    }

    /// Listening time when Luma measured it, otherwise the play count (history
    /// that came from the server has no durations).
    static func amount(seconds: TimeInterval, plays: Int) -> String {
        let minutes = Int(seconds / 60)
        return minutes > 0 ? text("\(number(minutes)) minutes") : playCount(plays)
    }

    static func playCount(_ plays: Int) -> String { text("\(number(plays)) plays") }

    /// "2026 Top Songs" for a year, "Top Songs" for one month.
    static func sectionTitle(_ kind: Kind, period: WrappedPeriod) -> String {
        guard case .year(let year) = period else {
            switch kind {
            case .artists: return text("Most-Played Artists")
            case .songs: return text("Most-Played Songs")
            case .albums: return text("Most-Played Albums")
            case .genres: return text("Most-Played Genres")
            }
        }
        let name = yearName(year)
        switch kind {
        case .artists: return text("\(name) Top Artists")
        case .songs: return text("\(name) Top Songs")
        case .albums: return text("\(name) Top Albums")
        case .genres: return text("\(name) Top Genres")
        }
    }

    enum Kind { case artists, songs, albums, genres }

    static func shareSummary(_ data: WrappedData) -> String {
        var lines = [text("My \(periodName(data.period)) Replay"),
                     amount(seconds: data.totalSecondsListened, plays: data.totalTracksPlayed)]
        if !data.topArtists.isEmpty { lines.append(data.topArtists.prefix(3).map(\.name).joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }
}
