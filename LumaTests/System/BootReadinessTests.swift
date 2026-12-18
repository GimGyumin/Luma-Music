// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@MainActor
struct BootReadinessTests {
    @Test func cancelReleasesOnlyThatWaiterBeforeItsTimeout() async {
        let gate = BootReadiness()
        let (started, signal) = AsyncStream<Void>.makeStream()
        defer { signal.finish() }
        let cancelled = Task {
            signal.yield()
            await gate.wait(timeout: .seconds(3))
        }
        let remaining = Task { await gate.wait(timeout: .seconds(3)) }
        var events = started.makeAsyncIterator()
        await events.next()
        let start = ContinuousClock.now
        cancelled.cancel()
        await cancelled.value
        #expect(start.duration(to: .now) < .seconds(2))
        #expect(!gate.isReady)
        gate.markReady()
        await remaining.value
        #expect(gate.isReady)
    }

    @Test func timeoutDoesNotPublishReadiness() async {
        let gate = BootReadiness()
        await gate.wait(timeout: .milliseconds(5))
        #expect(!gate.isReady)
        gate.markReady()
        gate.reset()
        #expect(!gate.isReady)
    }
}
