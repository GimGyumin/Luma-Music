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

final class ScriptedMediaResolver: MediaResolverProtocol {
    var resolveCount = 0
    var localSources: [String: URL] = [:]
    var operation: (() async throws -> MediaSource)?
    var recoveryOperation: ((CacheFormat) async throws -> MediaSource?)?
    func recoveryStream(song: DisplayableSong, serverID: UUID, format: CacheFormat) async throws -> MediaSource? {
        try await recoveryOperation?(format)
    }
    func resolve(songId: String, serverId: UUID, song: DisplayableSong?) async throws -> MediaSource {
        resolveCount += 1
        if let url = localSources[songId] { return .downloaded(url) }
        guard let operation else { throw URLError(.notConnectedToInternet) }
        return try await operation()
    }
    func resolveRadio(_ station: InternetRadioStation) async throws -> MediaSource { throw URLError(.unsupportedURL) }
}

@MainActor
final class PlaybackFixture {
    let engine = FakePlaybackEngine()
    let container: AppContainer
    let resolver = ScriptedMediaResolver()
    let library = SearchLibraryStub()
    let player: PlayerService
    let track = DisplayableSong(id: "audit-track", title: "Audit", duration: 180)
    init(playbackEngine: (any PlaybackEngine)? = nil, transitions: TrackTransitionSettings? = nil) throws {
        container = try AppContainer(inMemory: true, engine: engine)
        container.serverState.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "Audit", baseURL: "https://example.invalid", username: "audit"))
        player = PlayerService(state: container.playerState, mediaResolver: resolver,
            serverService: container.serverService, sessionService: container.sessionService,
            artworkImageCache: container.artworkImageCache, lyricsService: container.lyricsService,
            libraryService: library, cacheService: container.cacheService,
            downloadService: container.downloadService, cacheSettings: container.cacheSettings,
            streamingSettings: container.streamingSettings, replayGainSettings: container.replayGainSettings,
            crossfadeSettings: transitions ?? container.crossfadeSettings, gaplessSettings: container.gaplessSettings,
            toastService: container.toastService, statsService: container.statsService,
            listenBrainzService: container.listenBrainzService, engine: playbackEngine ?? engine)
        container.playerState.currentTrack = track
        container.playerState.queue = [track]
        container.playerState.duration = 180
        container.playerState.position = 60
        container.playerState.playbackState = .playing
        engine.progress = 60
        engine.state = .playing
    }
}


extension PlayerService {
    func installNativeSource(_ url: URL) {
        currentSource = .downloaded(url)
        systemPlayback.isActive = true
        systemEngine.start(url: url, headers: [:], generation: systemPlayback.generation,
                           position: 0, paused: true, reusingPlayer: false)
    }
    func installRemoteSource() {
        currentSource = .stream(URL(string: "https://example.invalid/audit.flac")!, customHeaders: [:])
    }
    func armProgressTask() {
        progressTask = Task { try? await Task.sleep(for: .seconds(60)) }
    }
}

@MainActor
final class HeldResult<Value: Sendable> {
    nonisolated let starts: AsyncStream<Void>
    private let events: AsyncStream<Void>.Continuation
    private var pending: CheckedContinuation<Value, Never>?
    init() { (starts, events) = AsyncStream.makeStream() }
    func value() async -> Value {
        await withCheckedContinuation { pending = $0; events.yield(()) }
    }
    func finish(_ value: Value) { pending?.resume(returning: value); pending = nil }
}

extension PlayerService {
    func armSegmentAndTasks() {
        listeningSession.segmentStart = Date().addingTimeInterval(-10)
        progressTask = Task { try? await Task.sleep(for: .seconds(60)) }
        playbackAcquisitionTask = Task { try? await Task.sleep(for: .seconds(60)) }
        cacheDownloadTask = Task { try? await Task.sleep(for: .seconds(60)) }
    }
}

extension PlayerService {
    func armUnresolvedSelection() { isTrackTransitionPending = true; transport.intent = .play }
}

extension PlayerService {
    func armRawStreamForSeek(_ url: URL) { currentSource = .stream(url, customHeaders: [:]) }
    func armTransportForSeek() { transport.intent = .play }
    func armSeekPolicy(target: Double, source: MediaSource) {
        transport.intent = .play
        currentSource = source
        seekState = .settling(target: target, deadline: Date().addingTimeInterval(30))
        seekRequestGeneration = 0
    }
    func bumpSeekGeneration() {
        seekRequestGeneration &+= 1
        seekState = .settling(target: 30, deadline: Date().addingTimeInterval(30))
    }
    func armPreparedNext(_ next: DisplayableSong, source: MediaSource) {
        transport.intent = .play
        currentSource = .stream(URL(string: "https://example.invalid/current.flac")!, customHeaders: [:])
        gaplessBridge.arm(next: next, source: source, epoch: playbackEpoch)
    }
}

extension PlayerService {
    func armFailedCache() {
        transport.intent = .play
        currentSource = .cached(URL(fileURLWithPath: "/tmp/luma-failed-cache.m4a"))
    }
}

extension PlayerService {
    func reservePendingSelection() { pendingSelectionCommand = transportCommandID }
}
