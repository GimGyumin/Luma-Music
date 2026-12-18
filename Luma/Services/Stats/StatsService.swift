// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import OSLog

/// Owns the on-device listening history that feeds Replay and the "listen again" shelves.
///
/// Every call opens its own `ModelContext` on the listening store, nothing here talks to
/// the network, and callers only ever receive value types: stored `PlaybackEvent` models
/// stay inside the actor. When the signed-in account has a Replay mirror of the server's
/// scrobble history, period summaries are computed from that mirror instead.
actor StatsService {
    /// The resolved inputs of a period query: who is asking, which calendar defines the
    /// period, its bounds, and the key local events are filed under.
    private typealias PeriodScope = (profile: ServerSnapshot?, calendar: Calendar,
                                     range: (start: Date, end: Date), key: String)

    /// Location and identity of a Replay mirror, as `ReplayHistorySync` reports it.
    private typealias ReplayMirror = (url: URL, uid: String, lastSync: Date)

    private let historyContainer: ModelContainer
    private let storeReady: Task<Void, Never>?
    private let replaySync: ReplayHistorySync?
    private let activeAccount: @MainActor @Sendable () -> ServerSnapshot?
    private let songLookup: @MainActor @Sendable (UUID) -> [String: DisplayableSong]

    init(modelContainer: ModelContainer, preparation: Task<Void, Never>? = nil, replay: ReplayHistorySync? = nil,
         account: @escaping @MainActor @Sendable () -> ServerSnapshot? = { nil },
         songs: @escaping @MainActor @Sendable (UUID) -> [String: DisplayableSong] = { _ in [:] }) {
        historyContainer = modelContainer
        storeReady = preparation
        replaySync = replay
        activeAccount = account
        songLookup = songs
    }

    /// Writes every local event of `serverID` to `url` as JSON lines, once.
    ///
    /// Does nothing when `url` already exists. The export is staged in a sibling file and
    /// only moved into place after it was fully written and flushed.
    @concurrent static func backupLocalHistory(container: ModelContainer, serverID: String, to url: URL) async throws {
        let files = FileManager.default
        if files.fileExists(atPath: url.path) { return }
        let staging = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        guard files.createFile(atPath: staging.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        defer { if files.fileExists(atPath: staging.path) { try? files.removeItem(at: staging) } }
        let sink = try FileHandle(forWritingTo: staging)
        defer { try? sink.close() }
        let encoder = JSONEncoder()
        try ModelContext(container).enumerate(Self.descriptor(forKey: serverID), batchSize: 256) { stored in
            if Task.isCancelled { throw CancellationError() }
            var record = try encoder.encode(Self.transferable(stored))
            record.append(0x0A)
            try sink.write(contentsOf: record)
        }
        try sink.synchronize()
        try files.moveItem(at: staging, to: url)
    }

    // MARK: - Recording and simple queries

    func recordPlayback(_ listen: PlaybackEventDTO, trigger: String = "") async {
        let context = await openContext()
        context.insert(PlaybackEvent(
            id: listen.id, trackId: listen.trackId, trackTitle: listen.trackTitle,
            albumId: listen.albumId, albumTitle: listen.albumTitle,
            artistId: listen.artistId, artistName: listen.artistName, genre: listen.genre,
            timestamp: listen.timestamp, durationListened: listen.durationListened,
            trackDuration: listen.trackDuration, wasCompleted: listen.wasCompleted, serverId: listen.serverId
        ))
        do {
            try context.save()
        } catch let saveFailure {
            Logger.stats.error("Failed to save playback event: \(saveFailure.logSummary, privacy: .public)")
            return
        }
        let artistLabel = listen.artistId ?? "nil"
        let secondsLabel = String(format: "%.1f", listen.durationListened)
        Logger.stats.debug("[INSERT] trigger=\(trigger, privacy: .public) trackId=\(listen.trackId, privacy: .public) artistId=\(artistLabel, privacy: .public) durationListened=\(secondsLabel, privacy: .public)s startedAt=\(listen.timestamp, privacy: .public) completed=\(listen.wasCompleted, privacy: .public) serverId=\(listen.serverId, privacy: .public)")
    }

    func eventCount(forServer serverId: String) async -> Int {
        let context = await openContext()
        let profile = await matchingAccount(serverId)
        let request = Self.descriptor(forKey: storageKey(serverId: serverId, profile: profile))
        return (try? context.fetchCount(request)) ?? 0
    }

    /// The newest stored listens (each at least 30 s, as recorded), most recent first,
    /// copied into `PlaybackEventDTO` values.
    func recentEvents(limit: Int, serverId: String) async -> [PlaybackEventDTO] {
        let context = await openContext()
        let profile = await matchingAccount(serverId)
        var request = Self.descriptor(forKey: storageKey(serverId: serverId, profile: profile), order: .reverse)
        request.fetchLimit = limit
        let stored = (try? context.fetch(request)) ?? []
        return stored.map { Self.transferable($0) }
    }

    /// Albums worth suggesting again on the Playlists shelf, derived only from this
    /// device's listening store. No server call is made and an album is only suggested
    /// when real listening events point to it.
    func albumListenAgainCandidates(serverId: String, limit: Int = 3,
                                    now: Date = Date()) async -> [AlbumListenAgainRecommendation] {
        let context = await openContext()
        let profile = await matchingAccount(serverId)
        let key = storageKey(serverId: serverId, profile: profile)
        let horizon = now.addingTimeInterval(-86_400 * Double(AlbumListenAgainPolicy.lookbackDays))
        var request = FetchDescriptor<PlaybackEvent>(
            predicate: #Predicate { $0.serverId == key && $0.timestamp >= horizon },
            sortBy: [SortDescriptor(\PlaybackEvent.timestamp, order: .reverse)]
        )
        // A shelf suggestion only needs recent history, so the read stays bounded.
        request.fetchLimit = 1_200
        let recent = (try? context.fetch(request)) ?? []

        struct AlbumHistory {
            var label: String
            var credit: String
            var lastPlayed: Date
            var plays = 0
            var trackIds: Set<String> = []
            var finished = 0
            var seconds: TimeInterval = 0
            var completionTotal = 0.0

            var averageCompletion: Double { plays > 0 ? completionTotal / Double(plays) : 0 }

            mutating func record(title: String, artist: String, at date: Date, trackId: String,
                                 completed: Bool, listened: TimeInterval, share: Double) {
                label = title
                credit = artist
                lastPlayed = max(lastPlayed, date)
                plays += 1
                if !trackId.isEmpty { trackIds.insert(trackId) }
                if completed { finished += 1 }
                seconds += max(0, listened)
                completionTotal += share
            }
        }

        func nonBlank(_ value: String?) -> String? {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return trimmed
        }

        var albums: [String: AlbumHistory] = [:]
        for event in recent {
            guard let albumId = nonBlank(event.albumId), let title = nonBlank(event.albumTitle) else { continue }
            let share: Double = event.trackDuration > 0
                ? min(1, max(0, event.durationListened / event.trackDuration))
                : (event.wasCompleted ? 1 : 0)
            albums[albumId, default: AlbumHistory(label: title, credit: event.artistName, lastPlayed: event.timestamp)]
                .record(title: title, artist: event.artistName, at: event.timestamp, trackId: event.trackId,
                        completed: event.wasCompleted, listened: event.durationListened, share: share)
        }

        let candidates = albums.compactMap { albumId, album -> AlbumListenAgainRecommendation? in
            let eligible = AlbumListenAgainPolicy.qualifies(
                distinctTracks: album.trackIds.count,
                completedTracks: album.finished,
                totalListenedSeconds: album.seconds,
                averageCompletion: album.averageCompletion
            )
            guard eligible else { return nil }
            return AlbumListenAgainRecommendation(
                albumId: albumId, albumTitle: album.label, artistName: album.credit,
                lastPlayed: album.lastPlayed, playCount: album.plays,
                distinctTrackCount: album.trackIds.count, completedTrackCount: album.finished,
                totalListenedSeconds: album.seconds
            )
        }
        return AlbumListenAgainPolicy.ranked(candidates, limit: limit)
    }

    /// The single album Home leads with. Going through this method guarantees no
    /// screen ends up showing a second listen-again album.
    func albumListenAgainRecommendation(serverId: String, now: Date = Date()) async -> AlbumListenAgainRecommendation? {
        let shortlist = await albumListenAgainCandidates(serverId: serverId, limit: 1, now: now)
        return shortlist.first
    }

    func deleteAllEvents(forServer serverId: String) async {
        let context = await openContext()
        do {
            let matches = try context.fetch(Self.descriptor(forKey: serverId))
            if matches.isEmpty { return }
            for match in matches {
                context.delete(match)
            }
            try context.save()
            Logger.stats.info("Deleted \(matches.count) event(s) for serverId=\(serverId, privacy: .public)")
        } catch let deleteFailure {
            Logger.stats.error("Failed to delete events for serverId=\(serverId, privacy: .public): \(deleteFailure.logSummary, privacy: .public)")
        }
    }

    // MARK: - Period summaries

    /// The earliest listen known for `profile`, local or from its Replay mirror.
    func firstHistoryDate(for profile: ServerSnapshot) async -> Date? {
        let context = await openContext()
        var oldest = Self.descriptor(forKey: profile.localReplayID, order: .forward)
        oldest.fetchLimit = 1
        let localStart = try? context.fetch(oldest).first?.timestamp
        guard let mirror = try? await replaySync?.mirror(account: profile),
              let serverStart = try? ReplayHistoryStore(url: mirror.url).firstDate(uid: mirror.uid) else {
            return localStart
        }
        guard let localStart else { return serverStart }
        return min(localStart, serverStart)
    }

    func hasEventsInPeriod(_ period: WrappedPeriod, serverId: String, calendar: Calendar) async -> Bool {
        let scope = await periodScope(period, serverId: serverId, calendar: calendar)
        let context = await openContext()
        if let profile = scope.profile, let mirror = try? await replaySync?.mirror(account: profile),
           serverHistory(mirror, hasPlaysFrom: scope.range.start, to: scope.range.end) {
            return true
        }
        var probe = Self.descriptor(forKey: scope.key, from: scope.range.start, before: scope.range.end)
        probe.fetchLimit = 1
        return ((try? context.fetchCount(probe)) ?? 0) > 0
    }

    func wrappedData(for period: WrappedPeriod, serverId: String, calendar: Calendar) async -> WrappedData {
        #if DEBUG
        let startedAt = CFAbsoluteTimeGetCurrent()
        #endif

        let scope = await periodScope(period, serverId: serverId, calendar: calendar)
        let context = await openContext()
        let events = fetchEvents(in: scope, using: context, caller: "wrappedData") ?? []

        if let summary = await serverSummary(period: period, account: scope.profile, local: events,
                                             calendar: scope.calendar, limit: 10) {
            return summary
        }
        let summary = localSummary(of: events, period: period, serverId: serverId,
                                   window: scope.range, calendar: scope.calendar)

        #if DEBUG
        let elapsedMilliseconds = (CFAbsoluteTimeGetCurrent() - startedAt) * 1000
        Logger.stats.debug("wrappedData: \(events.count, privacy: .public) events aggregated in \(String(format: "%.1f", elapsedMilliseconds), privacy: .public)ms period=\(period.displayName, privacy: .public)")
        #endif

        return summary
    }

    func topTracks(forPeriod period: WrappedPeriod, serverId: String, limit: Int, calendar: Calendar) async -> [TopTrackEntry] {
        let scope = await periodScope(period, serverId: serverId, calendar: calendar)
        let context = await openContext()
        guard let events = fetchEvents(in: scope, using: context, caller: "topTracks") else { return [] }
        if let summary = await serverSummary(period: period, account: scope.profile, local: events,
                                             calendar: scope.calendar, limit: limit) {
            return summary.topTracks
        }
        if events.isEmpty { return [] }
        let tracks = tallies(events, by: { $0.trackId }) { ($0.trackTitle, $0.artistName, $0.albumTitle) }
        return ListeningTally.numbered(ListeningTally.rank(tracks, by: .time), first: limit) { tally, rank, id in
            tally.trackEntry(rank: rank, id: id)
        }
    }

    /// Milestones reached during `year`, counted from the listening measured on this device.
    func milestones(year: Int, serverId: String, calendar: Calendar) async -> [ReplayMilestone] {
        let profile = await matchingAccount(serverId)
        let window = WrappedPeriod.year(year).dateRange(in: calendar)
        let key = storageKey(serverId: serverId, profile: profile)
        let context = await openContext()
        let request = Self.descriptor(forKey: key, from: window.start, before: window.end)
        let events = (try? context.fetch(request)) ?? []
        let listens = events.map { event in
            ReplayMilestone.Listen(date: event.timestamp, seconds: listenedSeconds(of: event), artistID: event.artistId)
        }
        return ReplayMilestone.reached(by: listens)
    }

    // MARK: - Scope resolution

    /// Waits until the listening store is prepared, then opens a new context on it.
    private func openContext() async -> ModelContext {
        await storeReady?.value
        return ModelContext(historyContainer)
    }

    /// The signed-in account, but only when it is the server the caller asks about.
    private func matchingAccount(_ serverId: String) async -> ServerSnapshot? {
        guard let signedIn = await activeAccount(), signedIn.id.uuidString == serverId else { return nil }
        return signedIn
    }

    /// The `serverId` value local events for this server are stored under. With Replay
    /// enabled, events belong to the account's Replay identity; a server that is not the
    /// signed-in one then matches nothing.
    private func storageKey(serverId: String, profile: ServerSnapshot?) -> String {
        guard replaySync != nil else { return serverId }
        return profile?.localReplayID ?? ""
    }

    private func periodScope(_ period: WrappedPeriod, serverId: String, calendar: Calendar) async -> PeriodScope {
        let profile = await matchingAccount(serverId)
        let reporting = await reportingCalendar(for: profile, period: period, local: calendar)
        let bounds = period.dateRange(in: reporting)
        return (profile, reporting, bounds, storageKey(serverId: serverId, profile: profile))
    }

    /// Periods are measured in UTC when the server's mirror covers the period (that is how
    /// the server records plays), and in the caller's calendar otherwise.
    private func reportingCalendar(for profile: ServerSnapshot?, period: WrappedPeriod, local: Calendar) async -> Calendar {
        guard let profile, let mirror = try? await replaySync?.mirror(account: profile) else { return local }
        let utc = WrappedPeriod.serverCalendar
        let bounds = period.dateRange(in: utc)
        return serverHistory(mirror, hasPlaysFrom: bounds.start, to: bounds.end) ? utc : local
    }

    private func serverHistory(_ mirror: ReplayMirror, hasPlaysFrom start: Date, to end: Date) -> Bool {
        guard let history = try? ReplayHistoryStore(url: mirror.url) else { return false }
        return (try? history.hasEvents(uid: mirror.uid, start: start, end: end)) ?? false
    }

    // MARK: - Fetching

    nonisolated private static func descriptor(forKey key: String, order: SortOrder? = nil) -> FetchDescriptor<PlaybackEvent> {
        let predicate = #Predicate<PlaybackEvent> { $0.serverId == key }
        guard let order else { return FetchDescriptor(predicate: predicate) }
        return FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\.timestamp, order: order)])
    }

    nonisolated private static func descriptor(forKey key: String, from start: Date, before end: Date) -> FetchDescriptor<PlaybackEvent> {
        FetchDescriptor(predicate: #Predicate<PlaybackEvent> { $0.serverId == key && $0.timestamp >= start && $0.timestamp < end })
    }

    private func fetchEvents(in scope: PeriodScope, using context: ModelContext, caller: String) -> [PlaybackEvent]? {
        let request = Self.descriptor(forKey: scope.key, from: scope.range.start, before: scope.range.end)
        do {
            return try context.fetch(request)
        } catch {
            Logger.stats.error("\(caller, privacy: .public) fetch failed for serverId=\(scope.key, privacy: .public): \(error.logSummary, privacy: .public)")
            return nil
        }
    }

    nonisolated private static func transferable(_ stored: PlaybackEvent) -> PlaybackEventDTO {
        PlaybackEventDTO(
            id: stored.id, trackId: stored.trackId, trackTitle: stored.trackTitle,
            albumId: stored.albumId, albumTitle: stored.albumTitle,
            artistId: stored.artistId, artistName: stored.artistName, genre: stored.genre,
            timestamp: stored.timestamp, durationListened: stored.durationListened,
            trackDuration: stored.trackDuration, wasCompleted: stored.wasCompleted, serverId: stored.serverId
        )
    }

    // MARK: - Server-backed summary

    /// Builds a summary from the account's Replay mirror, enriched with titles from the
    /// library and listening time from local events. `nil` when there is no mirror, it
    /// cannot be read, or it has no plays in the period.
    private func serverSummary(period: WrappedPeriod, account: ServerSnapshot?, local: [PlaybackEvent],
                               calendar: Calendar, limit: Int) async -> WrappedData? {
        guard let account, let mirror = try? await replaySync?.mirror(account: account) else { return nil }
        let catalogue = await songLookup(account.id)
        let bounds = period.dateRange(in: calendar)

        var playsByTrack: [String: Int] = [:]
        var playsByDay: [Date: Int] = [:]
        var opener: String?
        var closer: String?
        var scrobbles = 0
        let linked: Set<UUID>
        do {
            let history = try ReplayHistoryStore(url: mirror.url)
            try history.enumerate(uid: mirror.uid, start: bounds.start, end: bounds.end) { _, track, stamp in
                let day = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(stamp)))
                playsByTrack[track, default: 0] += 1
                playsByDay[day, default: 0] += 1
                if opener == nil { opener = track }
                closer = track
                scrobbles += 1
            }
            linked = try history.linkedSessions(uid: mirror.uid, owner: account.outboxOwner,
                                                start: bounds.start, end: bounds.end)
        } catch {
            return nil
        }
        guard scrobbles > 0 else { return nil }

        var localSeconds: [String: Double] = [:]
        var latestLocal: [String: PlaybackEvent] = [:]
        for event in local {
            localSeconds[event.trackId, default: 0] += listenedSeconds(of: event)
            latestLocal[event.trackId] = event
        }

        func describe(_ id: String, rank: Int) -> TopTrackEntry {
            let song = catalogue[id]
            let seen = latestLocal[id]
            return TopTrackEntry(
                rank: rank, trackId: id,
                title: song?.title ?? seen?.trackTitle ?? id,
                artistName: song?.artist ?? seen?.artistName ?? "",
                albumTitle: song?.albumName ?? seen?.albumTitle,
                totalSecondsListened: localSeconds[id] ?? 0,
                playCount: playsByTrack[id] ?? 0
            )
        }

        let ranking = playsByTrack
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map(\.key)

        var albums: [String: ListeningTally] = [:]
        var artists: [String: ListeningTally] = [:]
        var genrePlays: [String: Int] = [:]
        for id in ranking {
            let track = describe(id, rank: 0)
            let song = catalogue[id]
            let seen = latestLocal[id]
            if let albumId = song?.albumId ?? seen?.albumId {
                albums[albumId, default: ListeningTally(label: track.albumTitle ?? albumId, artist: track.artistName)]
                    .add(plays: track.playCount, seconds: track.totalSecondsListened, trackId: id)
            }
            if let artistId = song?.artistId ?? seen?.artistId {
                artists[artistId, default: ListeningTally(label: track.artistName, artist: track.artistName)]
                    .add(plays: track.playCount, seconds: track.totalSecondsListened, trackId: id)
            }
            if let genre = song?.genre ?? seen?.genre {
                genrePlays[genre, default: 0] += track.playCount
            }
        }

        // Count back day by day from the last moment of the period (or now, if earlier).
        var cursor = calendar.startOfDay(for: min(Date(), bounds.end.addingTimeInterval(-1)))
        var activeRun = 0
        while playsByDay[cursor] != nil {
            guard let earlier = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            activeRun += 1
            cursor = earlier
        }

        let genreRanking = genrePlays
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map(\.key)

        return WrappedData(period: period, serverId: account.id.uuidString, generatedAt: .now,
            totalSecondsListened: localSeconds.values.reduce(0, +),
            totalTracksPlayed: scrobbles,
            totalUniqueTracks: playsByTrack.count,
            totalUniqueArtists: artists.count,
            totalUniqueAlbums: albums.count,
            topTracks: ranking.prefix(limit).enumerated().map { offset, id in describe(id, rank: offset + 1) },
            topAlbums: ListeningTally.numbered(ListeningTally.rank(albums, by: .plays), first: 10) { tally, rank, id in
                tally.albumEntry(rank: rank, id: id)
            },
            topArtists: ListeningTally.numbered(ListeningTally.rank(artists, by: .plays), first: 10) { tally, rank, id in
                tally.artistEntry(rank: rank, id: id)
            },
            dominantGenre: genreRanking.first,
            streakDays: activeRun,
            firstTrackOfPeriod: opener.map { describe($0, rank: 0) },
            lastTrackOfPeriod: closer.map { describe($0, rank: 0) },
            serverSyncedAt: mirror.lastSync,
            dailyPlays: playsByDay,
            unlinkedLocalListens: local.count(where: { !linked.contains($0.id) }),
            topGenres: Array(genreRanking.prefix(5))
        )
    }

    // MARK: - Local summary

    private func localSummary(of events: [PlaybackEvent], period: WrappedPeriod, serverId: String,
                              window: (start: Date, end: Date), calendar: Calendar) -> WrappedData {
        guard !events.isEmpty else {
            return Self.emptySummary(period: period, serverId: serverId)
        }

        var listened: TimeInterval = 0
        var genreTime: [String: TimeInterval] = [:]
        for played in events {
            let seconds = listenedSeconds(of: played)
            listened += seconds
            guard let genre = played.genre else { continue }
            genreTime[genre, default: 0] += seconds
        }

        let tracks = tallies(events, by: { $0.trackId }) { ($0.trackTitle, $0.artistName, $0.albumTitle) }
        let albums = tallies(events, by: { $0.albumId }) { ($0.albumTitle ?? "", $0.artistName, nil) }
        let artists = tallies(events, by: { $0.artistId }) { ($0.artistName, $0.artistName, nil) }

        // Most listened genre; on equal time the alphabetically first one wins.
        let dominant = genreTime.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
        let genreRanking = genreTime
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map(\.key)

        let opener = events.min { $0.timestamp < $1.timestamp }
        let closer = events.max { $0.timestamp < $1.timestamp }

        let playCount = events.count
        return WrappedData(period: period, serverId: serverId, generatedAt: .now,
            totalSecondsListened: listened, totalTracksPlayed: playCount,
            totalUniqueTracks: tracks.count,
            totalUniqueArtists: artists.count,
            totalUniqueAlbums: albums.count,
            // Tracks and albums rank by plays (what the listener chose to hear), time breaks ties.
            topTracks: ListeningTally.numbered(ListeningTally.rank(tracks, by: .playsThenTime), first: 10) { tally, rank, id in
                tally.trackEntry(rank: rank, id: id)
            },
            topAlbums: ListeningTally.numbered(ListeningTally.rank(albums, by: .playsThenTime), first: 10) { tally, rank, id in
                tally.albumEntry(rank: rank, id: id)
            },
            // Artists rank by listening time, plays break ties.
            topArtists: ListeningTally.numbered(ListeningTally.rank(artists, by: .timeThenPlays), first: 10) { tally, rank, id in
                tally.artistEntry(rank: rank, id: id)
            },
            dominantGenre: dominant,
            streakDays: currentStreak(of: events, within: window, calendar: calendar),
            firstTrackOfPeriod: opener.map { singlePlayEntry($0) },
            lastTrackOfPeriod: closer.map { singlePlayEntry($0) },
            topGenres: Array(genreRanking.prefix(5))
        )
    }

    /// A summary for a period with no listening at all.
    nonisolated private static func emptySummary(period: WrappedPeriod, serverId: String) -> WrappedData {
        WrappedData(period: period, serverId: serverId, generatedAt: .now,
                    totalSecondsListened: 0, totalTracksPlayed: 0, totalUniqueTracks: 0,
                    totalUniqueArtists: 0, totalUniqueAlbums: 0,
                    topTracks: [], topAlbums: [], topArtists: [], dominantGenre: nil, streakDays: 0,
                    firstTrackOfPeriod: nil, lastTrackOfPeriod: nil)
    }

    /// Groups events by `key` (events without one are skipped). Each group takes its
    /// labels from the first event that lands in it.
    private func tallies(_ events: [PlaybackEvent], by key: (PlaybackEvent) -> String?,
                         labels: (PlaybackEvent) -> (name: String, artist: String, album: String?)) -> [String: ListeningTally] {
        var grouped: [String: ListeningTally] = [:]
        for played in events {
            guard let id = key(played) else { continue }
            let seconds = listenedSeconds(of: played)
            if grouped[id] != nil {
                grouped[id]?.add(plays: 1, seconds: seconds, trackId: played.trackId)
                continue
            }
            let label = labels(played)
            grouped[id] = ListeningTally(label: label.name, artist: label.artist, album: label.album,
                                         plays: 1, seconds: seconds, trackIds: [played.trackId])
        }
        return grouped
    }

    /// Consecutive days with at least one listen, counted back from today while the period
    /// is running, or from its last day once it is over.
    private func currentStreak(of events: [PlaybackEvent], within window: (start: Date, end: Date),
                               calendar: Calendar) -> Int {
        let activeDays = Set(events.map { calendar.startOfDay(for: $0.timestamp) })
        let today = calendar.startOfDay(for: .now)
        let anchor: Date
        if today >= window.start && today < window.end {
            anchor = today
        } else {
            let finalMoment = calendar.date(byAdding: .second, value: -1, to: window.end)!
            anchor = calendar.startOfDay(for: finalMoment)
        }
        var length = 0
        var cursor: Date? = anchor
        while let day = cursor, activeDays.contains(day) {
            length += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: day)
        }
        return length
    }

    /// Seconds one event adds to totals. It never exceeds the track's own length, or ten
    /// minutes when no length was recorded, so wall-clock time spent paused in older data
    /// cannot inflate a summary.
    private func listenedSeconds(of event: PlaybackEvent) -> TimeInterval {
        let ceiling = event.trackDuration > 0 ? event.trackDuration : 600
        return min(event.durationListened, ceiling)
    }

    private func singlePlayEntry(_ event: PlaybackEvent) -> TopTrackEntry {
        TopTrackEntry(rank: 0, trackId: event.trackId, title: event.trackTitle, artistName: event.artistName,
                      albumTitle: event.albumTitle, totalSecondsListened: listenedSeconds(of: event), playCount: 1)
    }
}

