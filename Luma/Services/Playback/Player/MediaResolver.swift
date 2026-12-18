// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import OSLog
import AVFAudio

private nonisolated struct JellyfinResolvedStream: Sendable {
    let url: URL
    let context: JellyfinPlaybackContext
    /// The route that produced this URL, so the caller can log the decision once.
    let route: JellyfinPlaybackRoute
    let reason: PlaybackDecisionPolicy.Reason
}

/// Main-actor inputs of one remote routing decision, read together.
private nonisolated struct RemoteRoutingSnapshot: Sendable {
    let allowsDolby: Bool
    let currentSongID: String
    let requestedRoute: JellyfinPlaybackRoute
    let usesCellularQuality: Bool
    let isLimited: Bool
    let configuredFormat: CacheFormat
    let ceiling: CacheFormat?
    let measuredRate: Double?
}

/// Single entry point for obtaining a playable URL for a given song.
/// Resolution order: downloaded → cached → stream.
/// PlayerService always calls this — it never contacts SwiftSonic directly.
actor MediaResolver: MediaResolverProtocol {
    private let downloadService: any DownloadServiceProtocol
    private let cacheService: any CacheServiceProtocol
    private let serverService: any ServerServiceProtocol
    private let serverState: ServerState
    private let streamingSettings: StreamingSettings
    private let mediaIdentityService: MediaIdentityService?
    private let jellyfinService: JellyfinService?
    private let libraryIndex: LibraryIndexService?
    /// Whether each server has been seen to make HE-AAC, for this session. Only a server
    /// answer about its encoder is remembered, never a network failure.
    private var highEfficiencySupport: [UUID: Bool] = [:]

    init(
        downloadService: any DownloadServiceProtocol,
        cacheService: any CacheServiceProtocol,
        serverService: any ServerServiceProtocol,
        serverState: ServerState,
        streamingSettings: StreamingSettings,
        mediaIdentityService: MediaIdentityService? = nil,
        jellyfinService: JellyfinService? = nil,
        libraryIndex: LibraryIndexService? = nil
    ) {
        self.downloadService = downloadService
        self.cacheService = cacheService
        self.serverService = serverService
        self.serverState = serverState
        self.streamingSettings = streamingSettings
        self.mediaIdentityService = mediaIdentityService
        self.jellyfinService = jellyfinService
        self.libraryIndex = libraryIndex
    }

    func preferredAtmosDownloadSong(for song: DisplayableSong, serverId: UUID) async -> DisplayableSong? {
        await MainActor.run {
            guard streamingSettings.preferDolbyAtmosDownload,
                  (try? serverState.requestIdentity(for: serverId)) != nil else { return nil }
            if AtmosVariantCatalogue.isAtmos(song) { return song }
            return libraryIndex?.preferredAtmosSong(for: song, serverId: serverId)
        }
    }

    func resolve(songId: String, serverId: UUID, song: DisplayableSong?) async throws -> MediaSource {
        try Task.checkCancellation()
        let choice = await MainActor.run { () -> (DisplayableSong, ServerRequestIdentity)? in
            guard streamingSettings.dolbyAtmosMode.prefersAtmosVariant(routeSupportsSpatialAudio: Self.routeSupportsSpatialAudio),
                  let song, song.id == songId,
                  let identity = try? serverState.requestIdentity(for: serverId),
                  let candidate = libraryIndex?.preferredAtmosSong(for: song, serverId: serverId) else { return nil }
            return (candidate, identity)
        }
        if let (candidate, identity) = choice {
            do {
                let source = try await resolveOriginal(songId: candidate.id, serverId: serverId, song: candidate)
                try Task.checkCancellation()
                guard await MainActor.run(body: { serverState.requestIsCurrent(identity) }) else { throw CancellationError() }
                return source.withPlaybackSong(candidate)
            } catch is CancellationError { throw CancellationError() }
            catch {
                guard await MainActor.run(body: { serverState.requestIsCurrent(identity) }) else { throw CancellationError() }
                Logger.player.debug("Atmos variant unavailable — using requested song")
            }
        }
        return try await resolveOriginal(songId: songId, serverId: serverId, song: song)
    }

    private static var routeSupportsSpatialAudio: Bool {
        let audioSession = AVAudioSession.sharedInstance()
        if audioSession.currentRoute.outputs.contains(where: \.isSpatialAudioEnabled) { return true }
        return audioSession.maximumOutputNumberOfChannels > 2
    }

    func resolveOriginal(songId: String, serverId: UUID, song requested: DisplayableSong?) async throws -> MediaSource {
        try Task.checkCancellation()
        // Recovery paths pass the playing copy; decide from the server's own values.
        let song = requested?.beforeConversion
        // Local files take priority over network routing and quality preferences. The stores
        // validate availability; a lossless preference must not trigger another download.
        let localURL = song.map(AtmosVariantCatalogue.isAtmos) == true
            ? await downloadService.downloadedOriginalURL(forSongId: songId, serverId: serverId)
            : await downloadService.downloadedURL(forSongId: songId, serverId: serverId)
        if let url = localURL {
            try Task.checkCancellation()
            return await applyingCDLossless(to: .downloaded(url), song: song)
        }
        if song.map(AtmosVariantCatalogue.isAtmos) != true,
           let url = await cacheService.cachedURL(forSongId: songId, serverId: serverId) {
            try Task.checkCancellation()
            // `cachedURL` already marked the hit as accessed; a separate `touch` repeated the
            // same SwiftData fetch on the way to the engine.
            return await applyingCDLossless(to: .cached(url), song: song)
        }
        // Reachability and the request identity come from the same main-actor turn.
        let (isOnline, identity) = try await MainActor.run {
            guard serverState.canUseServer else { return (false, ServerRequestIdentity?.none) }
            return (true, try serverState.requestIdentity(for: serverId))
        }
        guard isOnline, let identity else { throw LumaError.offlineUnavailable(songId: songId) }
        let source = try await resolveRemote(songId: songId, serverId: serverId, song: song, identity: identity)
        try Task.checkCancellation()
        guard await MainActor.run(body: { serverState.requestIsCurrent(identity) }) else { throw CancellationError() }
        return source
    }

    private func usesCDLosslessTier() async -> Bool {
        await MainActor.run {
            streamingSettings.formatForCurrentNetwork(isLimited: serverState.usesCellularQuality) == .losslessCD
        }
    }

    /// With the Lossless tier, a stored lossless file above 24-bit/44.1 kHz is
    /// played by Luma's engine, which renders it at 44.1 kHz. A lossy copy is
    /// left alone.
    private func applyingCDLossless(to source: MediaSource, song: DisplayableSong?) async -> MediaSource {
        guard let song, CDLosslessPolicy.needsConversion(song), await usesCDLosslessTier(),
              PCMTransitionFile.isStereoLossless(at: source.url) else { return source }
        Logger.resolver.info("[QUALITY] '\(song.id, privacy: .public)' lossless tier: local file converted on device")
        return source.withPlaybackSong(song.convertedToCDLossless(deliveredFormat: nil))
    }

    /// Lossless tier for an original above 24-bit/44.1 kHz. The server converts
    /// it when it offers the OpenSubsonic `transcoding` extension; otherwise
    /// the original is streamed and Luma's engine converts it.
    private func resolveCDLossless(songID: String, song: DisplayableSong, serverId: UUID,
                                   identity: ServerRequestIdentity) async throws -> MediaSource {
        let context = try await serverService.requestContext(serverID: serverId)
        guard context.identity == identity else { throw CancellationError() }
        let client = context.client
        let headers = context.credentials.customHeaders
        if let capabilities = try? await client.loadCapabilities(), capabilities.supports(.transcoding) {
            do {
                let decision = try await client.transcodeDecision(mediaId: songID, clientInfo: CDLosslessPolicy.clientInfo)
                try Task.checkCancellation()
                if CDLosslessPolicy.accepts(decision), let params = decision.transcodeParams,
                   let url = client.transcodeStreamURL(mediaId: songID, transcodeParams: params) {
                    let stream = decision.transcodeStream
                    Logger.resolver.info("[QUALITY] '\(songID, privacy: .public)' lossless tier: server converts to \(stream?.codec ?? "?", privacy: .public) \(stream?.audioBitdepth ?? 0, privacy: .public)-bit/\(stream?.audioSamplerate ?? 0, privacy: .public) Hz")
                    return .stream(url, customHeaders: headers,
                                   playbackSong: song.convertedToCDLossless(deliveredFormat: stream?.codec?.lowercased(),
                                                                             deliveredSampleRate: stream?.audioSamplerate,
                                                                             deliveredBitDepth: stream?.audioBitdepth))
                }
                Logger.resolver.info("[QUALITY] '\(songID, privacy: .public)' lossless tier: server declined (\(decision.errorReason ?? decision.transcodeReason?.joined(separator: ",") ?? "", privacy: .public))")
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                Logger.resolver.info("[QUALITY] '\(songID, privacy: .public)' lossless tier: decision failed: \(error.logSummary, privacy: .public)")
            }
        }
        guard let url = client.streamURL(id: songID, maxBitRate: nil, format: "raw") else {
            throw LumaError.mediaNotFound(songId: songID)
        }
        Logger.resolver.info("[QUALITY] '\(songID, privacy: .public)' lossless tier: converting on device")
        return .stream(url, customHeaders: headers, playbackSong: song.convertedToCDLossless(deliveredFormat: nil))
    }

    /// High Efficiency as Apple Music plays it: HE-AAC 64 kbps, when the server says it can
    /// make it. `nil` keeps the existing AAC 128 kbps request.
    private func resolveHighEfficiency(songID: String, song: DisplayableSong?, serverID: UUID,
                                       client: SwiftSonicClient, headers: [String: String]) async -> MediaSource? {
        guard let capabilities = try? await client.loadCapabilities(), capabilities.supports(.transcoding) else {
            highEfficiencySupport[serverID] = false
            return nil
        }
        do {
            let decision = try await client.transcodeDecision(mediaId: songID, clientInfo: HighEfficiencyAACPolicy.clientInfo)
            if let learned = HighEfficiencyAACPolicy.learnedSupport(from: decision) {
                highEfficiencySupport[serverID] = learned
            }
            guard HighEfficiencyAACPolicy.accepts(decision), let params = decision.transcodeParams,
                  let url = client.transcodeStreamURL(mediaId: songID, transcodeParams: params) else {
                Logger.resolver.info("[QUALITY] '\(songID, privacy: .public)' high efficiency: server cannot make HE-AAC (\(decision.transcodeStream?.audioProfile ?? decision.errorReason ?? "-", privacy: .public)), using AAC 128")
                return nil
            }
            let stream = decision.transcodeStream
            let kbps = stream?.audioBitrate.map { $0 >= 1_000 ? $0 / 1_000 : $0 } ?? HighEfficiencyAACPolicy.bitRateKbps
            Logger.resolver.info("[QUALITY] '\(songID, privacy: .public)' high efficiency: server makes HE-AAC \(kbps, privacy: .public) kbps")
            return .stream(url, customHeaders: headers,
                           playbackSong: song?.deliveredAsLossy(codec: "aac", bitRateKbps: kbps,
                                                                sampleRate: stream?.audioSamplerate))
        } catch {
            Logger.resolver.info("[QUALITY] '\(songID, privacy: .public)' high efficiency: decision failed: \(error.logSummary, privacy: .public)")
            return nil
        }
    }

    /// This is a *candidate*, not evidence the server honoured the codec/bitrate.
    func recoveryStream(song: DisplayableSong, serverID: UUID, format: CacheFormat) async throws -> MediaSource? {
        guard [.aac256, .aac128].contains(format), !AudioQualityClassifier.shouldSkipTranscoding(song),
              await MainActor.run(body: { serverState.isOnline && serverState.isServerReachable
                  && [.automatic, .openSubsonic].contains(streamingSettings.effectiveJellyfinRoute) }) else { return nil }
        let context = try await serverService.requestContext(serverID: serverID)
        guard let url = context.client.streamURL(id: song.id, maxBitRate: format.subsonicMaxBitRate,
                                                  format: format.subsonicFormat) else { return nil }
        return .stream(url, customHeaders: context.credentials.customHeaders)
    }

    /// Replaces a Jellyfin API stream that cannot start at a position. A lossy
    /// request keeps its codec and bit rate through OpenSubsonic `timeOffset`
    /// when the account can use it; otherwise the original file, which serves
    /// byte ranges.
    func positionableSource(replacing source: MediaSource, songID: String, serverID: UUID) async throws -> MediaSource? {
        guard source.isUnpositionableJellyfinStream else { return nil }
        let identity = try await MainActor.run { try serverState.requestIdentity(for: serverID) }
        let context = try await serverService.requestContext(serverID: serverID)
        guard context.identity == identity else { throw CancellationError() }
        let id = await MainActor.run {
            mediaIdentityService?.resolveCurrentID(songID, serverId: serverID, entityType: .song) ?? songID
        }
        let query = URLComponents(url: source.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name.lowercased() == name }?.value }
        let codec = value("audiocodec")?.split(separator: ",").first.map { $0.lowercased() }
        let kbps = (value("audiobitrate") ?? value("maxstreamingbitrate")).flatMap(Int.init).map { $0 / 1_000 }
        let headers = context.credentials.customHeaders
        // Playback reports stay with the Jellyfin session that began the song.
        func reporting(_ method: JellyfinPlayMethod, _ route: JellyfinPlaybackRoute?) -> JellyfinPlaybackContext? {
            source.jellyfinPlaybackContext.map {
                JellyfinPlaybackContext(itemID: $0.itemID, mediaSourceID: $0.mediaSourceID,
                                        playSessionID: $0.playSessionID, playMethod: method, route: route ?? $0.route)
            }
        }
        func replacement(_ url: URL, offset: Bool, _ jellyfin: JellyfinPlaybackContext?) -> MediaSource {
            .stream(url, customHeaders: headers, jellyfin: jellyfin, supportsTranscodeOffset: offset,
                    playbackSong: source.playbackSong)
        }
        if let codec, ["aac", "mp3", "opus"].contains(codec),
           let url = context.client.streamURL(id: id, maxBitRate: kbps, format: codec),
           url.path.lowercased().contains("/rest/"),
           (try? await context.client.loadCapabilities())?.supports("transcodeOffset") == true {
            try Task.checkCancellation()
            return replacement(url, offset: true, reporting(.transcode, nil))
        }
        try Task.checkCancellation()
        guard let url = context.client.streamURL(id: id, maxBitRate: nil, format: "raw") else { return nil }
        return replacement(url, offset: false, reporting(.directPlay, .originalFile))
    }

    /// Upgrade the same recording only. A lossy offline/cache copy must not mask the original,
    /// and a new Atmos preference must not substitute a different master halfway through a song.
    func resolveLosslessUpgrade(song: DisplayableSong, serverId: UUID) async throws -> MediaSource? {
        guard PlaybackDecisionPolicy.preservesLosslessOriginal(song: song) else { return nil }
        let identity = try await MainActor.run { try serverState.requestIdentity(for: serverId) }
        let permitted = await MainActor.run {
            serverState.playbackNetworkPath?.allowsLosslessUpgrade == true
                && streamingSettings.allowsWiFiLosslessUpgrade
        }
        guard permitted else { return nil }
        if let local = await downloadService.downloadedOriginalURL(forSongId: song.id, serverId: serverId) {
            try Task.checkCancellation()
            guard await MainActor.run(body: { serverState.requestIsCurrent(identity) }) else { throw CancellationError() }
            return .downloaded(local)
        }
        let source = try await resolveRemote(songId: song.id, serverId: serverId, song: song, identity: identity)
        try Task.checkCancellation()
        guard await MainActor.run(body: { serverState.requestIsCurrent(identity) }) else { throw CancellationError() }
        guard !AudioQualityClassifier.isLossyTranscodeStream(source), !source.isLiveStream else { return nil }
        return source
    }

    private func resolveRemote(songId: String, serverId: UUID, song: DisplayableSong?, identity: ServerRequestIdentity) async throws -> MediaSource {
        // Every main-actor input of the routing decision is read in one turn. These used to be
        // five sequential hops, each of which waited behind the UI update a tap had just caused.
        let isDolby = song.map(AudioQualityClassifier.isDolbyAudio) == true
        let routing = await MainActor.run { () -> RemoteRoutingSnapshot in
            let metered = serverState.usesCellularQuality
            return RemoteRoutingSnapshot(
                allowsDolby: !isDolby || streamingSettings.allowsRemoteDolbyAtmos(isCellular: serverState.isCellularConnection),
                currentSongID: mediaIdentityService?.resolveCurrentID(songId, serverId: serverId, entityType: .song) ?? songId,
                requestedRoute: streamingSettings.effectiveJellyfinRoute,
                usesCellularQuality: metered,
                isLimited: serverState.isLimitedNetwork,
                configuredFormat: streamingSettings.formatForCurrentNetwork(isLimited: metered),
                ceiling: streamingSettings.adaptiveStreamingCeiling(isLimited: metered),
                measuredRate: serverState.measuredBytesPerSecond
            )
        }
        guard routing.allowsDolby else { throw LumaError.dolbyAtmosCellularRestricted }
        let currentSongID = routing.currentSongID
        let preserveBitstream = song.map { AudioQualityClassifier.shouldSkipTranscoding($0) } ?? false
        let requestedRoute = routing.requestedRoute
        let jellyfinItemID = NavidromeJellyfinIDCodec.jellyfinGUID(fromCanonicalID: currentSongID)
        let usesJellyfinTransport = PlaybackDecisionPolicy.usesJellyfinTransport(
            hasJellyfinService: jellyfinService != nil && requestedRoute != .openSubsonic,
            jellyfinItemID: jellyfinItemID
        )

        if requestedRoute != .automatic, requestedRoute != .openSubsonic, !usesJellyfinTransport {
            throw LumaError.playbackMethodUnavailable
        }

        // Cost/constrained flags still budget optional downloads; only the active
        // transport selects the user's streaming preference.
        let usesCellularQuality = routing.usesCellularQuality
        let isLimited = routing.isLimited
        let configuredFormat = routing.configuredFormat
        let ceiling = routing.ceiling
        let measuredRate = routing.measuredRate
        try Task.checkCancellation()
        if configuredFormat == .losslessCD, !preserveBitstream, let song, CDLosslessPolicy.needsConversion(song),
           requestedRoute == .automatic || requestedRoute == .openSubsonic {
            return try await resolveCDLossless(songID: currentSongID, song: song, serverId: serverId, identity: identity)
        }
        let effectiveFormat = StreamContinuityPolicy.selectedFormat(
            configured: configuredFormat,
            sourceBitRateKbps: song?.bitRate,
            ceiling: ceiling,
            isLimited: usesCellularQuality
        )
        let preserveLossless = requestedRoute == .automatic
            && AdaptiveQualityPolicy.carriesOriginalBytes(effectiveFormat)
            && (configuredFormat == .matchStream || configuredFormat == .flacOriginal)
            && PlaybackDecisionPolicy.preservesLosslessOriginal(song: song)
        let selectedFormat: CacheFormat = preserveLossless ? .flacOriginal : AdaptiveQualityPolicy.transportFormat(effectiveFormat)
        let streamFormat = StreamContinuityPolicy.requestFormat(selectedFormat, route: requestedRoute, song: song)
        try Task.checkCancellation()
        let context = try await serverService.requestContext(serverID: serverId)
        guard context.identity == identity else { throw CancellationError() }
        let client = context.client
        let credentials = context.credentials
        try Task.checkCancellation()
        // Direct originals avoid capability/authentication/PlaybackInfo round trips and cannot
        // inherit a Jellyfin universal endpoint's default AAC encoder. Cache hits still win above.
        if requestedRoute == .automatic,
           PlaybackDecisionPolicy.canStreamOriginalImmediately(format: streamFormat, song: song),
           let url = client.streamURL(id: currentSongID, maxBitRate: nil, format: "raw") {
            Logger.resolver.info("[ROUTE] original stream without negotiation id=\(currentSongID, privacy: .public)")
            return .stream(url, customHeaders: credentials.customHeaders)
        }
        // The bitrate this connection may actually use, in bit/s. It travels to the server as
        // `MaxStreamingBitrate` so a Jellyfin implementation answers Direct Play vs Transcoding for
        // *this* link, and it is also the ceiling the client-side decision checks against.
        let ceilingKbps = streamFormat.subsonicMaxBitRate.map(Double.init)
        let ceilingBitsPerSecond = ceilingKbps.map { Int($0 * 1_000) }
        // One line that explains the whole decision: with it, "Automatic played a lossy stream" is
        // answerable from a device log without re-deriving the policy.
        Logger.resolver.info(
            "[QUALITY] '\(currentSongID, privacy: .public)' configured=\(configuredFormat.rawValue, privacy: .public) source=\(song?.bitRate ?? -1, privacy: .public)kbps measured=\(measuredRate.map { Int($0) } ?? -1, privacy: .public)B/s meteredOrConstrained=\(usesCellularQuality, privacy: .public) → format=\(streamFormat.rawValue, privacy: .public) ceilingKbps=\(ceilingKbps.map { Int($0) } ?? -1, privacy: .public) (limitedNetwork=\(isLimited, privacy: .public))"
        )

        if (requestedRoute == .automatic || requestedRoute == .openSubsonic), !preserveBitstream,
           HighEfficiencyAACPolicy.shouldNegotiate(configured: configuredFormat, requested: streamFormat, song: song),
           highEfficiencySupport[serverId] != false,
           let source = await resolveHighEfficiency(songID: currentSongID, song: song, serverID: serverId,
                                                    client: client, headers: credentials.customHeaders) {
            return source
        }

        // A concrete lossy format is already a complete route decision. Going through
        // PlaybackInfo first costs a round trip and Navidrome can omit MediaSources,
        // making an otherwise valid conversion look like an unknown raw source.
        if (requestedRoute == .automatic || requestedRoute == .openSubsonic),
           streamFormat != .flacOriginal, !preserveBitstream,
           let format = streamFormat.subsonicFormat,
           let url = client.streamURL(id: currentSongID,
                                      maxBitRate: streamFormat.subsonicMaxBitRate,
                                      format: format) {
            Logger.resolver.info("[ROUTE] '\(currentSongID, privacy: .public)' → requested \(format, privacy: .public) transcode")
            let source = MediaSource.stream(url, customHeaders: credentials.customHeaders)
            if source.supportsTranscodeOffset { return source }
            let capabilities = try? await client.loadCapabilities()
            try Task.checkCancellation()
            return .stream(url, customHeaders: credentials.customHeaders,
                           supportsTranscodeOffset: capabilities?.supports("transcodeOffset") == true)
        }

        if usesJellyfinTransport, let jellyfinService, let jellyfinID = jellyfinItemID {
            // Carrying the constraints is the point: an empty PlaybackInfo body makes the server
            // answer "Direct Play is fine" for a lossless original even on a 1 Mbps link.
            let constraints = JellyfinPlaybackInfoRequest(
                MaxStreamingBitrate: ceilingBitsPerSecond,
                DeviceProfile: iOSAudioCapability.deviceProfile(maxStreamingBitrate: ceilingBitsPerSecond, preferLossless: streamFormat == .flacOriginal && requestedRoute == .automatic)
            )
            do {
                let resolveStream: @Sendable (JellyfinClient) async throws -> JellyfinResolvedStream? = { jellyfinClient in
                    // Explicit routes build their endpoint directly and do not depend on PlaybackInfo.
                    let playbackInfo = requestedRoute == .automatic
                        ? try await jellyfinClient.playbackInfo(itemID: jellyfinID, request: constraints)
                        : JellyfinPlaybackInfo(mediaSources: [], playSessionId: nil)
                    try Task.checkCancellation()
                    let mediaSource = playbackInfo.mediaSources.first
                    let audioStream = mediaSource?.defaultAudioStream
                    let outcome = PlaybackDecisionPolicy.decide(PlaybackDecisionPolicy.Inputs(
                        requestedRoute: requestedRoute,
                        supportsDirectPlay: mediaSource?.supportsDirectPlay,
                        supportsDirectStream: mediaSource?.supportsDirectStream,
                        supportsTranscoding: mediaSource?.supportsTranscoding,
                        supportsHLSTranscoding: mediaSource?.transcodingSubProtocol?.lowercased() == "hls"
                            && mediaSource?.transcodingURL != nil,
                        sourceBitRate: mediaSource?.bitrate,
                        container: mediaSource?.container,
                        codec: audioStream?.codec,
                        sampleRate: audioStream?.sampleRate,
                        bitDepth: audioStream?.bitDepth,
                        ceilingBitsPerSecond: ceilingBitsPerSecond,
                        requiresBitstream: preserveBitstream,
                        sourceIsLocal: false,
                        preferLossless: streamFormat == .flacOriginal,
                        requiresLossyEncoding: streamFormat != .flacOriginal,
                        isCellular: false
                    ))
                    let selectedRoute = outcome.route

                    let codec = Self.jellyfinCodec(for: streamFormat)
                    let bitrate = ceilingBitsPerSecond ?? streamFormat.subsonicMaxBitRate.map { $0 * 1_000 }
                    let routeURL: URL?
                    let playMethod: JellyfinPlayMethod
                    switch selectedRoute {
                    case .directPlay:
                        routeURL = jellyfinClient.directStreamURL(
                            itemID: jellyfinID,
                            container: mediaSource?.container,
                            mediaSourceID: mediaSource?.id,
                            playSessionID: playbackInfo.playSessionId
                        )
                        playMethod = mediaSource?.supportsDirectPlay == true ? .directPlay : .directStream
                    case .universal:
                        if outcome.reason == .explicitRoute {
                            routeURL = jellyfinClient.universalAudioURL(
                                itemID: jellyfinID, container: Self.jellyfinContainer(for: streamFormat),
                                audioCodec: codec, maxStreamingBitrate: bitrate,
                                mediaSourceID: mediaSource?.id, playSessionID: playbackInfo.playSessionId,
                                staticStream: false
                            )
                        } else {
                            // Keep the stable offset-capable progressive route for Automatic.
                            routeURL = jellyfinClient.progressiveAudioURL(
                                itemID: jellyfinID, container: Self.jellyfinContainer(for: streamFormat),
                                audioCodec: codec, audioBitRate: bitrate,
                                mediaSourceID: mediaSource?.id, playSessionID: playbackInfo.playSessionId
                            )
                        }
                        playMethod = .transcode
                    case .hls:
                        // Preserve the server's segment/session/codec parameters. A hand-built URL
                        // can restart a different transcode or discard the negotiated profile.
                        routeURL = mediaSource?.transcodingURL.flatMap { jellyfinClient.transcodingStreamURL($0) }
                            ?? jellyfinClient.hlsURL(
                            itemID: jellyfinID,
                            audioCodec: codec,
                            maxStreamingBitrate: bitrate,
                            mediaSourceID: mediaSource?.id,
                            playSessionID: playbackInfo.playSessionId
                        )
                        playMethod = .transcode
                    case .originalFile:
                        routeURL = jellyfinClient.originalFileURL(
                            itemID: jellyfinID,
                            mediaSourceID: mediaSource?.id,
                            playSessionID: playbackInfo.playSessionId
                        )
                        playMethod = .directPlay
                    case .automatic, .openSubsonic:
                        return nil
                    }
                    guard let routeURL else { return nil }
                    return JellyfinResolvedStream(
                        url: routeURL,
                        context: JellyfinPlaybackContext(
                            itemID: jellyfinID,
                            mediaSourceID: mediaSource?.id,
                            playSessionID: playbackInfo.playSessionId,
                            playMethod: playMethod,
                            route: selectedRoute
                        ),
                        route: selectedRoute,
                        reason: outcome.reason
                    )
                }
                let resolved: JellyfinResolvedStream?
                if requestedRoute == .automatic {
                    resolved = try await jellyfinService.perform(feature: .playbackInfo, operation: resolveStream)
                } else {
                    let jellyfinClient = try await jellyfinService.authenticatedClient()
                    resolved = try await resolveStream(jellyfinClient)
                }
                try Task.checkCancellation()
                if let resolved {
                    Logger.resolver.info(
                        "[ROUTE] '\(currentSongID, privacy: .public)' → \(resolved.route.rawValue, privacy: .public) (reason=\(resolved.reason.rawValue, privacy: .public), ceiling=\(ceilingBitsPerSecond ?? -1, privacy: .public)bps, limited=\(isLimited, privacy: .public))"
                    )
                    return .stream(
                        resolved.url,
                        customHeaders: credentials.customHeaders,
                        jellyfin: resolved.context
                    )
                }
                if requestedRoute != .automatic { throw LumaError.playbackMethodUnavailable }
                Logger.resolver.debug(
                    "[ROUTE] '\(currentSongID, privacy: .public)' → OpenSubsonic fallback (no Jellyfin stream resolved, ceiling=\(ceilingBitsPerSecond ?? -1, privacy: .public)bps)"
                )
            } catch {
                try Task.checkCancellation()
                if requestedRoute != .automatic { throw error }
                Logger.resolver.debug(
                    "Jellyfin playback route unavailable for '\(currentSongID, privacy: .public)' — falling back to OpenSubsonic: \(error.logSummary, privacy: .public)"
                )
            }
        }

        try Task.checkCancellation()
        var maxBitRate = streamFormat.subsonicMaxBitRate
        var format = streamFormat.subsonicFormat

        if preserveBitstream {
            maxBitRate = nil
            format = "raw"
            Logger.resolver.info(
                "Skipping transcode for Dolby/multichannel '\(songId, privacy: .public)' (channels=\(song?.channelCount ?? 0), bitRate=\(song?.bitRate ?? 0))"
            )
        }

        guard let streamURL = client.streamURL(id: currentSongID, maxBitRate: maxBitRate, format: format) else {
            throw LumaError.mediaNotFound(songId: currentSongID)
        }
        Logger.resolver.debug(
            "Resolved '\(currentSongID, privacy: .public)' as stream (limited=\(isLimited, privacy: .public), format=\(format ?? "default", privacy: .public), measured=\(measuredRate.map { Int($0) } ?? -1, privacy: .public)B/s)"
        )
        return .stream(streamURL, customHeaders: credentials.customHeaders)
    }

    private nonisolated static func jellyfinCodec(for cacheFormat: CacheFormat) -> String {
        switch cacheFormat {
        case .aac256, .aac128: return "aac"
        case .mp3_320, .mp3_192: return "mp3"
        case .opus_128: return "opus"
        case .flacOriginal, .matchStream, .losslessCD: return "flac"
        }
    }

    /// Every transcode container carries the codec's own name. For AAC that means ADTS, which
    /// can be decoded before encoding finishes; a progressive MP4 may put its index at EOF,
    /// forcing a range request or a whole-file wait before audio is available.
    private nonisolated static func jellyfinContainer(for cacheFormat: CacheFormat) -> String {
        jellyfinCodec(for: cacheFormat)
    }

    func resolveRadio(_ station: InternetRadioStation) async throws -> MediaSource {
        try Task.checkCancellation()
        let stationID = station.id
        guard let liveURL = URL(string: station.streamUrl) else {
            Logger.resolver.error("Invalid stream URL for radio station '\(stationID, privacy: .public)': \(station.streamUrl, privacy: .private)")
            throw LumaError.mediaNotFound(songId: stationID)
        }
        // Radio is never downloaded or cached, so offline it simply has no source.
        guard await MainActor.run(body: { serverState.isOnline }) else {
            Logger.resolver.warning("Radio '\(stationID, privacy: .public)' not available offline.")
            throw LumaError.offlineUnavailable(songId: stationID)
        }

        let stationHeaders = try await serverService.activeCredentials().customHeaders
        Logger.resolver.debug("Resolved radio '\(stationID, privacy: .public)' as live stream.")
        return .liveStream(liveURL, customHeaders: stationHeaders, stationId: stationID)
    }
}
