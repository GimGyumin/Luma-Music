// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
@testable import Luma

// MARK: - Fixtures

private let rolloverCalendar: Calendar = {
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = TimeZone(identifier: "UTC")!
    return gregorian
}()

/// Midday UTC on the given date.
private func midday(_ year: Int, _ month: Int, _ day: Int) -> Date {
    let parts = DateComponents(timeZone: TimeZone(identifier: "UTC")!, year: year, month: month, day: day, hour: 12)
    return Calendar(identifier: .gregorian).date(from: parts)!
}

/// Preferences backed by a defaults suite nobody else touches.
private func isolatedPreferences() -> WrappedPreferences {
    let suite = UserDefaults(suiteName: UUID().uuidString)!
    return WrappedPreferences(userDefaults: suite)
}

/// Bundles the playlist service with the fake client, stats store and preferences it uses.
private struct RolloverRig {
    let client: MockPlaylistSyncClient
    let prefs: WrappedPreferences
    let stats: StatsService
    let service: WrappedPlaylistService

    init() throws {
        let fake = MockPlaylistSyncClient()
        let settings = isolatedPreferences()
        let store = try StatsService(modelContainer: ModelContainer.luma(inMemory: true))
        client = fake
        prefs = settings
        stats = store
        service = WrappedPlaylistService(clientFactory: { fake }, statsService: store, preferences: settings)
    }

    func addListen(_ trackId: String, at moment: Date, server: String = "srv") async {
        await stats.recordPlayback(PlaybackEventDTO(
            trackId: trackId, trackTitle: "Track \(trackId)",
            albumId: nil, albumTitle: nil,
            artistId: nil, artistName: "Artist",
            genre: nil, timestamp: moment,
            durationListened: 200, trackDuration: 210,
            wasCompleted: true, serverId: server
        ))
    }

    func rollOver(now: Date) async {
        await service.handleYearTransitionIfNeeded(serverId: "srv", calendar: rolloverCalendar, currentDate: now)
    }

    func syncYear(now: Date) async -> SyncResult {
        await service.runYearlyPlaylistSyncIfNeeded(serverId: "srv", calendar: rolloverCalendar, currentDate: now)
    }
}

// MARK: - Year Transition Suite

@Suite("WrappedPlaylistService Year Transition")
struct WrappedYearTransitionTests {

    @Test func noRecordedYear_adoptsCurrentYearAndDropsMonthMarker() async throws {
        let rig = try RolloverRig()
        // A leftover month marker that the transition is expected to wipe.
        rig.prefs.setLastUpdatedMonth(YearMonth(year: 2026, month: 3), serverId: "srv")
        #expect(rig.prefs.lastWrappedYear(serverId: "srv") == nil)

        await rig.rollOver(now: midday(2026, 5, 4))

        #expect(rig.prefs.lastWrappedYear(serverId: "srv") == 2026)
        #expect(rig.prefs.lastUpdatedMonth(serverId: "srv") == nil)
    }

    @Test func olderRecordedYear_advancesAndDropsMonthMarker() async throws {
        let rig = try RolloverRig()
        rig.prefs.setLastWrappedYear(2025, serverId: "srv")
        rig.prefs.setLastUpdatedMonth(YearMonth(year: 2025, month: 11), serverId: "srv")

        await rig.rollOver(now: midday(2026, 1, 10))

        #expect(rig.prefs.lastWrappedYear(serverId: "srv") == 2026)
        #expect(rig.prefs.lastUpdatedMonth(serverId: "srv") == nil)
    }

    @Test func sameRecordedYear_leavesEverythingAlone() async throws {
        let rig = try RolloverRig()
        rig.prefs.setLastWrappedYear(2026, serverId: "srv")
        rig.prefs.setLastUpdatedMonth(YearMonth(year: 2026, month: 4), serverId: "srv")

        await rig.rollOver(now: midday(2026, 6, 1))

        #expect(rig.prefs.lastWrappedYear(serverId: "srv") == 2026)
        // Nothing to transition, so the month marker survives.
        #expect(rig.prefs.lastUpdatedMonth(serverId: "srv") == YearMonth(year: 2026, month: 4))
    }

