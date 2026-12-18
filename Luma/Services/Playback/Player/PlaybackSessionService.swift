// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import OSLog

/// Persists and restores playback sessions via SwiftData (CloudKit-backed).
///
/// Called on queue/track changes and pause, with a 30 s position checkpoint during playback.
/// Backgrounding flushes the current position immediately.
///
/// Without a unique constraint (CloudKit limitation), multiple `id == "current"`
/// rows can exist after sync. Restore and save use last-write-wins on `lastUpdated`.
actor PlaybackSessionService {
    private let modelContainer: ModelContainer
    private let localQueueDirectory: URL?
    /// Last persisted position — skip tiny deltas so SwiftData merges don't hitch the UI.
    private var lastSavedPosition: TimeInterval?
    private var lastSavedPayload: SessionPayload?
    private var lastSavedQueueData: Data?
    private var lastSavedUpdate: Date?
    private var lastSavedKey: String?
    private var lastSavedPublicationSequence: UInt64?

    init(modelContainer: ModelContainer, localQueueDirectory: URL? = nil) {
        self.modelContainer = modelContainer
        self.localQueueDirectory = localQueueDirectory
    }

    /// Full save — queue + position + current track metadata + repeat mode.
    func save(playerState: SessionPayload, identity: PlaybackCheckpointIdentity? = nil,
              publication: PlaybackPublication? = nil) {
        guard publication?.isCurrent != false else { return }
        if let identity {
            guard identity.trackID == playerState.currentTrack?.id,
                  identity.queueIndex == playerState.currentIndex,
                  playerState.queue.indices.contains(identity.queueIndex),
                  playerState.queue[identity.queueIndex].id == identity.trackID else { return }
        }
        let key = identity?.storageKey ?? "current"
        if lastSavedKey == key, let lastSavedPublicationSequence, let publication,
           publication.sequence < lastSavedPublicationSequence { return }
        if lastSavedKey != key { resetSaveCache() }
        let context = ModelContext(modelContainer)
        let session = fetchOrCreateSession(in: context, accountID: identity?.accountID)
        let localURL = localQueueURL(for: identity?.accountID)
        let localQueue = localURL.map { _ in LocalQueue(sessionID: key, payload: playerState) }
        let queue = localQueue.map {
            Array(playerState.queue.dropFirst($0.history.count).dropLast($0.autoplay.count))
        } ?? playerState.queue
        session.id = key
        // A newer CloudKit winner invalidates our local no-op/queue cache.
        guard playerState != lastSavedPayload || session.lastUpdated != lastSavedUpdate else {
            if let publication { lastSavedPublicationSequence = publication.sequence }
            return
        }
        let queueChanged = lastSavedPayload?.queue != playerState.queue
            || lastSavedPayload?.originalQueueEndIndex != playerState.originalQueueEndIndex
            || (localQueue != nil && lastSavedPayload?.currentIndex != playerState.currentIndex)
            || session.queueData != lastSavedQueueData
        // With a local queue file the cloud row starts at the current song, so its index is 0.
        let storedIndex = localQueue == nil ? playerState.currentIndex : 0
        session.update(currentIndex: storedIndex, currentPosition: playerState.currentPosition, queue: queue,
                       currentTrack: playerState.currentTrack, repeatMode: playerState.repeatMode,
                       encodeQueue: queueChanged)
        do {
            if queueChanged, let localURL, let localQueue {
                var directory = localURL.deletingLastPathComponent()
                if !FileManager.default.fileExists(atPath: directory.path) {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    var resourceValues = URLResourceValues()
                    resourceValues.isExcludedFromBackup = true
                    try directory.setResourceValues(resourceValues)
                }
                try JSONEncoder().encode(localQueue).write(to: localURL, options: .atomic)
            }
            try context.save()
            lastSavedKey = key
            lastSavedPayload = playerState
            lastSavedPosition = playerState.currentPosition
            lastSavedQueueData = session.queueData
            lastSavedUpdate = session.lastUpdated
            lastSavedPublicationSequence = publication?.sequence
        } catch let saveError {
            Logger.session.warning("PlaybackSessionService: save failed — \(saveError)")
        }
        let savedTitle = playerState.currentTrack?.title ?? "nil"
        Logger.session.debug("Session saved: track='\(savedTitle, privacy: .private)', pos=\(playerState.currentPosition, format: .fixed(precision: 1), privacy: .public)s, queue=\(playerState.queue.count, privacy: .public) tracks")
    }

    /// Lightweight position-only checkpoint, also used for immediate background flushes.
    func savePosition(_ position: TimeInterval, identity: PlaybackCheckpointIdentity? = nil,
                      publication: PlaybackPublication? = nil) {
        guard position.isFinite, position >= 0, publication?.isCurrent != false else { return }
        let context = ModelContext(modelContainer)
        guard let stored = fetchWinningSession(in: context, accountID: identity?.accountID) else { return }
        if let identity {
            let expectedIndex = localQueueURL(for: identity.accountID) == nil ? identity.queueIndex : 0
            guard stored.id == identity.storageKey, stored.currentTrackId == identity.trackID,
                  stored.currentIndex == expectedIndex else { return }
        }
        let matchesLastSave = stored.id == lastSavedKey && stored.lastUpdated == lastSavedUpdate
        if matchesLastSave, let last = lastSavedPosition, abs(position - last) < 1.0 { return }
        stored.currentPosition = position
        stored.lastUpdated = Date()
        do {
            try context.save()
            lastSavedKey = stored.id
            lastSavedPosition = position
            // Preserve the known queue for the next full save, but don't mistake an older
            // pause snapshot for the now-persisted position.
            if matchesLastSave, let saved = lastSavedPayload {
                lastSavedPayload = SessionPayload(currentIndex: saved.currentIndex, currentPosition: position,
                    queue: saved.queue, currentTrack: saved.currentTrack, repeatMode: saved.repeatMode,
                    originalQueueEndIndex: saved.originalQueueEndIndex)
            } else {
                lastSavedPayload = nil
            }
            lastSavedQueueData = stored.queueData
            lastSavedUpdate = stored.lastUpdated
        } catch let checkpointError {
            Logger.session.warning("PlaybackSessionService: savePosition failed — \(checkpointError)")
        }
    }

    /// Extracts and returns restoration data, keeping @Model objects on this actor's context.
    /// Applies last-write-wins across CloudKit duplicates, then prunes losers.
    func loadRestoredSession(accountID: UUID? = nil) -> RestoredSession? {
        resetSaveCache()
        let context = ModelContext(modelContainer)
        guard let session = consolidateToWinningSession(in: context, accountID: accountID) else {
            Logger.session.info("No persisted session found")
            return nil
        }
        let storedQueue = session.decodedQueue()
        guard !storedQueue.isEmpty else {
            Logger.session.info("Persisted session has empty or unreadable queue — preserving for recovery")
            return nil
        }
        // Negative / out-of-range indices must not reach `queue[index]` (crash on restore).
        let safeIndex = max(0, min(session.currentIndex, storedQueue.count - 1))
        if safeIndex != session.currentIndex {
            Logger.session.warning("Session index \(session.currentIndex, privacy: .public) clamped to \(safeIndex, privacy: .public) (queue=\(storedQueue.count, privacy: .public))")
        }
        Logger.session.info("Session loaded: '\(session.currentTrackTitle ?? "nil", privacy: .private)', pos=\(session.currentPosition, format: .fixed(precision: 1), privacy: .public)s, \(storedQueue.count, privacy: .public) tracks (updated \(session.lastUpdated, privacy: .public))")
        let localURL = localQueueURL(for: accountID)
        let local = localURL.flatMap { url -> LocalQueue? in
            guard let data = try? Data(contentsOf: url),
                  let local = try? JSONDecoder().decode(LocalQueue.self, from: data),
                  local.sessionID == session.id, session.currentIndex == 0 else { return nil }
            return local
        }
        let continuing = localURL == nil ? storedQueue : Array(storedQueue.dropFirst(safeIndex))
        let history = local?.history ?? []
        let autoplay = local?.autoplay ?? []
        return RestoredSession(
            queue: history + continuing + autoplay,
            currentIndex: localURL == nil ? safeIndex : history.count,
            currentPosition: max(0, session.currentPosition),
            currentTrackDuration: max(0, session.currentTrackDuration),
            repeatMode: session.decodedRepeatMode(),
            originalQueueEndIndex: autoplay.isEmpty ? nil : history.count + continuing.count
        )
    }

    /// Read metadata for startup artwork preparation without restoring transport or resetting
    /// session checkpoint caches. Siri/live playback remains owned by PlayerService.
    func currentTrackForArtworkPreparation(accountID: UUID? = nil) -> DisplayableSong? {
        let context = ModelContext(modelContainer)
        guard let session = fetchWinningSession(in: context, accountID: accountID) else { return nil }
        let storedQueue = session.decodedQueue()
        guard let lastIndex = storedQueue.indices.last else { return nil }
        return storedQueue[min(max(0, session.currentIndex), lastIndex)]
    }

    func clear(accountID: UUID? = nil) {
        resetSaveCache()
        if let url = localQueueURL(for: accountID), FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.removeItem(at: url) }
            catch { Logger.session.warning("Local queue removal failed — \(error)") }
        }
        let context = ModelContext(modelContainer)
        let sessions = fetchAllCurrentSessions(in: context, accountID: accountID)
        guard !sessions.isEmpty else { return }
        sessions.forEach { context.delete($0) }
        do {
            try context.save()
        } catch let clearError {
            Logger.session.warning("PlaybackSessionService: clear save failed — \(clearError)")
        }
        Logger.session.info("Session cleared")
    }

    func clearLocalQueues() throws {
        guard let localQueueDirectory, FileManager.default.fileExists(atPath: localQueueDirectory.path) else { return }
        try FileManager.default.removeItem(at: localQueueDirectory)
        resetSaveCache()
    }

    private func localQueueURL(for accountID: UUID?) -> URL? {
        guard let accountID else { return nil }
        return localQueueDirectory?.appendingPathComponent("\(accountID.uuidString).json")
    }

    // MARK: - LWW helpers

    private func resetSaveCache() {
        lastSavedKey = nil
        lastSavedPosition = nil
        lastSavedPayload = nil
        lastSavedQueueData = nil
        lastSavedUpdate = nil
        lastSavedPublicationSequence = nil
    }

    private func fetchOrCreateSession(in context: ModelContext, accountID: UUID? = nil) -> PlaybackSession {
        if let existing = consolidateToWinningSession(in: context, accountID: accountID) { return existing }
        let fresh = PlaybackSession()
        context.insert(fresh)
        return fresh
    }

    private func fetchWinningSession(in context: ModelContext, accountID: UUID? = nil) -> PlaybackSession? {
        consolidateToWinningSession(in: context, accountID: accountID)
    }

    /// Keeps the newest `lastUpdated` session with `id == "current"` and deletes the rest.
    @discardableResult
    private func consolidateToWinningSession(in context: ModelContext, accountID: UUID? = nil) -> PlaybackSession? {
        let sessions = fetchAllCurrentSessions(in: context, accountID: accountID)
        guard !sessions.isEmpty else { return nil }

        let sorted = sessions.sorted { $0.lastUpdated > $1.lastUpdated }
        guard let winner = sorted.first else { return nil }

        if sorted.count > 1 {
            for loser in sorted.dropFirst() {
                context.delete(loser)
            }
            do {
                try context.save()
                Logger.session.info("Session LWW: kept 1 of \(sessions.count, privacy: .public) CloudKit duplicates")
            } catch {
                Logger.session.warning("PlaybackSessionService: LWW prune failed — \(error)")
            }
        }
        return winner
    }

    private func fetchAllCurrentSessions(in context: ModelContext, accountID: UUID? = nil) -> [PlaybackSession] {
        // At most one current row per account, plus pre-existing sync duplicates. Filtering this
        // small collection avoids changing the persisted model or guessing a legacy row's owner.
        let sessions = (try? context.fetch(FetchDescriptor<PlaybackSession>())) ?? []
        if let accountID { return sessions.filter { $0.id.hasPrefix(PlaybackCheckpointIdentity.prefix(for: accountID)) } }
        return sessions.filter { $0.id == "current" }
    }

    func hasSession(for accountID: UUID) -> Bool {
        !fetchAllCurrentSessions(in: ModelContext(modelContainer), accountID: accountID).isEmpty
    }

    func hasLegacySession() -> Bool {
        let context = ModelContext(modelContainer)
        return fetchAllCurrentSessions(in: context).contains { !$0.decodedQueue().isEmpty }
    }

    /// Explicit recovery copies an unowned legacy queue; it never removes or relabels the
    /// original and never replaces a session already saved for the selected account.
    func copyLegacySession(to accountID: UUID, publication: PlaybackPublication) -> Bool {
        guard publication.isCurrent else { return false }
        let context = ModelContext(modelContainer)
        guard fetchAllCurrentSessions(in: context, accountID: accountID).isEmpty,
              let legacy = fetchAllCurrentSessions(in: context).max(by: { $0.lastUpdated < $1.lastUpdated }) else { return false }
        let queue = legacy.decodedQueue()
        guard !queue.isEmpty else { return false }
        let index = min(max(0, legacy.currentIndex), queue.count - 1)
        let identity = PlaybackCheckpointIdentity(accountID: accountID, trackID: queue[index].id,
            queueIndex: index, revision: UUID().uuidString)
        save(playerState: SessionPayload(currentIndex: index, currentPosition: max(0, legacy.currentPosition),
            queue: queue, currentTrack: queue[index], repeatMode: legacy.decodedRepeatMode()),
             identity: identity, publication: publication)
        return fetchAllCurrentSessions(in: ModelContext(modelContainer), accountID: accountID).contains { $0.id == identity.storageKey }
    }
}

