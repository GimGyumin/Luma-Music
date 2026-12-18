// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Testing
import Foundation
import SwiftSonic
@testable import Luma

@Suite("AudioQualityClassifier")
struct AudioQualityClassifierTests {
    @Test("Multichannel has its own album and playback label")
    func multichannelLabel() {
        let song = DisplayableSong(id: "surround", title: "Music", audioFormat: "flac", channelCount: 6)
        #expect(AudioQualityClassifier.classify(song) == .multichannel(channels: 6, codec: nil))
        #expect(AudioQualityClassifier.bestQuality(in: [song]) == .multichannel(channels: 6, codec: nil))
        #expect(AudioQualityClassifier.isSpatialOrMultichannel(song))
        // Surround is bitstreamed raw, so the badge survives a request that still
        // reports transcoding (and a cellular network).
        #expect(AudioQualityClassifier.displayablePlaybackQuality(for: song, isExpensive: true, isTranscoding: false) == .multichannel(channels: 6, codec: nil))
        #expect(AudioQualityClassifier.displayablePlaybackQuality(for: song, isExpensive: false, isTranscoding: true) == .multichannel(channels: 6, codec: nil))
    }

    @Test("Playback badge follows delivered bytes, not just the catalog master")
    @MainActor
    func playbackBadgeHidesLosslessForATranscodedStream() {
        let state = PlayerState()
        state.currentTrack = DisplayableSong(id: "master", title: "Music", audioFormat: "flac",
                                             bitDepth: 24, samplingRate: 96_000)
        state.playbackState = .playing
        state.isDeliveringTranscodedAudio = true
        PlaybackQualityPresentation.decide(state, decodedCodec: nil)
        #expect(PlaybackQualityPresentation.quality(for: state) == nil)
        state.isDeliveringTranscodedAudio = false
        PlaybackQualityPresentation.decide(state, decodedCodec: nil)
        #expect(PlaybackQualityPresentation.quality(for: state) != nil)
    }

    @Test("Playback quality follows the alternate track and hides on live streams")
    @MainActor
    func playbackQualityPresentation() throws {
        let state = PlayerState()
        state.currentTrack = DisplayableSong(id: "primary", title: "Music", audioFormat: "flac")
        state.currentPlaybackTrack = DisplayableSong(id: "alternate", title: "Music", audioFormat: "flac", channelCount: 6)
        state.playbackState = .playing
        PlaybackQualityPresentation.decide(state, decodedCodec: nil)

        #expect(PlaybackQualityPresentation.quality(for: state)
            == AudioQualityClassifier.classify(state.currentPlaybackTrack!))
        state.currentRadio = try JSONDecoder().decode(
            InternetRadioStation.self,
            from: Data(#"{"id":"radio","name":"Radio","streamUrl":"https://example.invalid/radio"}"#.utf8)
        )
        #expect(PlaybackQualityPresentation.quality(for: state) == nil)
    }

    @Test("Dolby surround gets a Dolby label even without Atmos metadata", arguments: [
        ("ac3", "Dolby Digital"),
        ("eac3", "Dolby Digital Plus"),
        ("ec3", "Dolby Digital Plus"),
        ("thd", "Dolby TrueHD"),
    ])
    func dolbySurroundLabels(_ format: String, _ codec: String) {
        let song = DisplayableSong(id: "dolby", title: "Music", audioFormat: format, channelCount: 6)
        #expect(AudioQualityClassifier.classify(song) == .dolby(codec: codec, channels: 6))
        #expect(AudioQualityClassifier.displayablePlaybackQuality(for: song, isExpensive: true, isTranscoding: true) == .dolby(codec: codec, channels: 6))
        #expect(!AudioQualityClassifier.usesAtmosSpatialization(song))
    }

    @Test("DTS is described as multichannel with its codec")
    func dtsLabel() {
        let song = DisplayableSong(id: "dts", title: "Music", audioFormat: "dts", channelCount: 6)
        let kind = AudioQualityClassifier.classify(song)
        guard case .multichannel(let channels, let codec) = kind else {
            Issue.record("Expected multichannel, got \(String(describing: kind))")
            return
        }
        #expect(channels == 6)
        #expect(codec == "DTS")
    }

