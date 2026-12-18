// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

// MARK: - YearMonth

/// A calendar month, used to remember when the Wrapped playlist was last refreshed.
/// Ordered chronologically, so "already done this month" is a plain comparison.
nonisolated struct YearMonth: Comparable, Hashable, Sendable, CustomStringConvertible {
    let year: Int
    let month: Int

    /// The persisted `yyyy-MM` form, e.g. `2026-04`.
    var description: String { String(format: "%04d-%02d", year, month) }

    init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    /// Reads the persisted `yyyy-MM` form back. Anything else, including a month
    /// outside 1...12, yields `nil`.
    init?(string: String) {
        let fields = string.split(separator: "-").map { Int($0) }
        guard fields.count == 2,
              let parsedYear = fields[0],
              let parsedMonth = fields[1],
              (1...12).contains(parsedMonth) else { return nil }
        self.init(year: parsedYear, month: parsedMonth)
    }

    static func < (lhs: YearMonth, rhs: YearMonth) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

// MARK: - WrappedPreferences

/// Per-server bookkeeping of the Wrapped playlist sync, kept in UserDefaults under
/// `luma.wrapped.*` keys that end with the server id.
/// Safe to use from any thread: UserDefaults reads and writes are thread-safe.
nonisolated struct WrappedPreferences: Sendable {
    private static let keyPrefix = "luma.wrapped."

    private nonisolated(unsafe) let defaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        defaults = userDefaults
    }

    /// `luma.wrapped.<setting>.<scope>`
    private static func key(_ setting: String, scope: String) -> String {
        keyPrefix + setting + "." + scope
    }

    private static func monthKey(for serverId: String) -> String {
        key("lastUpdatedMonth", scope: serverId)
    }

    private static func playlistKey(for year: Int, serverId: String) -> String {
        key("playlistId", scope: "\(year).\(serverId)")
    }

    private static func yearKey(for serverId: String) -> String {
        key("lastYear", scope: serverId)
    }

    // MARK: - Month of the last successful sync

    func lastUpdatedMonth(serverId: String) -> YearMonth? {
        defaults.string(forKey: Self.monthKey(for: serverId)).flatMap { YearMonth(string: $0) }
    }

    func setLastUpdatedMonth(_ ym: YearMonth, serverId: String) {
        defaults.set(ym.description, forKey: Self.monthKey(for: serverId))
    }

    func clearLastUpdatedMonth(serverId: String) {
        defaults.removeObject(forKey: Self.monthKey(for: serverId))
    }

    // MARK: - Server playlist id per year

    func playlistId(year: Int, serverId: String) -> String? {
        defaults.string(forKey: Self.playlistKey(for: year, serverId: serverId))
    }

    func setPlaylistId(_ id: String, year: Int, serverId: String) {
        defaults.set(id, forKey: Self.playlistKey(for: year, serverId: serverId))
    }

    // MARK: - Year the sync last ran for

    /// `nil` until a year has been recorded (UserDefaults reports a missing integer as 0).
    func lastWrappedYear(serverId: String) -> Int? {
        let stored = defaults.integer(forKey: Self.yearKey(for: serverId))
        return stored != 0 ? stored : nil
    }

    func setLastWrappedYear(_ year: Int, serverId: String) {
        defaults.set(year, forKey: Self.yearKey(for: serverId))
    }
}
