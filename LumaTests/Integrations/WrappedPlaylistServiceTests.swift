// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
import SwiftSonic
@testable import Luma

// MARK: - Shared test doubles (also used by WrappedYearTransitionTests)

/// Arbitrary failure injected into the fake playlist client.
enum WrappedTestError: Error {
    case generic
}

/// In-memory stand-in for the two Subsonic playlist endpoints the Wrapped sync talks to.
/// Answers are canned, failures can be injected per endpoint, and every call is recorded.
final actor MockPlaylistSyncClient: PlaylistSyncClient {
    typealias CreateCall = (name: String?, playlistId: String?, songIds: [String])

    /// What `getPlaylists` hands back when no failure is injected.
    var playlists: [Playlist] = []

    /// When non-nil, the matching endpoint throws this value instead of answering.
    var getPlaylistsError: (any Error)?
    var createPlaylistError: (any Error)?

    /// How many times the playlist listing was requested.
    private(set) var getPlaylistsCalls = 0
    /// Arguments of every successful `createPlaylist`, oldest first.
    private(set) var createPlaylistCalls: [CreateCall] = []

    private var mintedIds = 0

    func getPlaylists(username: String?) async throws -> [Playlist] {
        getPlaylistsCalls += 1
        guard let failure = getPlaylistsError else { return playlists }
        throw failure
    }

    func createPlaylist(name: String?, playlistId: String?, songIds: [String]) async throws -> PlaylistWithSongs {
        if let failure = createPlaylistError { throw failure }
        createPlaylistCalls.append((name: name, playlistId: playlistId, songIds: songIds))
        // Passing an id means "replace that playlist", so it is echoed back unchanged;
        // otherwise the server would create a playlist with a brand-new id.
        let resultId = playlistId ?? mintId()
        return PlaylistWithSongs(id: resultId, name: name ?? "", songCount: songIds.count, duration: 0)
    }

    private func mintId() -> String {
        mintedIds += 1
        return "pl-created-\(mintedIds)"
    }
}

extension MockPlaylistSyncClient {
    func setGetPlaylistsError(_ failure: (any Error)?) {
        getPlaylistsError = failure
    }

    func setCreatePlaylistError(_ failure: (any Error)?) {
        createPlaylistError = failure
    }
}

// MARK: - Fixtures

private let syncCalendar: Calendar = {
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = TimeZone(identifier: "UTC")!
    return gregorian
}()

/// Noon UTC on the given day.
private func noon(_ year: Int, _ month: Int, _ day: Int) -> Date {
    let parts = DateComponents(timeZone: TimeZone(identifier: "UTC")!, year: year, month: month, day: day, hour: 12)
    return Calendar(identifier: .gregorian).date(from: parts)!
}

/// "Today" for most tests: 4 May 2026, i.e. year 2026 and month 2026-05.
private let mayFourth = noon(2026, 5, 4)

/// The sync service wired to a fake client, a fresh in-memory stats store and
/// preferences backed by a throwaway defaults suite.
private struct SyncHarness {
    let client: MockPlaylistSyncClient
    let stats: StatsService
    let prefs: WrappedPreferences
    let service: WrappedPlaylistService

    init() throws {
        let fake = MockPlaylistSyncClient()
        let store = try StatsService(modelContainer: ModelContainer.luma(inMemory: true))
        let settings = WrappedPreferences(userDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        client = fake
        stats = store
        prefs = settings
        service = WrappedPlaylistService(clientFactory: { fake }, statsService: store, preferences: settings)
    }

    /// Stores one completed listen with no album, artist id or genre.
    func listen(_ trackId: String, on day: Date, server: String = "srv", seconds: TimeInterval = 200) async {
        let event = PlaybackEventDTO(
            trackId: trackId, trackTitle: "Track \(trackId)",
            albumId: nil, albumTitle: nil,
            artistId: nil, artistName: "Artist",
            genre: nil, timestamp: day,
            durationListened: seconds, trackDuration: seconds + 10,
            wasCompleted: true, serverId: server
        )
        await stats.recordPlayback(event)
    }

    /// Runs the yearly sync as if the clock read `now` (4 May 2026 when omitted).
    @discardableResult
    func sync(server: String = "srv", now: Date? = nil) async -> SyncResult {
        let clock = now ?? mayFourth
        return await service.runYearlyPlaylistSyncIfNeeded(serverId: server, calendar: syncCalendar, currentDate: clock)
    }
}

// MARK: - Suite

@Suite("WrappedPlaylistService Yearly Sync")
struct WrappedPlaylistServiceTests {

