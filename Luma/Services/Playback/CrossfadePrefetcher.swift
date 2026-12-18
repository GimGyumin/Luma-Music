// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Owns the one background copy of the next song that a crossfade may need.
///
/// `PlayerService` decides *what* to copy; this type decides whether a copy may start, remembers
/// that one was requested for the current track, and fences late completions. It is deliberately
/// not an actor: `PlayerService` owns the only reference, and cancelling has to take effect in the
/// same step as the transport command that caused it.
nonisolated final class CrossfadePrefetcher {
    /// Head start ahead of the fade window, so the file can land in the cache in time.
    static let leadTime: TimeInterval = 15

    let session: URLSession
    /// A copy was requested for the current track. Stays true after it ends, so one track asks once.
    private(set) var isScheduled = false
    private var transfer: Task<Void, Never>?
    private var generation: UInt64 = 0

    /// True only while the copy is running. Quality upgrades read this as "a transfer is competing".
    var isTransferring: Bool { transfer != nil }

    init(session: URLSession) {
        self.session = session
    }

    deinit {
        transfer?.cancel()
        session.invalidateAndCancel()
    }

    /// Starts `work` and hands it the generation it must pass back to `finish(generation:)`.
    func start(_ work: @escaping @Sendable (_ generation: UInt64) async -> Void) {
        transfer?.cancel()
        generation &+= 1
        isScheduled = true
        let current = generation
        transfer = Task(priority: .utility) { await work(current) }
    }

    /// Releases the in-flight slot. A completion from before a cancel or a newer start is ignored.
    func finish(generation finished: UInt64) {
        guard finished == generation else { return }
        transfer = nil
    }

    func cancel() {
        generation &+= 1
        transfer?.cancel()
        transfer = nil
        isScheduled = false
    }

    static func shouldSchedule(crossfadeDuration: TimeInterval, remaining: TimeInterval) -> Bool {
        crossfadeDuration > 0 && remaining <= crossfadeDuration + leadTime
    }

    /// The copy is optional traffic: a limited (metered or constrained) network needs the opt-in.
    static func mayTransfer(isLimited: Bool, allowCellular: Bool) -> Bool {
        !isLimited || allowCellular
    }
}