// MARK: - SessionPayload

nonisolated struct SessionPayload: Sendable, Equatable {
    let currentIndex: Int
    let currentPosition: TimeInterval
    let queue: [DisplayableSong]
    let currentTrack: DisplayableSong?
    let repeatMode: RepeatMode
    var originalQueueEndIndex: Int? = nil
}

/// Played rows and autoplay suggestions belong to this installation. Cloud playback
/// checkpoints carry the current song and the manually queued songs after it.
private nonisolated struct LocalQueue: Codable {
    let sessionID: String
    let history: [DisplayableSong]
    let autoplay: [DisplayableSong]

    init(sessionID: String, payload: SessionPayload) {
        self.sessionID = sessionID
        history = Array(payload.queue.prefix(payload.currentIndex))
        let boundary = min(payload.queue.count, max(payload.currentIndex + 1,
                          payload.originalQueueEndIndex ?? payload.queue.count))
        autoplay = Array(payload.queue.dropFirst(boundary))
    }
}

// MARK: - RestoredSession

/// Value-type snapshot passed to actor-isolated callers — avoids exposing @Model across actor boundary.
nonisolated struct RestoredSession: Sendable {
    let queue: [DisplayableSong]
    let currentIndex: Int
    let currentPosition: TimeInterval
    let currentTrackDuration: TimeInterval
    let repeatMode: RepeatMode
    let originalQueueEndIndex: Int?
}