    @Test func firstRun_createsEmptyPlaylistThenFillsItWithEveryTrack() async throws {
        let env = try SyncHarness()
        for day in 1...3 {
            await env.listen("track-\(day)", on: noon(2026, 3, day), seconds: TimeInterval(300 - day * 10))
        }

        let outcome = await env.sync()
        #expect(outcome == .updated(tracksCount: 3))

        let calls = await env.client.createPlaylistCalls
        // One call creates the empty playlist, the next one replaces its contents.
        #expect(calls.count == 2)
        let creation = calls[0]
        let replacement = calls[1]
        #expect(creation.name == "Luma Wrapped 2026")
        #expect(creation.playlistId == nil)
        #expect(creation.songIds.isEmpty)
        #expect(replacement.name == nil)
        #expect(replacement.playlistId == env.prefs.playlistId(year: 2026, serverId: "srv"))
        #expect(replacement.songIds.count == 3)

        #expect(env.prefs.lastUpdatedMonth(serverId: "srv") == YearMonth(year: 2026, month: 5))
        #expect(env.prefs.lastWrappedYear(serverId: "srv") == 2026)
    }

    @Test func secondRunInSameMonth_isUpToDateAndSilent() async throws {
        let env = try SyncHarness()
        await env.listen("t1", on: noon(2026, 3, 1))

        await env.sync()
        let callsBefore = await env.client.createPlaylistCalls.count

        let repeated = await env.sync()
        #expect(repeated == .upToDate)

        let callsAfter = await env.client.createPlaylistCalls.count
        #expect(callsAfter == callsBefore)
    }

    @Test func laterMonth_replacesCachedPlaylistWithWholeYear() async throws {
        let env = try SyncHarness()

        // February run sees only the January listen.
        await env.listen("jan-t", on: noon(2026, 1, 15))
        await env.sync(now: noon(2026, 2, 1))

        let rememberedId = env.prefs.playlistId(year: 2026, serverId: "srv")
        #expect(rememberedId != nil)

        // May run happens after an April listen was added.
        await env.listen("apr-t", on: noon(2026, 4, 15))
        await env.sync()

        let history = await env.client.createPlaylistCalls
        let replacements = history.filter { $0.playlistId == rememberedId }
        // February and May both replaced the same playlist.
        #expect(replacements.count == 2)
        // May's replacement carries the full year so far, not just the April track.
        #expect(replacements.last!.songIds.count == 2)
        // The cached id spared May a second playlist lookup.
        let lookups = await env.client.getPlaylistsCalls
        #expect(lookups == 1)
    }

    @Test func nothingListened_skipsButStillMarksTheMonth() async throws {
        let env = try SyncHarness()

        let outcome = await env.sync()

        #expect(outcome == .skippedNoData)
        let calls = await env.client.createPlaylistCalls
        #expect(calls.isEmpty)
        // Marking the month keeps the sync from retrying before next month.
        #expect(env.prefs.lastUpdatedMonth(serverId: "srv") == YearMonth(year: 2026, month: 5))
    }

    @Test func failingReplace_reportsServerErrorAndLeavesMonthOpen() async throws {
        let env = try SyncHarness()
        // With an id already cached, the replace call is the only request that can fail.
        env.prefs.setPlaylistId("pl-existing", year: 2026, serverId: "srv")
        await env.client.setCreatePlaylistError(WrappedTestError.generic)
        await env.listen("t1", on: noon(2026, 3, 1))

        let outcome = await env.sync()

        guard case .serverError = outcome else {
            Issue.record("Expected serverError, got \(outcome)")
            return
        }
        #expect(env.prefs.lastUpdatedMonth(serverId: "srv") == nil)
    }

    @Test func failingLookup_reportsServerErrorAndLeavesMonthOpen() async throws {
        let env = try SyncHarness()
        await env.client.setGetPlaylistsError(WrappedTestError.generic)
        await env.listen("t1", on: noon(2026, 3, 1))

        let outcome = await env.sync()

        guard case .serverError = outcome else {
            Issue.record("Expected serverError, got \(outcome)")
            return
        }
        #expect(env.prefs.lastUpdatedMonth(serverId: "srv") == nil)
    }

    @Test func eachServerKeepsItsOwnSyncState() async throws {
        let env = try SyncHarness()
        await env.listen("a-t1", on: noon(2026, 3, 1), server: "srvA")

        let outcomeA = await env.sync(server: "srvA")
        let outcomeB = await env.sync(server: "srvB")

        #expect(outcomeA == .updated(tracksCount: 1))
        #expect(outcomeB == .skippedNoData)
        #expect(env.prefs.playlistId(year: 2026, serverId: "srvA") != nil)
        #expect(env.prefs.playlistId(year: 2026, serverId: "srvB") == nil)
        for server in ["srvA", "srvB"] {
            #expect(env.prefs.lastUpdatedMonth(serverId: server) == YearMonth(year: 2026, month: 5))
        }
    }

    @Test func replacement_isCappedAtOneHundredTracks() async throws {
        let env = try SyncHarness()
        for n in 1...110 {
            await env.listen("t\(n)", on: noon(2026, 3, 1), seconds: TimeInterval(1000 - n))
        }

        let outcome = await env.sync()
        #expect(outcome == .updated(tracksCount: 100))

        let history = await env.client.createPlaylistCalls
        let replacement = history.first { $0.playlistId != nil }
        #expect(replacement?.songIds.count == 100)
    }
}
