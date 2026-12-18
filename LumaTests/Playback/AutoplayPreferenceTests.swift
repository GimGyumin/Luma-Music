// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import AVFoundation
import AudioStreaming
import SwiftData
import SwiftSonic
import Testing
@testable import Luma

@MainActor
@Suite("Autoplay preference", .serialized)
struct AutoplayPreferenceTests {
    @Test func disablingAutoplayWhilePlayingAPreviousSuggestionKeepsManualSongs() async throws {
        let fixture = try PlaybackFixture()
        let key = PlayerService.autoExtendUserDefaultsKey
        let oldSetting = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(oldSetting, forKey: key) }
        let state = fixture.container.playerState
        let played = DisplayableSong(id: "played", title: "Played", duration: 180)
        let suggested = DisplayableSong(id: "suggested", title: "Suggested", duration: 180)
        let manual = DisplayableSong(id: "manual", title: "Manual", duration: 180)
        state.queue = [played, fixture.track, suggested]
        state.currentIndex = 1
        state.originalQueueEndIndex = 1
        state.isAutoExtendEnabled = true
        await fixture.player.appendToQueue([manual])
        await fixture.player.setAutoExtendEnabled(false)
        #expect(state.queue == [played, fixture.track, manual])
        #expect(state.currentIndex == 1)
        #expect(state.originalQueueEndIndex == nil)
        await fixture.player.clearQueueHistory()
        #expect(state.queue == [fixture.track, manual])
        #expect(state.currentIndex == 0)
        await fixture.player.stop()
    }

    @Test func disabledAutoplayNeverFetchesOrChangesPreference() async throws {
        let f = try PlaybackFixture()
        var fetches = 0
        f.library.backfillOperation = { fetches += 1; return [] }
        f.container.playerState.isAutoExtendEnabled = false
        try await f.player.skipToNext()
        #expect(fetches == 0)
        #expect(!f.container.playerState.isAutoExtendEnabled)
        #expect(f.container.playerState.playbackState == .paused)
        await f.player.stop()
    }

    @Test func migrationReadFailureDoesNotMarkCompletion() throws {
        let source = try ModelContainer.luma(inMemory: true)
        let target = try ModelContainer.listening(inMemory: true)
        let suite = "audit-migration-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        AppContainer.migratePlaybackEventsIfNeeded(from: source, to: target, defaults: defaults,
            fetch: { _ in throw CocoaError(.fileReadNoPermission) })
        #expect(!defaults.bool(forKey: "luma.listeningEventsMigrated.v1"))
        AppContainer.migratePlaybackEventsIfNeeded(from: source, to: target, defaults: defaults)
        #expect(defaults.bool(forKey: "luma.listeningEventsMigrated.v1"))
    }
}
