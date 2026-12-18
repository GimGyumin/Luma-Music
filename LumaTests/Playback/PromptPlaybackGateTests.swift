// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Testing
@testable import Luma

@Suite("Prompt playback gate")
struct PromptPlaybackGateTests {
    @Test func briefPlaybackCannotRearmPromptAndOverrideAutomaticStallRecovery() {
        var gate = PromptPlaybackGate()
        gate.reset(armed: true)
        let initial = gate.consume(position: 0)
        #expect(initial)
        for index in 0..<3_321 {
            // Even a transient playing/waiting pair from playImmediately must not
            // permit another command on the same buffer acquisition.
            gate.didStartPlaying()
            let repeated = gate.consume(position: Double(index) * 0.2)
            #expect(!repeated)
        }
        // Explicit seek/new item permits startup at an earlier media time.
        gate.reset(armed: true)
        let afterSeek = gate.consume(position: 2)
        #expect(afterSeek)
        gate.reset(armed: false)
        let afterStop = gate.consume(position: 2)
        #expect(!afterStop)
    }
}
