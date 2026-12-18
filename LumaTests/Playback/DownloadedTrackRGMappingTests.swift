// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

@Suite("DownloadedTrack → DisplayableSong ReplayGain mapping")
@MainActor
struct DownloadedTrackRGMappingTests {

    /// The six ReplayGain columns stored on a download, in a fixed order:
    /// track gain, track peak, album gain, album peak, base gain, fallback gain.
    private struct GainColumns {
        var trackGain: Double?
        var trackPeak: Double?
        var albumGain: Double?
        var albumPeak: Double?
        var baseGain: Double?
        var fallbackGain: Double?

        var ordered: [Double?] {
            [trackGain, trackPeak, albumGain, albumPeak, baseGain, fallbackGain]
        }
    }

    private func download(carrying gains: GainColumns) -> DownloadedTrack {
        DownloadedTrack(
            songId: "s1",
            serverId: .init(),
            filePath: "test/s1.mp3",
            fileSize: 1000,
            mimeType: "audio/mpeg",
            title: "Test Track",
            replayGainTrackGain: gains.trackGain,
            replayGainTrackPeak: gains.trackPeak,
            replayGainAlbumGain: gains.albumGain,
            replayGainAlbumPeak: gains.albumPeak,
            replayGainBaseGain: gains.baseGain,
            replayGainFallbackGain: gains.fallbackGain
        )
    }

    /// Reads the same six columns back off the display model, in the same order.
    private func gainColumns(of song: DisplayableSong) -> [Double?] {
        [
            song.replayGainTrackGain,
            song.replayGainTrackPeak,
            song.replayGainAlbumGain,
            song.replayGainAlbumPeak,
            song.replayGainBaseGain,
            song.replayGainFallbackGain
        ]
    }

    @Test("all six RG values map through to DisplayableSong")
    func allFieldsMapThrough() {
        let stored = GainColumns(
            trackGain: -6.5,
            trackPeak: 0.9,
            albumGain: -5.0,
            albumPeak: 0.85,
            baseGain: 1.0,
            fallbackGain: -4.0
        )
        let mapped = gainColumns(of: DisplayableSong(from: download(carrying: stored)))
        #expect(mapped == stored.ordered)
        #expect(mapped == [-6.5, 0.9, -5.0, 0.85, 1.0, -4.0])
    }

    @Test("nil RG values (pre-RG downloads) all map to nil — graceful, no crash")
    func nilFieldsRemainNil() {
        let mapped = gainColumns(of: DisplayableSong(from: download(carrying: GainColumns())))
        #expect(mapped.count == 6)
        #expect(mapped.allSatisfy { $0 == nil })
    }
}
