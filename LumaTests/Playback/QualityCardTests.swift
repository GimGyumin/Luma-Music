// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Testing
@testable import Luma

@MainActor
struct QualityCardTests {
    private let cd = AudioQualityKind.lossless(bitDepth: 16, sampleRate: 44_100, formatLabel: "FLAC")
    private let hiRes = DisplayableSong(id: "s", title: "S", duration: 60, audioFormat: "flac",
                                        bitDepth: 24, samplingRate: 96_000)

    @Test func offersHiResOnlyAboveTheDeliveredQuality() {
        #expect(PlaybackQualityPresentation.betterAvailable(than: cd, catalog: hiRes) != nil)
        let delivered = AudioQualityKind.hiResLossless(bitDepth: 24, sampleRate: 96_000, formatLabel: "FLAC")
        #expect(PlaybackQualityPresentation.betterAvailable(than: delivered, catalog: hiRes) == nil)
        let plain = DisplayableSong(id: "c", title: "C", duration: 60, audioFormat: "flac",
                                    bitDepth: 16, samplingRate: 44_100)
        #expect(PlaybackQualityPresentation.betterAvailable(than: cd, catalog: plain) == nil)
    }

    @Test func labelWaitsForPlaybackAndFollowsTheVisibleSong() {
        let state = PlayerState()
        state.currentTrack = hiRes
        state.playbackState = .loading
        PlaybackQualityPresentation.decide(state, decodedCodec: nil)
        #expect(PlaybackQualityPresentation.quality(for: state) == nil)
        state.playbackState = .playing
        PlaybackQualityPresentation.decide(state, decodedCodec: "FLAC")
        #expect(PlaybackQualityPresentation.quality(for: state) == AudioQualityClassifier.classify(hiRes))
        // Buffering keeps the decided label.
        state.playbackState = .loading
        #expect(PlaybackQualityPresentation.quality(for: state) != nil)
        // Another song never shows the previous decision.
        state.currentTrack = DisplayableSong(id: "next", title: "N", duration: 60, audioFormat: "flac")
        #expect(PlaybackQualityPresentation.quality(for: state) == nil)
    }

    @Test func lossyBytesNeverShowALosslessLabel() {
        let state = PlayerState()
        state.currentTrack = hiRes
        state.playbackState = .playing
        PlaybackQualityPresentation.decide(state, decodedCodec: "AAC")
        #expect(PlaybackQualityPresentation.quality(for: state) == nil)
        state.isDeliveringTranscodedAudio = true
        PlaybackQualityPresentation.decide(state, decodedCodec: nil)
        #expect(PlaybackQualityPresentation.quality(for: state) == nil)
    }
}
