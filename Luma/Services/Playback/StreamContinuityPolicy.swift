// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// No bandwidth estimate is an input to a live quality decision.
nonisolated enum StreamContinuityPolicy {
    static let playbackStallThreshold: TimeInterval = 5

    /// An external playback session (AirPlay) parks AVPlayer's clock while the receiver
    /// re-syncs, and that pause is not a dead stream. Reopening the recording there costs the
    /// external session a full renegotiation, so the same-recording retry waits longer than it
    /// does on a local output.
    static func stallThreshold(externalPlayback: Bool) -> TimeInterval {
        externalPlayback ? 15 : playbackStallThreshold
    }
    static let stablePathSeconds: TimeInterval = 2
    static let retryCooldown: TimeInterval = 30
    static let ceilingLifetime: TimeInterval = 120
    static let candidateDeadline: TimeInterval = 15
    static let maxCandidateBytes: Int64 = 12 * 1024 * 1024

    /// A streaming-quality change applies from the next song, as Apple Music's does, and a
    /// next song already prepared at the old quality is prepared again (am-hook re-prepares
    /// its gapless successor the same way). The playing song keeps its stream: a quality
    /// change inside a song is a codec discontinuity (HLS authoring spec 8.16).
    ///
    /// Downloaded and cached successors keep their file, so they are left armed. A successor
    /// the engine has already moved into, or a transition in progress, is never torn down.
    static func shouldReprepareNext(
        preparedSourceIsLocal: Bool?,
        preparationInFlight: Bool,
        alreadySelected: Bool,
        transitionPending: Bool
    ) -> Bool {
        guard !alreadySelected, !transitionPending else { return false }
        if let preparedSourceIsLocal { return !preparedSourceIsLocal }
        return preparationInFlight
    }

    static func target(_ configured: CacheFormat, ceiling: CacheFormat?) -> CacheFormat {
        guard let ceiling, AdaptiveQualityPolicy.qualityRank(ceiling) < AdaptiveQualityPolicy.qualityRank(configured)
        else { return configured }
        return ceiling
    }

    /// The format a **new** stream should request for this network. Speed is not an input.
    static func selectedFormat(
        configured: CacheFormat,
        sourceBitRateKbps: Int?,
        ceiling: CacheFormat?,
        isLimited: Bool
    ) -> CacheFormat {
        AdaptiveQualityPolicy.effectiveFormat(
            configured: configured,
            sourceBitRateKbps: sourceBitRateKbps,
            measuredBytesPerSecond: nil,
            ceiling: ceiling,
            isLimitedNetwork: isLimited
        )
    }

    /// The concrete stream format for a new request (`.matchStream` asks for originals).
    static func targetStreamFormat(
        configured: CacheFormat,
        sourceBitRateKbps: Int?,
        ceiling: CacheFormat?,
        isLimited: Bool,
        preserveBitstream: Bool
    ) -> CacheFormat {
        guard !preserveBitstream else { return .flacOriginal }
        let selected = selectedFormat(configured: configured, sourceBitRateKbps: sourceBitRateKbps,
                                      ceiling: ceiling, isLimited: isLimited)
        return selected == .matchStream ? .flacOriginal : AdaptiveQualityPolicy.transportFormat(selected)
    }

    /// What a playback method can usefully be asked for. Universal and HLS convert to lossy
    /// anyway, so they are never asked for lossless audio; spatial and multichannel songs
    /// keep their request as before.
    static func requestFormat(_ selected: CacheFormat, route: JellyfinPlaybackRoute,
                              song: DisplayableSong?) -> CacheFormat {
        let isSurround = song.map { AudioQualityClassifier.isDolbyAudio($0)
            || AudioQualityClassifier.isSpatialOrMultichannel($0) } == true
        return route.isLossyTranscoding && selected == .flacOriginal && !isSurround ? .aac256 : selected
    }

    /// A server-chosen DirectPlay original has no client format parameter to renegotiate.
    /// Re-resolving it on every seek would just receive the same file.
    static func isPolicySelectable(_ source: MediaSource) -> Bool {
        guard case .stream(let url, _, let jellyfin, _, _) = source else { return false }
        guard jellyfin != nil else { return true }
        let names = Set((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { $0.name.lowercased() })
        return names.contains("format") || names.contains("audiocodec")
    }

    /// What an already-open stream actually requested, parsed from its URL. Unknown routes
    /// (HLS, unlabelled Jellyfin transcodes) return nil so a seek never guesses.
    static func requestedStreamFormat(_ source: MediaSource) -> CacheFormat? {
        guard case .stream(let url, _, let jellyfin, _, _) = source,
              !source.isLiveStream else { return nil }
        if jellyfin?.playMethod == .directPlay { return .flacOriginal }
        let path = url.path.lowercased()
        if path.hasSuffix(".m3u8") { return nil }
        let query = Dictionary(
            (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                .compactMap { item in item.value.map { (item.name.lowercased(), $0.lowercased()) } },
            uniquingKeysWith: { _, new in new }
        )
        if query["static"] == "true" { return .flacOriginal }
        func bitrate(_ name: String, high: CacheFormat, low: CacheFormat) -> CacheFormat {
            guard let raw = Int(query[name] ?? "") else { return high }
            // Jellyfin reports bits per second; Subsonic reports kbps.
            let kbps = raw >= 10_000 ? raw / 1_000 : raw
            return kbps == (low.subsonicMaxBitRate ?? -1) ? low : high
        }
        if let format = query["format"] {
            switch format {
            case "raw": return .flacOriginal
            case "aac": return bitrate("maxbitrate", high: .aac256, low: .aac128)
            case "opus": return .opus_128
            case "mp3": return bitrate("maxbitrate", high: .mp3_320, low: .mp3_192)
            default: return nil
            }
        }
        if let codec = query["audiocodec"] {
            switch codec {
            case "flac", "alac", "pcm", "pcm_s16le", "pcm_s24le": return .flacOriginal
            case "aac": return bitrate("audiobitrate", high: .aac256, low: .aac128)
            case "mp3": return bitrate("audiobitrate", high: .mp3_320, low: .mp3_192)
            case "opus": return .opus_128
            default: return nil
            }
        }
        if jellyfin?.playMethod == .transcode { return nil }
        return .flacOriginal
    }

    static func fallback(target: CacheFormat, currentKbps: Int?, protectedMix: Bool) -> CacheFormat? {
        guard !protectedMix, let rate = currentKbps, rate > 0 else { return nil }
        return [CacheFormat.aac256, .aac128].first {
            guard let kbps = $0.subsonicMaxBitRate else { return false }
            return kbps < rate && kbps <= (target.subsonicMaxBitRate ?? Int.max)
        }
    }
}
