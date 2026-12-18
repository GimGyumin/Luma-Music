// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Synchronization

nonisolated struct DownloadActivity: Sendable {
    struct Transfer: Equatable, Sendable {
        var received: Int64 = 0
        var total: Int64?

        var fraction: Double {
            guard let total, total > 0 else { return 0 }
            return min(1, max(0, Double(received) / Double(total)))
        }
    }

    var transfers: [String: Transfer] = [:]
    var pendingByAlbum: [String: Set<String>] = [:]

    func albumProgress(songIDs: [String], completed: Set<String>) -> Double {
        let ids = Set(songIDs)
        guard !ids.isEmpty else { return 0 }
        let finished = ids.intersection(completed)
        if finished == ids { return 1 }
        let transferred = ids.subtracting(finished).reduce(0.0) { sum, id in
            sum + (transfers[id]?.fraction ?? 0)
        }
        return min(0.99, (Double(finished.count) + transferred) / Double(ids.count))
    }
}

/// Observes the download engine without changing task ownership or scheduling.
nonisolated final class DownloadActivityFeed: Sendable {
    private struct State {
        var byServer: [UUID: DownloadActivity] = [:]
        var attempts: [UUID: [String: UUID]] = [:]
        var albumAttempts: [UUID: [String: UUID]] = [:]
        var observers: [UUID: [UUID: AsyncStream<DownloadActivity>.Continuation]] = [:]
    }

    private let state = Mutex(State())

    func stream(for server: UUID) -> AsyncStream<DownloadActivity> {
        let id = UUID()
        let (stream, observer) = AsyncStream<DownloadActivity>.makeStream(bufferingPolicy: .bufferingNewest(1))
        observer.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.observers[server]?.removeValue(forKey: id) }
        }
        state.withLock {
            $0.observers[server, default: [:]][id] = observer
            observer.yield($0.byServer[server] ?? DownloadActivity())
        }
        return stream
    }

    func begin(_ song: String, server: UUID) -> UUID {
        let attempt = UUID()
        state.withLock {
            $0.attempts[server, default: [:]][song] = attempt
            $0.byServer[server, default: .init()].transfers[song] = .init()
            publish($0, server: server)
        }
        return attempt
    }

    func update(_ song: String, server: UUID, attempt: UUID, received: Int64, total: Int64?) {
        state.withLock {
            guard $0.attempts[server]?[song] == attempt else { return }
            let value = DownloadActivity.Transfer(received: received, total: total)
            guard $0.byServer[server]?.transfers[song] != value else { return }
            $0.byServer[server, default: .init()].transfers[song] = value
            publish($0, server: server)
        }
    }

    func restore(_ song: String, server: UUID, attempt: UUID, received: Int64, total: Int64?) {
        state.withLock {
            guard $0.attempts[server]?[song] == nil else { return }
            $0.attempts[server, default: [:]][song] = attempt
            $0.byServer[server, default: .init()].transfers[song] = .init(received: received, total: total)
            publish($0, server: server)
        }
    }

    func end(_ song: String, server: UUID, attempt: UUID) {
        state.withLock {
            guard $0.attempts[server]?[song] == attempt else { return }
            $0.attempts[server]?.removeValue(forKey: song)
            $0.byServer[server]?.transfers.removeValue(forKey: song)
            publish($0, server: server)
        }
    }

    func beginAlbum(_ album: String, server: UUID, pending: Set<String>) -> UUID {
        let attempt = UUID()
        state.withLock {
            $0.albumAttempts[server, default: [:]][album] = attempt
            $0.byServer[server, default: .init()].pendingByAlbum[album] = pending
            publish($0, server: server)
        }
        return attempt
    }

    func endAlbum(_ album: String, server: UUID, attempt: UUID) {
        state.withLock {
            guard $0.albumAttempts[server]?[album] == attempt else { return }
            $0.albumAttempts[server]?.removeValue(forKey: album)
            $0.byServer[server]?.pendingByAlbum.removeValue(forKey: album)
            publish($0, server: server)
        }
    }

    func dequeue(_ song: String, from album: String, server: UUID, attempt: UUID) {
        state.withLock {
            guard $0.albumAttempts[server]?[album] == attempt else { return }
            $0.byServer[server]?.pendingByAlbum[album]?.remove(song)
            publish($0, server: server)
        }
    }

    private func publish(_ state: State, server: UUID) {
        guard let observers = state.observers[server], let activity = state.byServer[server] else { return }
        for observer in observers.values { observer.yield(activity) }
    }
}