    @Test("JOC comment marks an E-AC-3 core as Atmos")
    func jocIsAtmos() {
        let song = DisplayableSong(id: "joc", title: "Music", audioFormat: "eac3", channelCount: 2, comment: "JOC")
        #expect(AudioQualityClassifier.classify(song) == .dolbyAtmos)
        #expect(AudioQualityClassifier.usesAtmosSpatialization(song))
    }

    @Test("An Atmos delivery label cannot turn an incompatible file into Atmos", arguments: ["mp3", "aac", "flac", "alac", "wav", "aiff", "opus", "ac3"])
    func incompatibleAtmosLabels(_ format: String) {
        let song = DisplayableSong(id: "stereo", title: "Song (Dolby Atmos)",
            albumName: "Album (Dolby Atmos)", genre: "Dolby Atmos", audioFormat: format,
            channelCount: 2, comment: "Converted from Dolby Atmos")
        #expect(AudioQualityClassifier.classify(song) != .dolbyAtmos)
        #expect(!AtmosVariantCatalogue.isAtmos(song))
    }

    @Test("Atmosphere and missing codec evidence cannot advertise Atmos")
    func ambiguousAtmosLabels() {
        for title in ["Dolby Atmosphere", "Atmospheric Music"] {
            let song = DisplayableSong(id: "ambiguous", title: title, audioFormat: "m4a", contentType: "audio/mp4")
            #expect(AudioQualityClassifier.classify(song) != .dolbyAtmos)
        }
        let unknown = DisplayableSong(id: "unknown", title: "Song", albumName: "Album (Dolby Atmos)")
        #expect(AudioQualityClassifier.classify(unknown) != .dolbyAtmos)
        let aac = DisplayableSong(id: "aac", title: "Song (Dolby Atmos)", audioFormat: "m4a", contentType: "audio/aac")
        #expect(AudioQualityClassifier.classify(aac) != .dolbyAtmos)
    }

    @Test("Channel layout uses Apple's 5.1 / 7.1 shorthand")
    func channelLayoutLabels() {
        #expect(AudioQualityKind.channelLayout(6) == "5.1")
        #expect(AudioQualityKind.channelLayout(8) == "7.1")
        #expect(AudioQualityKind.channelLayout(0) == nil)
        // Any other count is a localized "N channels" label, so only its presence is asserted.
        #expect(AudioQualityKind.channelLayout(4)?.isEmpty == false)
        #expect(AudioQualityKind.channelLayout(2)?.isEmpty == false)
    }

    @Test("Surround detail line combines layout and codec")
    func surroundDetailLine() {
        #expect(AudioQualityKind.dolby(codec: "Dolby Digital Plus", channels: 6).detailLine == "5.1 · Dolby Digital Plus")
        #expect(AudioQualityKind.multichannel(channels: 0, codec: "DTS").detailLine == "DTS")
    }

    @Test("Album badge prefers Atmos, then Dolby, then surround, then lossless")
    func bestQualityRanking() {
        let atmos = DisplayableSong(id: "atmos", title: "A", genre: "Dolby Atmos", audioFormat: "eac3", channelCount: 6)
        let dolby = DisplayableSong(id: "dolby", title: "B", audioFormat: "eac3", channelCount: 6)
        let surround = DisplayableSong(id: "surround", title: "C", audioFormat: "flac", channelCount: 6)
        let lossless = DisplayableSong(id: "flac", title: "D", audioFormat: "flac", bitDepth: 16, samplingRate: 44_100)
        #expect(AudioQualityClassifier.bestQuality(in: [lossless, surround, dolby, atmos]) == .dolbyAtmos)
        #expect(AudioQualityClassifier.bestQuality(in: [lossless, surround, dolby]) == .dolby(codec: "Dolby Digital Plus", channels: 6))
        #expect(AudioQualityClassifier.bestQuality(in: [lossless, surround]) == .multichannel(channels: 6, codec: nil))
    }

