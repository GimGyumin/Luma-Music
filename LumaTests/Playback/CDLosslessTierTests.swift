// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import Testing
import SwiftSonic
@testable import Luma

@Suite("Lossless and Hi-Res Lossless tiers")
struct CDLosslessTierTests {
    private func song(_ format: String, depth: Int?, rate: Int?, channels: Int? = 2) -> DisplayableSong {
        DisplayableSong(id: "s", title: "Track", audioFormat: format, bitDepth: depth,
                        samplingRate: rate, channelCount: channels)
    }

    /// The Lossless tier follows Apple Music's ceiling, 24-bit/44.1 kHz.
    @Test func onlyLosslessAbove24Bit441kIsConverted() {
        #expect(CDLosslessPolicy.needsConversion(song("flac", depth: 24, rate: 96_000)))
        #expect(CDLosslessPolicy.needsConversion(song("flac", depth: 24, rate: 88_200)))
        #expect(CDLosslessPolicy.needsConversion(song("wav", depth: 32, rate: 48_000)))
        #expect(CDLosslessPolicy.needsConversion(song("flac", depth: 24, rate: 48_000)))
        #expect(!CDLosslessPolicy.needsConversion(song("flac", depth: 24, rate: 44_100)))
        #expect(CDLosslessPolicy.needsConversion(song("alac", depth: 16, rate: 48_000)))
        #expect(!CDLosslessPolicy.needsConversion(song("flac", depth: 16, rate: 44_100)))
        #expect(!CDLosslessPolicy.needsConversion(song("mp3", depth: nil, rate: 44_100)))
        #expect(!CDLosslessPolicy.needsConversion(song("flac", depth: 24, rate: 96_000, channels: 6)))
        #expect(!CDLosslessPolicy.needsConversion(nil))
    }

    @Test func conversionIsReversibleForRecovery() {
        let original = song("flac", depth: 24, rate: 192_000)
        // No server values: Luma's engine converts, and it renders at 44.1 kHz.
        let played = original.convertedToCDLossless(deliveredFormat: "flac")
        #expect(played.samplingRate == 44_100 && played.bitDepth == 24)
        #expect(!CDLosslessPolicy.needsConversion(played))
        #expect(AudioQualityClassifier.classify(played) == .lossless(bitDepth: 24, sampleRate: 44_100, formatLabel: AudioQualityClassifier.classify(played).map { kind -> String in
            if case .lossless(_, _, let label) = kind { return label }; return "" } ?? ""))
        #expect(played.beforeConversion == original)
    }

    @Test func serverConversionReportsWhatTheServerDelivers() {
        let original = song("flac", depth: 24, rate: 96_000)
        let played = original.convertedToCDLossless(deliveredFormat: "flac", deliveredSampleRate: 44_100,
                                                    deliveredBitDepth: 24)
        #expect(played.samplingRate == 44_100 && played.bitDepth == 24)
        // A server claiming more than the tier is clamped to the tier.
        let clamped = original.convertedToCDLossless(deliveredFormat: "flac", deliveredSampleRate: 96_000,
                                                     deliveredBitDepth: 32)
        #expect(clamped.samplingRate == 44_100 && clamped.bitDepth == 24)
    }

    @Test func convertedStreamCanBlendButTheHiResOriginalCannot() {
        let original = song("flac", depth: 24, rate: 96_000)
        let url = URL(string: "https://music.example.com/rest/stream.view?id=s&format=raw")!
        #expect(!PlayerService.supportsPCMTransition(source: .stream(url, customHeaders: [:]), song: original))
        let converted = MediaSource.stream(url, customHeaders: [:],
                                           playbackSong: original.convertedToCDLossless(deliveredFormat: nil))
        #expect(PlayerService.supportsPCMTransition(source: converted, song: original))
    }

    @Test func serverAnswerMustBeLosslessWithinTheTier() throws {
        func decision(_ codec: String, rate: Int, depth: Int, proto: String = "http", params: String? = "p") throws
            -> SwiftSonicClient.TranscodeDecision {
            let json = """
            {"canDirectPlay":false,"canTranscode":true,\(params.map { "\"transcodeParams\":\"\($0)\"," } ?? "")
             "transcodeStream":{"protocol":"\(proto)","container":"flac","codec":"\(codec)","audioChannels":2,
             "audioSamplerate":\(rate),"audioBitdepth":\(depth)}}
            """
            return try JSONDecoder().decode(SwiftSonicClient.TranscodeDecision.self, from: Data(json.utf8))
        }
        #expect(CDLosslessPolicy.accepts(try decision("flac", rate: 44_100, depth: 16)))
        #expect(CDLosslessPolicy.accepts(try decision("alac", rate: 44_100, depth: 16)))
        #expect(CDLosslessPolicy.accepts(try decision("flac", rate: 44_100, depth: 24)))
        #expect(!CDLosslessPolicy.accepts(try decision("flac", rate: 48_000, depth: 24)))
        #expect(!CDLosslessPolicy.accepts(try decision("aac", rate: 44_100, depth: 16)))
        #expect(!CDLosslessPolicy.accepts(try decision("flac", rate: 96_000, depth: 24)))
        #expect(!CDLosslessPolicy.accepts(try decision("flac", rate: 44_100, depth: 32)))
        #expect(!CDLosslessPolicy.accepts(try decision("flac", rate: 44_100, depth: 16, proto: "hls")))
        #expect(!CDLosslessPolicy.accepts(try decision("flac", rate: 44_100, depth: 16, params: nil)))
    }

    @Test func transcodeStreamSeeksWithItsOffsetParameter() throws {
        let url = URL(string: "https://music.example.com/rest/getTranscodeStream.view?mediaId=s&mediaType=song&transcodeParams=p")!
        let source = MediaSource.stream(url, customHeaders: [:])
        #expect(source.isOpenSubsonicTranscodeStream)
        #expect(!source.supportsTranscodeOffset)
        #expect(source.transcodeRequest(at: 0) == nil)
        let request = try #require(source.transcodeRequest(at: 42.7))
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "offset" }?.value == "42")
        #expect(items.first { $0.name == "transcodeParams" }?.value == "p")
        #expect(request.offset == 42)
    }

    @Test @MainActor func hiResLosslessBlocksBlendingOnEitherNetwork() throws {
        let suite = "CDLosslessTierTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let streaming = StreamingSettings(defaults: defaults)
        streaming.wifiFormat = .losslessCD
        streaming.cellularFormat = .aac256
        #expect(!streaming.blocksTrackBlending)
        streaming.cellularFormat = .flacOriginal
        #expect(streaming.blocksTrackBlending)
        streaming.losslessAudioEnabled = false
        #expect(!streaming.blocksTrackBlending)
        #expect(streaming.formatForCurrentNetwork(isLimited: false) == .aac256)

        let transitions = TrackTransitionSettings(defaults: defaults)
        transitions.mode = .off
        transitions.mode = .autoMix
        #expect(transitions.effectiveConfig(blendingBlocked: true).mode == .off)
        #expect(transitions.effectiveConfig(blendingBlocked: false).mode == .autoMix)
        // The choice itself is kept for when Hi-Res Lossless is turned off.
        #expect(transitions.mode == .autoMix)
    }
}
