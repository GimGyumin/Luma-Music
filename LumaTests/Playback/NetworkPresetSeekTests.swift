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
@Suite("Network preset and seek policy", .serialized)
struct NetworkPresetSeekTests {
    @Test func networkPresetAppliesOnSeekButNotOnCurrentPlayback() async throws {
        let f = try PlaybackFixture()
        let raw = URL(string: "https://example.invalid/rest/stream?id=policy&format=raw")!
        let aac = URL(string: "https://example.invalid/rest/stream?id=policy&format=aac&maxBitRate=256")!
        f.container.streamingSettings.wifiFormat = .flacOriginal
        f.container.streamingSettings.cellularFormat = .aac256
        f.container.serverState.isCellularConnection = true
        f.container.serverState.isExpensive = true
        f.container.playerState.currentTrack = DisplayableSong(id: "policy", title: "Policy", duration: 180,
            audioFormat: "flac", bitRate: 1_411, bitDepth: 16, samplingRate: 44_100, channelCount: 2)
        await f.player.armSeekPolicy(target: 30, source: .stream(raw, customHeaders: [:]))
        f.resolver.operation = { .stream(aac, customHeaders: [:]) }
        let applied = await f.player.alignStreamQualityForSeek(context: await f.player.playbackContext, target: 30)
        #expect(applied)
        #expect(f.resolver.resolveCount == 1)
        #expect(await f.player.currentSource?.url == aac)

        // Already matching: another seek must not issue a request or replace the source.
        await f.player.armSeekPolicy(target: 40, source: .stream(aac, customHeaders: [:]))
        let again = await f.player.alignStreamQualityForSeek(context: await f.player.playbackContext, target: 40)
        #expect(!again)
        #expect(f.resolver.resolveCount == 1)
        await f.player.stop()
    }

    @Test func failedOrSupersededSeekPolicyKeepsThePlayableStream() async throws {
        let f = try PlaybackFixture()
        let raw = URL(string: "https://example.invalid/rest/stream?id=keep&format=raw")!
        f.container.streamingSettings.cellularFormat = .aac256
        f.container.serverState.isCellularConnection = true
        f.container.playerState.currentTrack = DisplayableSong(id: "keep", title: "Keep", duration: 180,
            audioFormat: "flac", bitRate: 1_411)
        await f.player.armSeekPolicy(target: 30, source: .stream(raw, customHeaders: [:]))
        f.resolver.operation = { throw URLError(.timedOut) }
        let failed = await f.player.alignStreamQualityForSeek(context: await f.player.playbackContext, target: 30)
        #expect(!failed)
        #expect(await f.player.currentSource?.url == raw)

        let held = HeldResult<MediaSource>()
        f.resolver.operation = { await held.value() }
        await f.player.armSeekPolicy(target: 30, source: .stream(raw, customHeaders: [:]))
        let pending = Task { await f.player.alignStreamQualityForSeek(context: await f.player.playbackContext, target: 30) }
        for await _ in held.starts { break }
        await f.player.bumpSeekGeneration()
        held.finish(.stream(URL(string: "https://example.invalid/aac")!, customHeaders: [:]))
        #expect(await pending.value == false)
        #expect(await f.player.currentSource?.url == raw)
        await f.player.stop()
    }

    @Test func cachedSeekIgnoresNetworkPresetAndKeepsLocalAudio() async throws {
        let f = try PlaybackFixture()
        let cached = FileManager.default.temporaryDirectory.appendingPathComponent("policy-cached.flac")
        f.container.streamingSettings.cellularFormat = .aac256
        f.container.serverState.isCellularConnection = true
        await f.player.armSeekPolicy(target: 30, source: .cached(cached))
        let applied = await f.player.alignStreamQualityForSeek(context: await f.player.playbackContext, target: 30)
        #expect(!applied)
        #expect(f.resolver.resolveCount == 0)
        await f.player.stop()
    }