    @Test("Album header keeps spatial and lossless masters visible together")
    func albumQualityBadges() {
        let atmos = DisplayableSong(id: "atmos", title: "A", genre: "Dolby Atmos", audioFormat: "eac3", channelCount: 6)
        let hiRes = DisplayableSong(
            id: "hires",
            title: "B",
            audioFormat: "flac",
            bitDepth: 24,
            samplingRate: 96_000,
            channelCount: 2
        )
        #expect(AudioQualityClassifier.albumQualities(in: [hiRes, atmos]) == [
            .dolbyAtmos,
            .hiResLossless(bitDepth: 24, sampleRate: 96_000, formatLabel: "FLAC")
        ])
    }

    @Test("Lossless badge follows the stream codec on Wi-Fi and cellular")
    func losslessBadgeGating() {
        let song = DisplayableSong(id: "flac", title: "Music", audioFormat: "flac", bitDepth: 16, samplingRate: 44_100)
        #expect(AudioQualityClassifier.displayablePlaybackQuality(for: song, isExpensive: false, isTranscoding: false) != nil)
        #expect(AudioQualityClassifier.displayablePlaybackQuality(for: song, isExpensive: true, isTranscoding: false) != nil)
        #expect(AudioQualityClassifier.displayablePlaybackQuality(for: song, isExpensive: false, isTranscoding: true) == nil)
    }

    @Test func streamQualityUsesCodecInsteadOfUniversalEndpointName() throws {
        let routes: [(String, Bool)] = [
            ("/Audio/song/universal?AudioCodec=flac&Static=false", true),
            ("/Audio/song/universal?audiocodec=ALAC", true),
            ("/Audio/song/universal?AudioCodec=aac&Static=false", true),
            ("/Audio/song/universal?Static=true", false),
            ("/Audio/song/main.m3u8?AudioCodec=aac", true),
            ("/rest/stream?format=raw", false),
            ("/rest/stream?format=aac", true),
        ]
        for (route, isLossy) in routes {
            let url = try #require(URL(string: "https://music.example.com" + route))
            #expect(AudioQualityClassifier.isLossyTranscodeStream(.stream(url, customHeaders: [:])) == isLossy)
        }
    }

    @Test("Lossy stereo codecs have no quality label", arguments: ["mp3", "aac", "opus", "ogg", "wma"])
    func lossyStereoHasNoLabel(_ format: String) {
        let song = DisplayableSong(id: "lossy", title: "Music", audioFormat: format, channelCount: 2)
        #expect(AudioQualityClassifier.classify(song) == nil)
        #expect(AudioQualityClassifier.bestQuality(in: [song]) == nil)
        #expect(!AudioQualityClassifier.isSpatialOrMultichannel(song))
    }

    @Test("Stereo AC3 is labelled as Dolby, not as discrete multichannel")
    func stereoSurroundCodec() {
        let song = DisplayableSong(id: "stereo", title: "Music", audioFormat: "ac3", channelCount: 2)
        #expect(AudioQualityClassifier.classify(song) == .dolby(codec: "Dolby Digital", channels: 2))
        #expect(!AudioQualityClassifier.isSpatialOrMultichannel(song))
    }
    @Test("Surround codecs are preserved without inventing Atmos metadata", arguments: ["ac3", "eac3", "dts"])
    func surroundIsNotAlwaysAtmos(_ format: String) {
        let song = DisplayableSong(id: "surround", title: "Surround", audioFormat: format, channelCount: 6)
        #expect(AudioQualityClassifier.requiresSystemPlayer(song))
        #expect(AudioQualityClassifier.shouldSkipTranscoding(song))
        #expect(!AudioQualityClassifier.usesAtmosSpatialization(song))
        #expect(AudioQualityClassifier.classify(song) != .dolbyAtmos)
    }

    @Test("Ambiguous MP4 is preserved but high bitrate alone does not mean Atmos")
    func ambiguousMP4() {
        let song = DisplayableSong(id: "mp4", title: "Music", audioFormat: "m4a", contentType: "audio/mp4", bitRate: 900, channelCount: 2)
        #expect(AudioQualityClassifier.requiresSystemPlayer(song))
        #expect(AudioQualityClassifier.shouldSkipTranscoding(song))
        #expect(AudioQualityClassifier.classify(song) == nil)
        #expect(!AudioQualityClassifier.isSpatialOrMultichannel(song))
    }

    @Test("Missing Jellyfin channel metadata does not force a raw FLAC stream")
    func unknownStereoLayoutCanTranscode() {
        let song = DisplayableSong(id: "unknown", title: "Music", audioFormat: "flac",
                                   bitRate: nil, channelCount: nil)
        #expect(!AudioQualityClassifier.shouldSkipTranscoding(song))
    }

    @Test("Native stereo lossless playback can still create an offline cache", arguments: [44_100, 48_000, 96_000])
    func nativeStereoCanCache(_ sampleRate: Int) {
        let song = DisplayableSong(id: "stereo-flac", title: "Music", audioFormat: "flac",
                                   bitDepth: 24, samplingRate: sampleRate, channelCount: 2)
        #expect(!AudioQualityClassifier.shouldBypassEphemeralCache(song))
        #expect(!AudioQualityClassifier.isDolbyAudio(song))
        let unknown = DisplayableSong(id: "unknown", title: "Music", audioFormat: "flac")
        #expect(!AudioQualityClassifier.shouldBypassEphemeralCache(unknown))
    }

    @Test func nativeLosslessSampleRateIsRequestedForOriginalSources() throws {
        let hires = DisplayableSong(id: "hires", title: "Music", audioFormat: "flac",
                                    bitDepth: 24, samplingRate: 96_000, channelCount: 2)
        let raw = try #require(URL(string: "https://music.example.com/rest/stream?id=hires&format=raw"))
        #expect(AudioQualityClassifier.nativePlaybackSampleRate(
            for: hires, source: .stream(raw, customHeaders: [:])
        ) == 96_000)
        #expect(AudioQualityClassifier.nativePlaybackSampleRate(
            for: hires, source: .downloaded(try #require(URL(string: "file:///tmp/hires.flac")))
        ) == 96_000)

        let transcode = try #require(URL(string: "https://music.example.com/rest/stream?id=hires&format=aac"))
        #expect(AudioQualityClassifier.nativePlaybackSampleRate(
            for: hires, source: .stream(transcode, customHeaders: [:])
        ) == nil)

        let lossy = DisplayableSong(id: "lossy", title: "Music", audioFormat: "mp3",
                                    samplingRate: 44_100, channelCount: 2)
        #expect(AudioQualityClassifier.nativePlaybackSampleRate(
            for: lossy, source: .downloaded(try #require(URL(string: "file:///tmp/lossy.mp3")))
        ) == nil)
    }

    @Test func cellularDolbyPolicyDoesNotClassifyAmbiguousMP4OrDTSAsDolby() {
        let mp4 = DisplayableSong(id: "m4a", title: "Music", audioFormat: "m4a", contentType: "audio/mp4")
        let dts = DisplayableSong(id: "dts", title: "Music", audioFormat: "dts", channelCount: 6)
        #expect(!AudioQualityClassifier.isDolbyAudio(mp4))
        #expect(!AudioQualityClassifier.isDolbyAudio(dts))
        for format in ["ac3", "ec3", "thd"] {
            #expect(AudioQualityClassifier.isDolbyAudio(DisplayableSong(id: format, title: "Music", audioFormat: format)))
        }
    }

    @Test("Multichannel FLAC bypasses stereo cache")
    func surroundFLAC() {
        let song = DisplayableSong(id: "flac", title: "Music", audioFormat: "flac", bitDepth: 24, samplingRate: 96_000, channelCount: 6)
        #expect(AudioQualityClassifier.requiresSystemPlayer(song))
        #expect(AudioQualityClassifier.shouldBypassEphemeralCache(song))
        #expect(!AudioQualityClassifier.usesAtmosSpatialization(song))
    }

    @Test("Download extensions describe the response, not the source")
    func downloadExtensions() {
        #expect(CacheFormat.mp3_320.downloadFileExtension(mimeType: "audio/mpeg", originalSuffix: "flac") == "mp3")
        #expect(CacheFormat.opus_128.downloadFileExtension(mimeType: "audio/ogg", originalSuffix: "m4a") == "ogg")
        #expect(CacheFormat.mp3_192.downloadFileExtension(mimeType: "application/octet-stream", originalSuffix: "flac") == "mp3")
        #expect(CacheFormat.flacOriginal.downloadFileExtension(mimeType: "application/octet-stream", originalSuffix: "EAC3") == "eac3")
        #expect(CacheFormat.flacOriginal.downloadFileExtension(mimeType: nil, originalSuffix: "../../unsafe") == "bin")
    }

    @Test("MP3 is never classified as lossless even with bitDepth")
    func mp3NotLossless() {
        let song = DisplayableSong(
            id: "1",
            title: "Lossy",
            audioFormat: "MP3",
            contentType: "audio/mpeg",
            bitRate: 320,
            bitDepth: 16,
            samplingRate: 44_100
        )
        #expect(AudioQualityClassifier.classify(song) == nil)
    }

    @Test("AAC in M4A with bitDepth and lossy bitrate is not lossless")
    func aacM4ANotLossless() {
        let song = DisplayableSong(
            id: "2",
            title: "AAC",
            audioFormat: "M4A",
            contentType: "audio/mp4",
            bitRate: 256,
            bitDepth: 16,
            samplingRate: 44_100
        )
        #expect(AudioQualityClassifier.classify(song) == nil)
    }

    @Test("Explicit AAC suffix is never lossless")
    func aacSuffixNotLossless() {
        let song = DisplayableSong(
            id: "3",
            title: "AAC",
            audioFormat: "AAC",
            contentType: "audio/aac",
            bitRate: 256,
            bitDepth: 16,
            samplingRate: 44_100
        )
        #expect(AudioQualityClassifier.classify(song) == nil)
    }

    @Test("FLAC is lossless")
    func flacLossless() {
        let song = DisplayableSong(
            id: "4",
            title: "FLAC",
            audioFormat: "FLAC",
            contentType: "audio/flac",
            bitRate: 900,
            bitDepth: 16,
            samplingRate: 44_100
        )
        let kind = AudioQualityClassifier.classify(song)
        guard case .lossless(let bitDepth, let sampleRate, let format) = kind else {
            Issue.record("Expected lossless, got \(String(describing: kind))")
            return
        }
        #expect(bitDepth == 16)
        #expect(sampleRate == 44_100)
        #expect(format == "FLAC")
    }

    @Test("ALAC-looking M4A with high bitrate is lossless")
    func alacM4ALossless() {
        let song = DisplayableSong(
            id: "5",
            title: "ALAC",
            audioFormat: "M4A",
            contentType: "audio/mp4",
            bitRate: 800,
            bitDepth: 16,
            samplingRate: 44_100
        )
        let kind = AudioQualityClassifier.classify(song)
        guard case .lossless(_, _, let format) = kind else {
            Issue.record("Expected lossless, got \(String(describing: kind))")
            return
        }
        #expect(format == "ALAC")
    }

    @Test("The Hi-Res boundary follows Apple's sample-rate tiers, not the bit depth")
    func hiResBoundaryFollowsSampleRate() {
        // 24-bit/44.1 kHz and 24-bit/48 kHz are plain Lossless in Apple Music's own grouping;
        // anything above 48 kHz is Hi-Res Lossless.
        let cdDepth48 = DisplayableSong(id: "a", title: "A", audioFormat: "flac", bitDepth: 24, samplingRate: 48_000)
        guard case .lossless(let depth, let rate, _) = AudioQualityClassifier.classify(cdDepth48) else {
            Issue.record("24-bit/48 kHz must be Lossless")
            return
        }
        #expect(depth == 24)
        #expect(rate == 48_000)

        let above48 = DisplayableSong(id: "b", title: "B", audioFormat: "flac", bitDepth: 24, samplingRate: 96_000)
        #expect(AudioQualityClassifier.classify(above48) == .hiResLossless(bitDepth: 24, sampleRate: 96_000, formatLabel: "FLAC"))

        // A 16-bit 96 kHz master is still Hi-Res by Apple's grouping.
        let shallowHiRes = DisplayableSong(id: "c", title: "C", audioFormat: "flac", bitDepth: 16, samplingRate: 88_200)
        #expect(AudioQualityClassifier.classify(shallowHiRes) == .hiResLossless(bitDepth: 16, sampleRate: 88_200, formatLabel: "FLAC"))
    }
}

extension AudioQualityClassifierTests {
    @Test(arguments: [48_000, 88_200, 96_000, 192_000])
    func losslessAvoidsFixed44100Decoder(sampleRate: Int) {
        let lossless = DisplayableSong(id: "flac", title: "Native", audioFormat: "flac",
            bitDepth: 24, samplingRate: sampleRate, channelCount: 2)
        #expect(AudioQualityClassifier.requiresNativeSampleRate(lossless))
        #expect(AudioQualityClassifier.requiresSystemPlayer(lossless))
        let lossy = DisplayableSong(id: "aac", title: "Lossy", audioFormat: "aac",
            samplingRate: sampleRate, channelCount: 2)
        #expect(!AudioQualityClassifier.requiresNativeSampleRate(lossy))
    }
}
