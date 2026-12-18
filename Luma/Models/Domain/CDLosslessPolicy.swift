// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import SwiftSonic

/// The source values of a song that the Lossless tier plays converted.
nonisolated struct LosslessConversionSource: Hashable, Codable, Sendable {
    let samplingRate: Int?
    let bitDepth: Int?
    let audioFormat: String?
}

/// The streaming "Lossless" tier: lossless audio up to 24-bit/48 kHz, the
/// ceiling Apple Music gives its Lossless setting (MusicKit `AudioVariant.lossless`;
/// Hi-Res Lossless goes to 24-bit/192 kHz).
///
/// A lossless original above that is converted, by the server when it supports
/// the OpenSubsonic `transcoding` extension, otherwise by Luma's own audio
/// engine, which renders at `deviceRenderSampleRate`. Either way the song can
/// then blend with AutoMix or Crossfade. "Hi-Res Lossless"
/// (`CacheFormat.flacOriginal`) keeps the original instead.
nonisolated enum CDLosslessPolicy {
    static let sampleRate = 48_000
    static let bitDepth = 24
    /// The rate Luma's own engine (AudioStreaming) renders every song at, so the
    /// rate an on-device conversion actually delivers.
    static let deviceRenderSampleRate = 44_100

    /// A stereo lossless original above 24-bit/48 kHz. Spatial, Dolby and
    /// multichannel audio are never converted.
    static func needsConversion(_ song: DisplayableSong?) -> Bool {
        guard let song, song.conversionSource == nil, !AudioQualityClassifier.shouldSkipTranscoding(song) else { return false }
        switch AudioQualityClassifier.classify(song) {
        case .lossless(let depth, let rate, _), .hiResLossless(let depth, let rate, _):
            return rate > sampleRate || depth > bitDepth
        default:
            return false
        }
    }

    /// Codecs whose output is still lossless.
    static let losslessCodecs: Set<String> = ["flac", "alac", "pcm", "wav", "pcm_s16le", "pcm_s16be"]

    /// What Luma asks the server for: FLAC first because it plays while it is
    /// still being written; ALAC in MP4 usually keeps its index at the end of the file.
    static var clientInfo: SwiftSonicClient.TranscodeClientInfo {
        let limits: [SwiftSonicClient.TranscodeClientInfo.Limitation] = [
            .init(name: .audioSamplerate, comparison: .lessThanEqual, values: [String(sampleRate)], required: true),
            .init(name: .audioBitdepth, comparison: .lessThanEqual, values: [String(bitDepth)], required: true),
            .init(name: .audioChannels, comparison: .lessThanEqual, values: ["2"], required: true),
        ]
        return SwiftSonicClient.TranscodeClientInfo(
            name: "Luma", platform: "iOS",
            directPlayProfiles: [
                .init(containers: ["flac"], audioCodecs: ["flac"], maxAudioChannels: 2),
                .init(containers: ["m4a", "mp4"], audioCodecs: ["alac"], maxAudioChannels: 2),
                .init(containers: ["wav"], audioCodecs: ["pcm"], maxAudioChannels: 2),
            ],
            transcodingProfiles: [
                .init(container: "flac", audioCodec: "flac", maxAudioChannels: 2),
                .init(container: "mp4", audioCodec: "alac", maxAudioChannels: 2),
            ],
            codecProfiles: ["flac", "alac", "pcm"].map { .init(name: $0, limitations: limits) }
        )
    }

    /// A server answer is used only when it really delivers lossless audio
    /// within the tier, over plain HTTP.
    static func accepts(_ decision: SwiftSonicClient.TranscodeDecision) -> Bool {
        guard decision.canTranscode, let params = decision.transcodeParams, !params.isEmpty,
              let stream = decision.transcodeStream,
              let codec = stream.codec?.lowercased(), losslessCodecs.contains(codec),
              (stream.protocol ?? "http").lowercased() == "http" else { return false }
        return (stream.audioSamplerate ?? Int.max) <= sampleRate
            && (stream.audioBitdepth ?? Int.max) <= bitDepth
            && (stream.audioChannels ?? 2) <= 2
    }
}
