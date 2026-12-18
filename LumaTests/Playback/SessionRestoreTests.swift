// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftSonic
import Testing
@testable import Luma

@Suite("Session restore", .serialized)
@MainActor
struct SessionRestoreTests {
    @Test(arguments: [false, true])
    func transportChangeInvalidatesAnUnfinishedSessionRestore(selectNewTrack: Bool) async throws {
        let engine = FakePlaybackEngine()
        let container = try AppContainer(inMemory: true, engine: engine)
        let resolver = HeldRestoreResolver()
        let config = ServerConfig(displayName: "Test", baseURL: "https://example.invalid", username: "test")
        container.serverState.activeServer = ServerSnapshot(from: config)
        let player = PlayerService(state: container.playerState, mediaResolver: resolver,
            serverService: container.serverService, sessionService: container.sessionService,
            artworkImageCache: container.artworkImageCache, lyricsService: container.lyricsService,
            libraryService: container.libraryService, cacheService: container.cacheService,
            downloadService: container.downloadService, cacheSettings: container.cacheSettings,
            streamingSettings: container.streamingSettings, replayGainSettings: container.replayGainSettings,
            crossfadeSettings: container.crossfadeSettings, gaplessSettings: container.gaplessSettings,
            toastService: container.toastService, statsService: container.statsService,
            listenBrainzService: container.listenBrainzService, engine: engine)
        let track = DisplayableSong(id: "a", title: "A")
        await container.sessionService.save(playerState: SessionPayload(currentIndex: 0, currentPosition: 45,
            queue: [track], currentTrack: track, repeatMode: .off),
            identity: PlaybackCheckpointIdentity(accountID: config.id, trackID: track.id, queueIndex: 0, revision: "fixture"))
        let restore = Task { await player.restoreSession() }
        try await waitUntil { resolver.pending != nil }
        let replacementURL = LumaTestResources.fixture("Fixtures/SilentMP3.mp3", sourceFile: #filePath)
        if selectNewTrack {
            resolver.followUpSource = .downloaded(replacementURL)
            try await player.play(tracks: [DisplayableSong(id: "b", title: "B")], startIndex: 0)
            #expect(await player.isRestoringSession == false)
        } else { await player.stop() }
        resolver.pending?.resume(returning: .downloaded(URL(fileURLWithPath: "/tmp/rc-restored.mp3")))
        resolver.pending = nil
        await restore.value
        #expect(await player.currentSource?.url == (selectNewTrack ? replacementURL : nil))
        #expect(await player.pendingRestoreInfo == nil)
        if selectNewTrack { #expect(container.playerState.currentTrack?.id == "b") }
        else {
            #expect(container.playerState.playbackState == .idle)
            #expect(container.playerState.currentTrack == nil)
        }
        await player.stop()
    }
}

@MainActor private final class HeldRestoreResolver: MediaResolverProtocol {
    var pending: CheckedContinuation<MediaSource, Never>?
    var followUpSource: MediaSource?
    func resolve(songId: String, serverId: UUID, song: DisplayableSong?) async throws -> MediaSource {
        if let followUpSource { return followUpSource }
        return await withCheckedContinuation { pending = $0 }
    }
    func resolveRadio(_ station: InternetRadioStation) async throws -> MediaSource { throw URLError(.unknown) }
}