    @Test func seekAfterNetworkChangeUsesTheNewPreset() async throws {
        let f = try PlaybackFixture()
        let raw = URL(string: "https://example.invalid/rest/stream?id=seek&format=raw")!
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("seek-policy-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000 * 30))
        buffer.frameLength = 8_000 * 30
        try AVAudioFile(forWriting: wav, settings: format.settings).write(from: buffer)

        f.container.streamingSettings.cellularFormat = .aac256
        f.container.serverState.isCellularConnection = true
        f.container.playerState.currentTrack = DisplayableSong(id: "seek", title: "Seek", duration: 30,
            audioFormat: "flac", bitRate: 1_411, bitDepth: 16, samplingRate: 44_100, channelCount: 2)
        f.container.playerState.duration = 30
        f.container.playerState.playbackState = .playing
        await f.player.armRawStreamForSeek(raw)
        f.resolver.operation = { .cached(wav) }
        await f.player.armTransportForSeek()
        await f.player.seek(to: 5)
        #expect(f.resolver.resolveCount == 1)
        #expect(await f.player.currentSource?.url == wav)
        await f.player.stop()
    }

    @Test func rapidWidgetChangesPersistTheFinalValue() async throws {
        let f = try PlaybackFixture()
        let suite = "audit-widget-\(UUID())"
        let storage = try #require(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let widget = WidgetSyncService(modelContainer: f.container.modelContainer, artworkCache: f.container.artworkImageCache,
            coversDirectory: FileManager.default.temporaryDirectory,
            serverState: f.container.serverState, storage: storage)
        await widget.onPlayStateChanged(isPlaying: false, currentSong: f.track)
        await widget.onPlayStateChanged(isPlaying: true, currentSong: f.track)
        func state() throws -> SharedNowPlayingState {
            let data = try #require(storage.data(forKey: SharedStorageKey.nowPlayingState.rawValue))
            return try JSONDecoder().decode(SharedNowPlayingState.self, from: data)
        }
        #expect(try state().isPlaying)
        // A track that is playing is also the newest recently played item.
        let recentData = try #require(storage.data(forKey: SharedStorageKey.recentlyPlayedItems.rawValue))
        #expect(try JSONDecoder().decode([SharedTrackInfo].self, from: recentData).first?.id == f.track.id)
        // Launch and termination clear a stale "playing" state.
        await widget.markPlaybackStopped()
        #expect(try state().isPlaying == false)
        #expect(try state().track?.id == f.track.id)
    }

    @Test func pathFlapsRetainPreparedNextTrackEvenWhenTheNewPreferenceIsLossy() async throws {
        let f = try PlaybackFixture()
        let next = DisplayableSong(id: "next-flac", title: "Next", audioFormat: "flac",
                                   bitRate: 1_411, bitDepth: 16, samplingRate: 44_100)
        await f.player.armPreparedNext(next, source: .stream(
            URL(string: "https://example.invalid/next.flac")!, customHeaders: [:]))
        f.container.streamingSettings.wifiFormat = .matchStream
        f.container.streamingSettings.cellularFormat = .aac128
        f.container.serverState.isCellularConnection = true
        f.container.serverState.isExpensive = true
        f.container.serverState.measuredBytesPerSecond = nil
        let cell = PlaybackNetworkPath(online: true, wifi: false, cellular: true,
                                       expensive: true, constrained: false)
        f.container.serverState.playbackNetworkPath = cell
        await f.player.handleNetworkPathChange(cell)
        let wifi = PlaybackNetworkPath(online: true, wifi: true, cellular: false, expensive: false, constrained: false)
        let offline = PlaybackNetworkPath(online: false, wifi: false, cellular: false, expensive: false, constrained: false)
        for path in [wifi, offline, cell, wifi, cell] {
            f.container.serverState.playbackNetworkPath = path
            await f.player.handleNetworkPathChange(path)
            #expect(await f.player.gaplessBridge.next?.id == next.id)
            #expect(await f.player.gaplessBridge.source?.url.lastPathComponent == "next.flac")
        }
        #expect(f.resolver.resolveCount == 0)
        await f.player.stop()
    }

    @Test func explicitLosslessKeepsThePreparedNextTrackOnCellular() async throws {
        let f = try PlaybackFixture()
        let next = DisplayableSong(id: "next-flac", title: "Next", audioFormat: "flac",
                                   bitRate: 1_411, bitDepth: 16, samplingRate: 44_100)
        await f.player.armPreparedNext(next, source: .stream(
            URL(string: "https://example.invalid/next.flac")!, customHeaders: [:]))
        f.container.streamingSettings.cellularFormat = .flacOriginal
        f.container.serverState.isCellularConnection = true
        f.container.serverState.isExpensive = true
        f.container.serverState.measuredBytesPerSecond = nil
        let cell = PlaybackNetworkPath(online: true, wifi: false, cellular: true,
                                       expensive: true, constrained: false)
        f.container.serverState.playbackNetworkPath = cell
        await f.player.handleNetworkPathChange(cell)
        #expect(await f.player.gaplessBridge.next?.id == next.id)
        await f.player.stop()
    }
}
