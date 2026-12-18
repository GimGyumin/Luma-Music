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
@Suite("Delivery labels follow the audio actually played", .serialized)
struct DeliveryLabelTests {
    @Test func originalLossyCodecDoesNotBecomeTranscoded() async throws {
        let f = try PlaybackFixture()
        let url = LumaTestResources.fixture("Fixtures/SilentMP3.mp3", sourceFile: #filePath)
        await f.player.installNativeSource(url)
        let id = try #require(f.player.systemEngine.observedItemID)
        let generation = await f.player.systemPlayback.generation
        await f.player.handleSystemEngineEvent(.codec(generation, id, "MP3"))
        #expect(!f.container.playerState.isDeliveringTranscodedAudio)
        await f.player.stop()
    }

    @Test func lossyLocalBytesHideLosslessCatalogBadge() async throws {
        let f = try PlaybackFixture()
        f.container.playerState.currentTrack = DisplayableSong(id: "flac-master", title: "Master",
            duration: 180, audioFormat: "flac", bitDepth: 24, samplingRate: 96_000)
        let url = LumaTestResources.fixture("Fixtures/SilentAAC.adts", sourceFile: #filePath)
        await f.player.installNativeSource(url)
        let id = try #require(f.player.systemEngine.observedItemID)
        let generation = await f.player.systemPlayback.generation
        await f.player.handleSystemEngineEvent(.codec(generation, id, "AAC"))
        #expect(f.container.playerState.isDeliveringTranscodedAudio)
        await f.player.stop()
    }
}
