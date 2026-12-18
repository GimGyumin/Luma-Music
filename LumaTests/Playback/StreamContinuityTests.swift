// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation
import Testing
@testable import Luma

@Suite("Stall-only adaptive delivery", .serialized)
struct StreamContinuityTests {
    @Test func continuousWaitingAndClockEvidenceAreBothRequired() {
        var m = PlaybackStallMonitor()
        m.threshold = StreamContinuityPolicy.playbackStallThreshold
        for i in 0..<10 {
            let result = m.observe(mediaTime: Double(i), now: Double(i), cannotPlay: true, isSeeking: false)
            #expect(!result)
        }
        for t in [10.0, 14.99] {
            let result = m.observe(mediaTime: 9, now: t, cannotPlay: true, isSeeking: false)
            #expect(!result)
        }
        let sustained = m.observe(mediaTime: 9, now: 15, cannotPlay: true, isSeeking: false)
        #expect(sustained)
        let resumed = m.observe(mediaTime: 9.2, now: 15.2, cannotPlay: false, isSeeking: false)
        #expect(!resumed)
        for i in 16...26 {
            let result = m.observe(mediaTime: 9.2, now: Double(i), cannotPlay: i < 20, isSeeking: i < 20)
            #expect(!result)
        }
    }

    @Test func requestedAndTargetStreamFormatsFollowThePresetNotTheSpeed() {
        func stream(_ query: String, jellyfin: JellyfinPlaybackContext? = nil,
                    method: JellyfinPlayMethod? = nil) -> MediaSource {
            let context = jellyfin ?? method.map {
                JellyfinPlaybackContext(itemID: "i", mediaSourceID: nil, playSessionID: nil, playMethod: $0)
            }
            return .stream(URL(string: "https://music.example/rest/stream?id=1&\(query)")!, customHeaders: [:], jellyfin: context)
        }
        #expect(StreamContinuityPolicy.requestedStreamFormat(stream("format=raw")) == .flacOriginal)
        #expect(StreamContinuityPolicy.requestedStreamFormat(stream("format=aac&maxBitRate=256")) == .aac256)
        #expect(StreamContinuityPolicy.requestedStreamFormat(stream("format=aac&maxBitRate=128")) == .aac128)
        #expect(StreamContinuityPolicy.requestedStreamFormat(stream("format=opus&maxBitRate=128")) == .opus_128)
        #expect(StreamContinuityPolicy.requestedStreamFormat(stream("audiocodec=aac&AudioBitRate=128000")) == .aac128)
        #expect(StreamContinuityPolicy.requestedStreamFormat(stream("Static=true")) == .flacOriginal)
        #expect(StreamContinuityPolicy.requestedStreamFormat(
            .stream(URL(string: "https://music.example/hls.m3u8")!, customHeaders: [:])) == nil)
        #expect(StreamContinuityPolicy.requestedStreamFormat(stream("", method: .directPlay)) == .flacOriginal)
        #expect(StreamContinuityPolicy.requestedStreamFormat(
            .cached(URL(fileURLWithPath: "/tmp/a.m4a"))) == nil)
        #expect(StreamContinuityPolicy.isPolicySelectable(stream("format=raw")))
        #expect(!StreamContinuityPolicy.isPolicySelectable(stream("", method: .directPlay)))
        #expect(StreamContinuityPolicy.isPolicySelectable(stream("audiocodec=aac&AudioBitRate=128000", method: .transcode)))
        #expect(!StreamContinuityPolicy.isPolicySelectable(.cached(URL(fileURLWithPath: "/tmp/a.flac"))))

        #expect(StreamContinuityPolicy.targetStreamFormat(
            configured: .flacOriginal, sourceBitRateKbps: 1_411, ceiling: nil, isLimited: true,
            preserveBitstream: false) == .flacOriginal)
        #expect(StreamContinuityPolicy.targetStreamFormat(
            configured: .aac256, sourceBitRateKbps: 1_411, ceiling: nil, isLimited: true,
            preserveBitstream: false) == .aac256)
        #expect(StreamContinuityPolicy.targetStreamFormat(
            configured: .matchStream, sourceBitRateKbps: 1_411, ceiling: nil, isLimited: true,
            preserveBitstream: false) == .aac256)
        #expect(StreamContinuityPolicy.targetStreamFormat(
            configured: .matchStream, sourceBitRateKbps: 1_411, ceiling: nil, isLimited: false,
            preserveBitstream: false) == .flacOriginal)
        #expect(StreamContinuityPolicy.targetStreamFormat(
            configured: .flacOriginal, sourceBitRateKbps: 1_411, ceiling: nil, isLimited: true,
            preserveBitstream: true) == .flacOriginal)
        #expect(StreamContinuityPolicy.targetStreamFormat(
            configured: .matchStream, sourceBitRateKbps: 1_411, ceiling: .aac128, isLimited: false,
            preserveBitstream: false) == .aac128)
    }

    @Test func verifiedLadderRespectsTargetSourceAndMix() {
        #expect(StreamContinuityPolicy.target(.flacOriginal, ceiling: nil) == .flacOriginal)
        #expect(StreamContinuityPolicy.target(.aac128, ceiling: .aac256) == .aac128)
        #expect(StreamContinuityPolicy.fallback(target: .flacOriginal, currentKbps: 1411, protectedMix: false) == .aac256)
        #expect(StreamContinuityPolicy.fallback(target: .aac256, currentKbps: 256, protectedMix: false) == .aac128)
        #expect(StreamContinuityPolicy.fallback(target: .aac128, currentKbps: 96, protectedMix: false) == nil)
        #expect(StreamContinuityPolicy.fallback(target: .matchStream, currentKbps: nil, protectedMix: false) == nil)
        #expect(StreamContinuityPolicy.fallback(target: .flacOriginal, currentKbps: 900, protectedMix: true) == nil)
        #expect(PlaybackNetworkPath(online: true, wifi: true, cellular: false, expensive: false, constrained: true).usesCellularQuality)
    }

    @MainActor @Test func failedDecoderAtZeroRetainsSameCheckpointForUIAndRetry() async throws {
        let f = try PlaybackFixture()
        f.container.playerState.position = 60
        f.engine.progress = 0
        let context = await f.player.playbackContext
        await f.player.finishPlaybackFailure(.timeout, context: context)
        #expect(await f.player.pendingRestoreInfo?.seekTime == 60)
        #expect(f.container.playerState.position == 60)
        await f.player.stop()
    }
}
