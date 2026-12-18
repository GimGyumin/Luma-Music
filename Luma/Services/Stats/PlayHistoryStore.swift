// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import Observation
import OSLog
import SwiftData

/// Durable, per-account play history (see `PlayHistoryEntry`).
/// Lives in the existing `luma-local` store; no new database.
actor PlayHistoryStore {
    /// Page size for the queue screen.
    static let pageSize = 50

    private let modelContainer: ModelContainer
    private let feed: PlayHistoryFeed

    init(modelContainer: ModelContainer, feed: PlayHistoryFeed) {
        self.modelContainer = modelContainer
        self.feed = feed
    }

    /// Records the start of a real playback occurrence. Idempotent per session ID.
    func recordStart(sessionID: UUID, serverId: UUID, song: DisplayableSong,
                     playedTrackId: String?, playedAt: Date) async {
        let context = ModelContext(modelContainer)
        let id = sessionID.uuidString
        var descriptor = FetchDescriptor<PlayHistoryEntry>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        do {
            guard try context.fetchCount(descriptor) == 0 else { return }
            context.insert(PlayHistoryEntry(id: id, serverId: serverId, song: song,
                                            playedTrackId: playedTrackId, playedAt: playedAt))
            try context.save()
            await feed.bump(serverId)
        } catch {
            Logger.player.error("[HISTORY] record failed: \(error.logSummary, privacy: .public)")
        }
    }

    /// Final listened time and outcome when the occurrence departs.
    func finish(sessionID: UUID, listenedSeconds: Double, completed: Bool) async {
        let context = ModelContext(modelContainer)
        let id = sessionID.uuidString
        var descriptor = FetchDescriptor<PlayHistoryEntry>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let entry = try? context.fetch(descriptor).first else { return }
        entry.listenedSeconds = max(entry.listenedSeconds, listenedSeconds)
        entry.stateRaw = (completed ? PlayHistoryState.completed : .skipped).rawValue
        try? context.save()
        await feed.bump(entry.serverId)
    }

    /// Newest-first page for one account. `before` pages backwards in time.
    func recent(serverId: UUID, limit: Int = pageSize, before: Date? = nil) -> [PlayHistoryItem] {
        let context = ModelContext(modelContainer)
        let cutoff = before ?? Date.distantFuture
        var descriptor = FetchDescriptor<PlayHistoryEntry>(
            predicate: #Predicate { $0.serverId == serverId && $0.playedAt < cutoff },
            sortBy: [SortDescriptor(\.playedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        let decoder = JSONDecoder()
        return ((try? context.fetch(descriptor)) ?? []).compactMap { entry in
            guard let data = entry.songData, let song = try? decoder.decode(DisplayableSong.self, from: data) else {
                return nil
            }
            return PlayHistoryItem(id: entry.id, song: song, playedAt: entry.playedAt,
                                   state: PlayHistoryState(rawValue: entry.stateRaw) ?? .completed)
        }
    }

    /// User-initiated deletion for one account.
    func clear(serverId: UUID) async {
        let context = ModelContext(modelContainer)
        do {
            try context.delete(model: PlayHistoryEntry.self, where: #Predicate { $0.serverId == serverId })
            try context.save()
        } catch {
            Logger.player.error("[HISTORY] clear failed: \(error.logSummary, privacy: .public)")
        }
        await feed.bump(serverId)
    }
}

/// Main-actor change signal so views reload only when their account's history changed.
@Observable @MainActor
final class PlayHistoryFeed {
    private(set) var revision: [UUID: Int] = [:]
    func bump(_ serverId: UUID) { revision[serverId, default: 0] &+= 1 }
}