// MARK: - Ranking helpers

/// Which totals decide a ranking, most significant first. Ids settle any remaining tie.
private nonisolated enum TallyPrecedence {
    case plays
    case playsThenTime
    case timeThenPlays
    case time

    /// `true`/`false` when the totals put `lhs` before/after `rhs`, `nil` when they tie.
    func ordering(_ lhs: ListeningTally, _ rhs: ListeningTally) -> Bool? {
        let byPlays: Bool? = lhs.plays == rhs.plays ? nil : lhs.plays > rhs.plays
        let byTime: Bool? = lhs.seconds == rhs.seconds ? nil : lhs.seconds > rhs.seconds
        switch self {
        case .plays: return byPlays
        case .playsThenTime: return byPlays ?? byTime
        case .timeThenPlays: return byTime ?? byPlays
        case .time: return byTime
        }
    }
}

/// Running totals for one track, album or artist while a period is ranked.
private nonisolated struct ListeningTally {
    /// Display title: the track, album or artist name.
    var label: String
    var artist: String
    var album: String? = nil
    var plays = 0
    var seconds: TimeInterval = 0
    var trackIds: Set<String> = []

    mutating func add(plays count: Int, seconds duration: TimeInterval, trackId: String) {
        plays += count
        seconds += duration
        trackIds.insert(trackId)
    }

    func trackEntry(rank: Int, id: String) -> TopTrackEntry {
        TopTrackEntry(rank: rank, trackId: id, title: label, artistName: artist, albumTitle: album,
                      totalSecondsListened: seconds, playCount: plays)
    }

    func albumEntry(rank: Int, id: String) -> TopAlbumEntry {
        TopAlbumEntry(rank: rank, albumId: id, title: label, artistName: artist,
                      totalSecondsListened: seconds, playCount: plays, uniqueTracks: trackIds.count)
    }

    func artistEntry(rank: Int, id: String) -> TopArtistEntry {
        TopArtistEntry(rank: rank, artistId: id, name: label, totalSecondsListened: seconds,
                       playCount: plays, uniqueTracks: trackIds.count)
    }

    /// Orders tallies by `precedence`, falling back to ascending id.
    static func rank(_ tallies: [String: ListeningTally], by precedence: TallyPrecedence) -> [(id: String, tally: ListeningTally)] {
        tallies
            .map { (id: $0.key, tally: $0.value) }
            .sorted { lhs, rhs in precedence.ordering(lhs.tally, rhs.tally) ?? (lhs.id < rhs.id) }
    }

    /// Turns the first `limit` ranked tallies into entries with 1-based ranks.
    static func numbered<Entry>(_ ranking: [(id: String, tally: ListeningTally)], first limit: Int,
                                _ build: (ListeningTally, Int, String) -> Entry) -> [Entry] {
        ranking.prefix(limit).enumerated().map { offset, item in build(item.tally, offset + 1, item.id) }
    }
}
