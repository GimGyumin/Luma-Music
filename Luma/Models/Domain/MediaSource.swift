// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

nonisolated struct JellyfinPlaybackContext: Sendable {
    let itemID: String
    let mediaSourceID: String?
    let playSessionID: String?
    let playMethod: JellyfinPlayMethod
    let route: JellyfinPlaybackRoute?

    init(itemID: String, mediaSourceID: String?, playSessionID: String?,
         playMethod: JellyfinPlayMethod, route: JellyfinPlaybackRoute? = nil) {
        self.itemID = itemID
        self.mediaSourceID = mediaSourceID
        self.playSessionID = playSessionID
        self.playMethod = playMethod
        self.route = route
    }
}

nonisolated enum MediaSource: Sendable {
    case downloaded(URL, playbackSong: DisplayableSong? = nil)
    case cached(URL, playbackSong: DisplayableSong? = nil)
    /// Remote stream of a finite-duration song. Custom headers must be injected
    /// into every request to reach Cloudflare-protected (or other reverse-proxy) hosts.
    case stream(URL, customHeaders: [String: String], jellyfin: JellyfinPlaybackContext? = nil,
                supportsTranscodeOffset: Bool = false, playbackSong: DisplayableSong? = nil)
    /// Live audio stream (Internet Radio Station). Infinite-duration, not scrubbable,
    /// not cacheable. Custom headers may be required when the radio host is reached
    /// via the user's Navidrome reverse proxy.
    case liveStream(URL, customHeaders: [String: String], stationId: String)

    /// Actual server file identity/audio metadata. The queue and UI keep the requested song.
    var playbackSong: DisplayableSong? {
        switch self {
        case .downloaded(_, let song), .cached(_, let song), .stream(_, _, _, _, let song): return song
        case .liveStream: return nil
        }
    }

    func withPlaybackSong(_ song: DisplayableSong) -> MediaSource {
        switch self {
        case .downloaded(let url, _): return .downloaded(url, playbackSong: song)
        case .cached(let url, _): return .cached(url, playbackSong: song)
        case .stream(let url, let headers, let context, let offset, _):
            return .stream(url, customHeaders: headers, jellyfin: context, supportsTranscodeOffset: offset, playbackSong: song)
        case .liveStream: return self
        }
    }

    var visualizationSourceType: String {
        switch self {
        case .downloaded: "downloaded"
        case .cached: "cached"
        case .stream, .liveStream: "streamed"
        }
    }

    var url: URL {
        switch self {
        case .downloaded(let url, _), .cached(let url, _):
            return url
        case .stream(let url, _, _, _, _), .liveStream(let url, _, _):
            return url
        }
    }

    var customHeaders: [String: String] {
        switch self {
        case .downloaded, .cached:
            return [:]
        case .stream(_, let headers, _, _, _), .liveStream(_, let headers, _):
            return headers
        }
    }

    var jellyfinPlaybackContext: JellyfinPlaybackContext? {
        guard case .stream(_, _, let context, _, _) = self else { return nil }
        return context
    }

    /// These continuous OpenSubsonic responses can be decoded from their beginning. A user
    /// scrub still opens the server's time-based native path when the extension is available.
    var isProgressivePCMTranscode: Bool {
        guard case .stream(let url, _, let jellyfin, _, _) = self, jellyfin == nil,
              url.path.lowercased().contains("/rest/"),
              ["stream", "stream.view"].contains(url.lastPathComponent.lowercased()),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              !items.contains(where: { $0.name.lowercased() == "timeoffset" }),
              let format = items.first(where: { $0.name.lowercased() == "format" })?.value?.lowercased()
        else { return false }
        return format == "mp3" || format == "aac"
    }

    var supportsTranscodeOffset: Bool {
        guard case .stream(_, _, _, let supported, _) = self else { return false }
        return supported && !isUnpositionableJellyfinStream
    }

    var isJellyfinUniversal: Bool {
        guard case .stream(let url, _, _, _, _) = self else { return false }
        return url.path.lowercased().contains("/audio/") && url.lastPathComponent.lowercased() == "universal"
    }

    /// Audio served through the Jellyfin API, in any delivery mode.
    var isJellyfinMedia: Bool {
        guard case .stream(let url, _, let context, _, _) = self else { return false }
        if context != nil { return true }
        let path = url.path.lowercased()
        return path.contains("/audio/") || (path.contains("/items/") && url.lastPathComponent.lowercased() == "file")
    }

    /// A Jellyfin API response that is encoded as it is sent (progressive,
    /// Universal or HLS). Navidrome's implementation does not read
    /// `StartTimeTicks`, its HLS playlist is one segment for the whole song, and
    /// there are no byte ranges: a position is reached only by receiving
    /// everything before it (docs/RESPONSIVENESS_AND_AAC_PLAYBACK.md).
    var isUnpositionableJellyfinStream: Bool {
        guard case .stream(let url, _, _, _, _) = self, url.path.lowercased().contains("/audio/") else { return false }
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".m3u8") { return true }
        guard name == "universal" || name == "stream" || name.hasPrefix("stream.") else { return false }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains {
            $0.name.lowercased() == "static" && $0.value?.lowercased() == "true"
        } != true
    }

    /// The server encodes from a media-time offset; byte seeking a growing transcode is unreliable.
    /// Preserve authentication, codec, bitrate and reverse-proxy parameters verbatim.
    /// OpenSubsonic `getTranscodeStream` (Lossless tier). It takes a time
    /// offset in seconds by specification, but it is not marked as a
    /// transcode-offset source: that would hand it to the system player and
    /// rule out a blend.
    var isOpenSubsonicTranscodeStream: Bool {
        guard case .stream(let url, _, nil, _, _) = self else { return false }
        return url.path.lowercased().hasSuffix("/rest/gettranscodestream.view")
            || url.path.lowercased().hasSuffix("/rest/gettranscodestream")
    }

    func transcodeRequest(at position: TimeInterval) -> (url: URL, offset: TimeInterval)? {
        // From the start, the plain URL is the same stream.
        if !supportsTranscodeOffset, isOpenSubsonicTranscodeStream, position < 1 { return nil }
        guard supportsTranscodeOffset || isOpenSubsonicTranscodeStream, position.isFinite,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let offset = max(0, position.rounded(.down))
        guard offset < Double(Int64.max) else { return nil }
        let parameter = isOpenSubsonicTranscodeStream ? "offset" : "timeOffset"
        var query = components.queryItems ?? []
        query.removeAll { $0.name.lowercased() == parameter.lowercased() }
        query.append(URLQueryItem(name: parameter, value: String(Int64(offset))))
        components.queryItems = query
        guard let requestURL = components.url else { return nil }
        return (requestURL, offset)
    }

    /// Whether this source represents a live stream (radio) — non-scrubbable, infinite duration.
    var isLiveStream: Bool {
        if case .liveStream = self { return true }
        return false
    }

    /// True when the audio is already on this device, so reading it costs no network.
    var isLocal: Bool {
        switch self {
        case .downloaded, .cached:
            return true
        case .stream, .liveStream:
            return false
        }
    }
}
