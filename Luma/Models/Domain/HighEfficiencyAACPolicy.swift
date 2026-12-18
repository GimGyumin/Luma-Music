// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import SwiftSonic

/// The streaming "High Efficiency" tier, done the way Apple Music does it when the server can.
///
/// Apple Music's High Efficiency variant is HE-AAC v1 at 64 kbps (`mp4a.40.5`); Apple's HLS
/// authoring spec keeps HE-AAC at or below 64 kbps (item 2.4). A Subsonic server can only make
/// HE-AAC when its encoder has an SBR profile (FFmpeg `libfdk_aac` or `aac_at`; the stock
/// `aac` encoder is LC only), so Luma asks first, through the OpenSubsonic `transcoding`
/// extension, and uses the answer only when the server says it delivers HE-AAC. Otherwise
/// the tier stays what it was: AAC-LC 128 kbps through `stream`.
nonisolated enum HighEfficiencyAACPolicy {
    /// Apple Music's HE-AAC variant, and the spec's ceiling for HE-AAC.
    static let bitRateKbps = 64
    /// OpenSubsonic bitrates are in bit/s (the spec's examples: `256000`, `320000`).
    static var bitRateBitsPerSecond: Int { bitRateKbps * 1_000 }

    static var clientInfo: SwiftSonicClient.TranscodeClientInfo {
        let limits: [SwiftSonicClient.TranscodeClientInfo.Limitation] = [
            .init(name: .audioProfile, comparison: .equals, values: ["HE-AAC"], required: true),
            .init(name: .audioBitrate, comparison: .lessThanEqual, values: [String(bitRateBitsPerSecond)], required: true),
            .init(name: .audioChannels, comparison: .lessThanEqual, values: ["2"], required: true),
        ]
        return SwiftSonicClient.TranscodeClientInfo(
            name: "Luma", platform: "iOS",
            maxAudioBitrate: bitRateBitsPerSecond,
            maxTranscodingAudioBitrate: bitRateBitsPerSecond,
            directPlayProfiles: [],
            transcodingProfiles: [
                .init(container: "mp4", audioCodec: "aac", maxAudioChannels: 2),
                .init(container: "aac", audioCodec: "aac", maxAudioChannels: 2),
            ],
            codecProfiles: [.init(name: "aac", limitations: limits)]
        )
    }

    /// The profile string is server specific (the spec only shows `"xHE-AAC"`), so the common
    /// spellings of HE-AAC v1/v2 are accepted. xHE-AAC (USAC) is not: it has no backward
    /// compatibility and Luma's own engine does not decode it.
    static func isHEAACProfile(_ profile: String?) -> Bool {
        guard let profile else { return false }
        let normalized = profile.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !normalized.contains("xhe"), !normalized.contains("usac") else { return false }
        return normalized.hasPrefix("heaac") || normalized.hasPrefix("aache")
            || normalized == "he" || normalized == "hev2" || normalized.contains("sbr")
    }

    /// A server answer is used only when it states HE-AAC, within the bitrate, over plain HTTP.
    static func accepts(_ decision: SwiftSonicClient.TranscodeDecision) -> Bool {
        guard decision.canTranscode, let params = decision.transcodeParams, !params.isEmpty,
              let stream = decision.transcodeStream,
              stream.codec?.lowercased() == "aac", isHEAACProfile(stream.audioProfile),
              (stream.protocol ?? "http").lowercased() == "http" else { return false }
        if let bitRate = stream.audioBitrate, bitRate > bitRateBitsPerSecond { return false }
        return (stream.audioChannels ?? 2) <= 2
    }

    /// What a declined answer says about the server, for the rest of the session: `false`
    /// when it would transcode but not to HE-AAC (its encoder cannot), `nil` when the answer
    /// is about this song only (for example a direct-play verdict).
    static func learnedSupport(from decision: SwiftSonicClient.TranscodeDecision) -> Bool? {
        if accepts(decision) { return true }
        if decision.canDirectPlay { return nil }
        return false
    }
}