    /// December listens belong to "Luma Wrapped 2025"; once the year rolls over,
    /// January listens go to a new "Luma Wrapped 2026" playlist.
    @Test func newYear_startsASeparatePlaylist() async throws {
        let rig = try RolloverRig()
        await rig.addListen("dec-t", at: midday(2025, 12, 15))
        await rig.addListen("jan-t", at: midday(2026, 1, 15))

        // Mid-December run: builds the 2025 playlist from the December listen.
        let decemberOutcome = await rig.syncYear(now: midday(2025, 12, 15))
        #expect(decemberOutcome == .updated(tracksCount: 1))
        let playlist2025 = rig.prefs.playlistId(year: 2025, serverId: "srv")
        #expect(playlist2025 != nil)

        // New Year's Day: the year marker moves on and the month marker is cleared.
        await rig.rollOver(now: midday(2026, 1, 1))
        #expect(rig.prefs.lastWrappedYear(serverId: "srv") == 2026)
        #expect(rig.prefs.lastUpdatedMonth(serverId: "srv") == nil)

        // Mid-January run: builds the 2026 playlist from the January listen.
        let januaryOutcome = await rig.syncYear(now: midday(2026, 1, 15))
        #expect(januaryOutcome == .updated(tracksCount: 1))
        let playlist2026 = rig.prefs.playlistId(year: 2026, serverId: "srv")
        #expect(playlist2026 != nil)
        #expect(playlist2026 != playlist2025)

        let history = await rig.client.createPlaylistCalls
        // create 2025, replace 2025, create 2026, replace 2026
        #expect(history.count == 4)

        let creations = history.filter { $0.playlistId == nil }
        let createdNames = creations.map { $0.name }
        #expect(creations.count == 2)
        #expect(createdNames == ["Luma Wrapped 2025", "Luma Wrapped 2026"])

        // Each replacement holds only its own year's single track.
        let replacements = history.filter { $0.playlistId != nil }
        #expect(replacements.count == 2)
        let replacedContents = replacements.map { $0.songIds }
        #expect(replacedContents == [["dec-t"], ["jan-t"]])
    }
}

// MARK: - WrappedPreferences Suite

@Suite("WrappedPreferences")
struct WrappedPreferencesTests {

    @Test func lastUpdatedMonth_isStoredAndReadBack() {
        let store = isolatedPreferences()
        let april = YearMonth(year: 2026, month: 4)

        #expect(store.lastUpdatedMonth(serverId: "srv") == nil)
        store.setLastUpdatedMonth(april, serverId: "srv")
        #expect(store.lastUpdatedMonth(serverId: "srv") == april)
    }

    @Test func playlistId_isStoredAndReadBack() {
        let store = isolatedPreferences()

        #expect(store.playlistId(year: 2026, serverId: "srv") == nil)
        store.setPlaylistId("pl-abc", year: 2026, serverId: "srv")
        #expect(store.playlistId(year: 2026, serverId: "srv") == "pl-abc")
    }

    @Test func lastWrappedYear_isStoredAndReadBack() {
        let store = isolatedPreferences()

        #expect(store.lastWrappedYear(serverId: "srv") == nil)
        store.setLastWrappedYear(2026, serverId: "srv")
        #expect(store.lastWrappedYear(serverId: "srv") == 2026)
    }

    @Test func valuesForOneServer_doNotLeakToAnother() {
        let store = isolatedPreferences()
        let march = YearMonth(year: 2026, month: 3)

        store.setLastUpdatedMonth(march, serverId: "srvA")
        store.setPlaylistId("pl-A", year: 2026, serverId: "srvA")
        store.setLastWrappedYear(2026, serverId: "srvA")

        // The second server has nothing stored.
        #expect(store.lastUpdatedMonth(serverId: "srvB") == nil)
        #expect(store.playlistId(year: 2026, serverId: "srvB") == nil)
        #expect(store.lastWrappedYear(serverId: "srvB") == nil)

        // Reading the second server leaves the first one intact.
        #expect(store.lastUpdatedMonth(serverId: "srvA") == march)
        #expect(store.playlistId(year: 2026, serverId: "srvA") == "pl-A")
        #expect(store.lastWrappedYear(serverId: "srvA") == 2026)
    }
}
