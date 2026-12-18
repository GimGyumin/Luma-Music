// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// The playing session as `PlayerService` sees it: which occurrence a checkpoint belongs to, when one
/// may be written, and the periodic timer. `PlaybackSessionService` does the SwiftData work.
///
/// Restoring the queue into the player stays in `PlayerService`, because that is a transport command.
nonisolated final class PlaybackSessionStore: Sendable {
    /// A stopped or rebuilt engine reports about 0. That is not a listener's position and must never
    /// replace a real checkpoint; explicit stop and new-track saves go through `save`.
    static let minimumCheckpoint: TimeInterval = 0.25

    private let service: PlaybackSessionService
    private let scheduler = PlaybackCheckpointScheduler()
    /// Separates this launch's occurrences from those an earlier one saved.
    private let lifetimeID = UUID()

    init(service: PlaybackSessionService) {
        self.service = service
    }

    deinit { scheduler.stop() }

    static func isCheckpoint(_ position: TimeInterval) -> Bool {
        position.isFinite && position > minimumCheckpoint
    }

    func identity(accountID: UUID, trackID: String, queueIndex: Int, epoch: UInt64) -> PlaybackCheckpointIdentity {
        PlaybackCheckpointIdentity(accountID: accountID, trackID: trackID, queueIndex: queueIndex,
                                   revision: "\(lifetimeID.uuidString).\(epoch)")
    }

    // MARK: - Saving

    /// Saves the whole session. Nothing is written without an account and a current song.
    func save(_ payload: SessionPayload, accountID: UUID?, publication: PlaybackPublication) async {
        guard let accountID, let trackID = payload.currentTrack?.id else { return }
        let identity = identity(accountID: accountID, trackID: trackID, queueIndex: payload.currentIndex,
                                epoch: publication.context.epoch)
        await service.save(playerState: payload, identity: identity, publication: publication)
    }

    func saveCheckpoint(_ position: TimeInterval, accountID: UUID?, trackID: String?, queueIndex: Int,
                        publication: PlaybackPublication) async {
        guard Self.isCheckpoint(position), let accountID, let trackID else { return }
        let identity = identity(accountID: accountID, trackID: trackID, queueIndex: queueIndex,
                                epoch: publication.context.epoch)
        await service.savePosition(position, identity: identity, publication: publication)
    }

    func startCheckpoints(_ checkpoint: @escaping @Sendable () async -> Void) {
        scheduler.start(checkpoint: checkpoint)
    }

    func stopCheckpoints() { scheduler.stop() }

    // MARK: - Restoring

    func load(accountID: UUID) async -> RestoredSession? {
        await service.loadRestoredSession(accountID: accountID)
    }

    /// Copies an unowned queue from before accounts were tracked; the original row is kept.
    func copyLegacySession(to accountID: UUID, publication: PlaybackPublication) async -> Bool {
        await service.copyLegacySession(to: accountID, publication: publication)
    }
}

extension RestoredSession {
    /// A finished, non-repeating queue stays parked: the next play starts it over.
    nonisolated var isParkedAtQueueEnd: Bool {
        repeatMode == .off
            && currentIndex == queue.count - 1
            && currentTrackDuration > 0
            && currentPosition >= currentTrackDuration - 0.1
    }

    /// The queue to install. When autoplay is off, the suggestions after the listener's own songs
    /// are dropped, but never the current song.
    nonisolated func installedQueue(allowsAutoExtend: Bool) -> (songs: [DisplayableSong], originalEndIndex: Int?) {
        guard !allowsAutoExtend, let boundary = originalQueueEndIndex else { return (queue, originalQueueEndIndex) }
        return (Array(queue.prefix(max(boundary, currentIndex + 1))), nil)
    }
}
