// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Testing
@testable import Luma

@Suite("Crossfade prefetcher")
struct CrossfadePrefetcherTests {
    private func makePrefetcher() -> CrossfadePrefetcher {
        CrossfadePrefetcher(session: URLSession(configuration: .ephemeral))
    }

    // MARK: - Policy

    @Test(arguments: [
        (fade: 0.0, remaining: 0.0, expected: false),
        (fade: 0, remaining: 100, expected: false),
        (fade: 3, remaining: 2, expected: true),
        (fade: 5, remaining: 20, expected: true),
        (fade: 5, remaining: 20.5, expected: false)
    ])
    func schedulesOnlyInsideTheLeadWindow(fade: Double, remaining: Double, expected: Bool) {
        #expect(CrossfadePrefetcher.shouldSchedule(crossfadeDuration: fade, remaining: remaining) == expected)
    }

    @Test(arguments: [
        (limited: false, cellular: false, expected: true),
        (limited: false, cellular: true, expected: true),
        (limited: true, cellular: false, expected: false),
        (limited: true, cellular: true, expected: true)
    ])
    func limitedNetworksNeedTheOptIn(limited: Bool, cellular: Bool, expected: Bool) {
        #expect(CrossfadePrefetcher.mayTransfer(isLimited: limited, allowCellular: cellular) == expected)
        // The whole-track automatic download follows the same cost rule.
        #expect(PlayerService.shouldAllowAutomaticDownload(isLimited: limited, allowCellular: cellular) == expected)
    }

    // MARK: - Ownership

    @Test func finishingReleasesTheSlotButKeepsTheTrackMarked() async {
        let prefetcher = makePrefetcher()
        let current = await generation(startedBy: prefetcher)
        #expect(prefetcher.isScheduled)
        #expect(prefetcher.isTransferring)

        prefetcher.finish(generation: current)
        #expect(!prefetcher.isTransferring)
        #expect(prefetcher.isScheduled, "one track asks for its successor once")
    }

    @Test func cancellingStopsTheWorkAndAllowsANewRequest() async {
        let prefetcher = makePrefetcher()
        let cancelled = await withCheckedContinuation { continuation in
            prefetcher.start { _ in
                // Returns early only when the task is cancelled.
                try? await Task.sleep(for: .seconds(60))
                continuation.resume(returning: Task.isCancelled)
            }
            prefetcher.cancel()
        }
        #expect(cancelled)
        #expect(!prefetcher.isScheduled)
        #expect(!prefetcher.isTransferring)
    }

    @Test func aLateCompletionCannotReleaseANewerTransfer() async {
        let prefetcher = makePrefetcher()
        let first = await generation(startedBy: prefetcher)
        prefetcher.cancel()
        let second = await generation(startedBy: prefetcher)
        #expect(first != second)

        prefetcher.finish(generation: first)
        #expect(prefetcher.isTransferring)
        prefetcher.finish(generation: second)
        #expect(!prefetcher.isTransferring)
    }

    private func generation(startedBy prefetcher: CrossfadePrefetcher) async -> UInt64 {
        await withCheckedContinuation { continuation in
            prefetcher.start { continuation.resume(returning: $0) }
        }
    }
}
