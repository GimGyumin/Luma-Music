// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation
import Foundation
import Testing
@testable import Luma

struct PCMTransitionRoutingTests {
    @Test(arguments: [(44_100.0, 1, true), (48_000.0, 2, true), (96_000.0, 2, false), (48_000.0, 6, false)])
    func readsActualLayout(_ input: (Double, Int, Bool)) throws {
        let (rate, channels, allowed) = input
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let tag: AudioChannelLayoutTag = switch channels {
        case 6: kAudioChannelLayoutTag_MPEG_5_1_A
        case 2: kAudioChannelLayoutTag_Stereo
        default: kAudioChannelLayoutTag_Mono
        }
        let layout = try #require(AVAudioChannelLayout(layoutTag: tag))
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64))
            pcm.frameLength = 64
            try file.write(from: pcm)
        }
        #expect(PCMTransitionFile.supportsMixing(at: url) == allowed)
    }

    @Test func invalidHeaderDoesNotEnterMixer() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("invalid audio".utf8).write(to: url)
        #expect(!PCMTransitionFile.supportsMixing(at: url))
    }

    @Test func repeatAllCanPrepareTheFirstTrack() {
        #expect(GaplessPolicy.nextIndex(current: 2, count: 3, repeatMode: .all) == 0)
        #expect(GaplessPolicy.nextIndex(current: 2, count: 3, repeatMode: .off) == nil)
        #expect(GaplessPolicy.nextIndex(current: 1, count: 3, repeatMode: .off) == 2)
        #expect(GaplessPolicy.nextIndex(current: 1, count: 3, repeatMode: .one) == nil)
        #expect(GaplessPolicy.nextIndex(current: 0, count: 1, repeatMode: .all) == nil)
        #expect(GaplessPolicy.nextIndex(current: -1, count: 0, repeatMode: .all) == nil)
    }

    @Test func missingAlbumIDsDoNotSuppressCrossfade() {
        #expect(!GaplessPolicy.isAlbumPair(currentAlbumId: "", currentTrackNumber: 1, nextAlbumId: "", nextTrackNumber: 2))
        #expect(!GaplessPolicy.isAlbumPair(currentAlbumId: "A", currentTrackNumber: 0, nextAlbumId: "A", nextTrackNumber: 1))
        #expect(GaplessPolicy.isAlbumPair(currentAlbumId: "A", currentTrackNumber: 1, nextAlbumId: "A", nextTrackNumber: 2))
    }
}
