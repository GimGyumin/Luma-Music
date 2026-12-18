// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import Foundation

nonisolated enum JellyfinClientError: Error, Sendable, Equatable {
    case invalidBaseURL
    case unavailable(statusCode: Int)
    case authenticationRequired
    case malformedResponse
    case quickConnectDisabled
    case quickConnectInitializationTimedOut
    case quickConnectTimedOut
    case missingAuthenticatedUser
}

/// A small, testable Jellyfin HTTP boundary. It never derives a Jellyfin GUID from another ID.
/// Callers must pass IDs exactly as returned by the server.
nonisolated final class JellyfinClient: @unchecked Sendable {
    let baseURL: URL
    private let accessToken: String?
    private let customHeaders: [String: String]
    private let urlSession: URLSession
    private let deviceID: String
    private let deviceName: String
    private let clientName: String
    private let clientVersion: String

    init(
        serverBaseURL: URL,
        accessToken: String? = nil,
        customHeaders extraHeaders: [String: String] = [:],
        deviceID: String,
        deviceName: String = "Apple Device",
        clientName: String = "Luma",
        clientVersion: String = "1",
        session: URLSession = .shared
    ) throws {
        guard let normalizedBase = Self.jellyfinBaseURL(from: serverBaseURL) else {
            throw JellyfinClientError.invalidBaseURL
        }
        baseURL = normalizedBase
        self.accessToken = accessToken
        customHeaders = extraHeaders
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.clientName = clientName
        self.clientVersion = clientVersion
        urlSession = session
    }

    static func jellyfinBaseURL(from serverBaseURL: URL) -> URL? {
        guard var components = URLComponents(url: serverBaseURL, resolvingAgainstBaseURL: false),
              components.scheme != nil, components.host != nil else { return nil }
        var path = components.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        if path == "/" { path = "" }
        if !path.lowercased().hasSuffix("/jellyfin") {
            path += "/jellyfin"
        }
        components.path = path
        components.query = nil
        components.fragment = nil
        return components.url
    }

    func publicSystemInfo() async throws -> JellyfinPublicSystemInfo {
        try await request("System/Info/Public", authenticated: false)
    }

    func authenticate(username: String, password: String) async throws -> JellyfinAuthenticationResult {
        struct Body: Encodable { let Username: String; let Pw: String }
        return try await request("Users/AuthenticateByName", method: "POST", body: Body(Username: username, Pw: password), authenticated: false)
    }

    func publicUsers() async throws -> [JellyfinUser] {
        try await request("Users/Public", authenticated: false)
    }

    func quickConnectEnabled() async throws -> Bool {
        try await request("QuickConnect/Enabled", authenticated: false)
    }

    func initiateQuickConnect() async throws -> JellyfinQuickConnectState {
        try await request("QuickConnect/Initiate", method: "POST", authenticated: false)
    }

    func quickConnectState(secret: String) async throws -> JellyfinQuickConnectState {
        try await request("QuickConnect/Connect", query: [URLQueryItem(name: "Secret", value: secret)], authenticated: false)
    }

    func authenticateQuickConnect(secret: String) async throws -> JellyfinAuthenticationResult {
        struct Body: Encodable { let Secret: String }
        return try await request("Users/AuthenticateWithQuickConnect", method: "POST", body: Body(Secret: secret), authenticated: false)
    }

    func currentUser() async throws -> JellyfinUser {
        try await request("Users/Me")
    }

    func item(itemID: String, userID: String? = nil) async throws -> JellyfinItem {
        let path = userID.map { "Users/\($0)/Items/\(itemID)" } ?? "Items/\(itemID)"
        return try await request(path)
    }

    func items(userID: String? = nil, query: JellyfinItemsQuery = JellyfinItemsQuery()) async throws -> JellyfinItemsResponse {
        let path = userID.map { "Users/\($0)/Items" } ?? "Items"
        return try await request(path, query: query.queryItems)
    }

    func genres(musicOnly: Bool = true, query: JellyfinItemsQuery = JellyfinItemsQuery()) async throws -> JellyfinItemsResponse {
        try await request(musicOnly ? "MusicGenres" : "Genres", query: query.queryItems)
    }

    /// Playback info with no client constraints — the legacy empty-body request.
    func playbackInfo(itemID: String, userID: String? = nil) async throws -> JellyfinPlaybackInfo {
        var query: [URLQueryItem] = []
        if let userID { query.append(URLQueryItem(name: "UserId", value: userID)) }
        return try await request(
            "Items/\(itemID)/PlaybackInfo",
            method: "POST",
            query: query,
            body: Optional<EmptyBody>.none
        )
    }

    /// `POST /Items/{id}/PlaybackInfo` carrying this device's decoding capability and the current
    /// connection's bitrate ceiling, so the server answers Direct Play vs Transcoding for *this* link
    /// instead of for a hypothetical fast one.
    func playbackInfo(
        itemID: String,
        userID: String? = nil,
        request constraints: JellyfinPlaybackInfoRequest
    ) async throws -> JellyfinPlaybackInfo {
        var query: [URLQueryItem] = []
        if let userID { query.append(URLQueryItem(name: "UserId", value: userID)) }
        var body = constraints
        if body.UserId == nil { body.UserId = userID }
        return try await request("Items/\(itemID)/PlaybackInfo", method: "POST", query: query, body: body)
    }

    func lyrics(itemID: String) async throws -> JellyfinLyricsResult {
        try await request("Audio/\(itemID)/Lyrics")
    }

    func instantMix(
        itemID: String,
        source: JellyfinInstantMixSource = .item,
        userID: String? = nil,
        limit: Int = 50
    ) async throws -> JellyfinItemsResponse {
        var query = [URLQueryItem(name: "Limit", value: String(limit))]
        if let userID { query.append(URLQueryItem(name: "UserId", value: userID)) }
        if source == .genre {
            query.append(URLQueryItem(name: "id", value: itemID))
            return try await request("MusicGenres/InstantMix", query: query)
        }
        return try await request("\(source.rawValue)/\(itemID)/InstantMix", query: query)
    }

    func createPlaylist(name: String, userID: String, itemIDs: [String] = [], isPublic: Bool = false) async throws -> JellyfinItem {
        struct Body: Encodable {
            let Name: String
            let UserId: String
            let Ids: [String]
            let IsPublic: Bool
        }
        return try await request("Playlists", method: "POST", body: Body(Name: name, UserId: userID, Ids: itemIDs, IsPublic: isPublic))
    }

    func playlistItems(playlistID: String, userID: String? = nil, startIndex: Int? = nil, limit: Int? = nil) async throws -> JellyfinItemsResponse {
        var query: [URLQueryItem] = []
        if let startIndex { query.append(URLQueryItem(name: "StartIndex", value: String(startIndex))) }
        if let limit { query.append(URLQueryItem(name: "Limit", value: String(limit))) }
        if let userID { query.append(URLQueryItem(name: "UserId", value: userID)) }
        return try await request("Playlists/\(playlistID)/Items", query: query)
    }

    func playlist(playlistID: String) async throws -> JellyfinPlaylistInfo {
        try await request("Playlists/\(playlistID)")
    }

    /// Updates only the supplied fields. Supplying `itemIDs: []` explicitly clears the playlist.
    func updatePlaylist(playlistID: String, name: String? = nil, isPublic: Bool? = nil, itemIDs: [String]? = nil) async throws {
        struct Body: Encodable {
            let Name: String?
            let IsPublic: Bool?
            let Ids: [String]?
        }
        try await requestWithoutResponse(
            "Playlists/\(playlistID)",
            method: "POST",
            body: Body(Name: name, IsPublic: isPublic, Ids: itemIDs)
        )
    }

    func replacePlaylistItems(playlistID: String, itemIDs: [String]) async throws {
        try await updatePlaylist(playlistID: playlistID, itemIDs: itemIDs)
    }

    func deletePlaylist(playlistID: String) async throws {
        try await requestWithoutResponse("Items/\(playlistID)", method: "DELETE")
    }

    /// Navidrome expands album, artist and playlist container IDs into their tracks server-side.
    func addToPlaylist(
        playlistID: String,
        itemIDs: [String],
        userID: String? = nil,
        position: Int? = nil
    ) async throws {
        var query = [URLQueryItem(name: "Ids", value: itemIDs.joined(separator: ","))]
        if let userID { query.append(URLQueryItem(name: "UserId", value: userID)) }
        if let position { query.append(URLQueryItem(name: "position", value: String(position))) }
        try await requestWithoutResponse("Playlists/\(playlistID)/Items", method: "POST", query: query, body: EmptyBody())
    }

    /// `entryIDs` are PlaylistItemId occurrence IDs, not media item IDs. This preserves
    /// duplicate tracks and removes/reorders the exact occurrence selected by the user.
    func removeFromPlaylist(playlistID: String, entryIDs: [String]) async throws {
        let query = [URLQueryItem(name: "EntryIds", value: entryIDs.joined(separator: ","))]
        try await requestWithoutResponse("Playlists/\(playlistID)/Items", method: "DELETE", query: query)
    }

    func uploadPlaylistArtwork(playlistID: String, data: Data, mimeType: String) async throws {
        _ = try await performData(
            "Items/\(playlistID)/Images/Primary",
            method: "POST",
            contentType: mimeType,
            data: data,
            authenticated: true
        )
    }

    func setFavorite(itemID: String, userID: String, favorite: Bool) async throws {
        let method = favorite ? "POST" : "DELETE"
        try await requestWithoutResponse("Users/\(userID)/FavoriteItems/\(itemID)", method: method)
    }

    /// Jellyfin ratings are like/dislike values. Pass nil to clear the rating.
    func setRating(itemID: String, userID: String, liked: Bool?) async throws {
        let path = "Users/\(userID)/Items/\(itemID)/Rating"
        if let liked {
            try await requestWithoutResponse(
                path,
                method: "POST",
                query: [URLQueryItem(name: "Likes", value: liked ? "true" : "false")],
                body: EmptyBody()
            )
        } else {
            try await requestWithoutResponse(path, method: "DELETE")
        }
    }

    func reportPlaybackStarted(
        itemID: String,
        positionTicks: Int64 = 0,
        playSessionID: String? = nil,
        mediaSourceID: String? = nil,
        playMethod: JellyfinPlayMethod? = nil
    ) async throws {
        try await reportPlayback(path: "Sessions/Playing", itemID: itemID, positionTicks: positionTicks, playSessionID: playSessionID, mediaSourceID: mediaSourceID, playMethod: playMethod)
    }

    func reportPlaybackProgress(
        itemID: String,
        positionTicks: Int64,
        playSessionID: String? = nil,
        isPaused: Bool? = nil,
        isMuted: Bool? = nil,
        volumeLevel: Int? = nil,
        repeatMode: JellyfinRepeatMode? = nil
    ) async throws {
        try await reportPlayback(path: "Sessions/Playing/Progress", itemID: itemID, positionTicks: positionTicks, playSessionID: playSessionID, isPaused: isPaused, isMuted: isMuted, volumeLevel: volumeLevel, repeatMode: repeatMode)
    }

    func reportPlaybackStopped(itemID: String, positionTicks: Int64, playSessionID: String? = nil) async throws {
        try await reportPlayback(path: "Sessions/Playing/Stopped", itemID: itemID, positionTicks: positionTicks, playSessionID: playSessionID)
    }

    func directStreamURL(
        itemID: String,
        container: String? = nil,
        mediaSourceID: String? = nil,
        playSessionID: String? = nil
    ) -> URL? {
        var query = [URLQueryItem(name: "DeviceId", value: deviceID),
                     URLQueryItem(name: "Static", value: "true")]
        if let mediaSourceID { query.append(URLQueryItem(name: "MediaSourceId", value: mediaSourceID)) }
        if let playSessionID { query.append(URLQueryItem(name: "PlaySessionId", value: playSessionID)) }
        return authenticatedURL("Audio/\(itemID)/stream\(container.map { ".\($0)" } ?? "")", query: query)
    }

    /// Explicit progressive encoding: Universal can choose a different container or direct-play
    /// a matching original, which does not apply the requested time offset consistently.
    func progressiveAudioURL(
        itemID: String,
        container: String,
        audioCodec: String,
        audioBitRate: Int? = nil,
        mediaSourceID: String? = nil,
        playSessionID: String? = nil,
        startTimeTicks: Int64? = nil
    ) -> URL? {
        var query = [
            URLQueryItem(name: "Static", value: "false"),
            URLQueryItem(name: "DeviceId", value: deviceID),
            URLQueryItem(name: "AudioCodec", value: audioCodec),
            URLQueryItem(name: "EnableAutoStreamCopy", value: "false"),
            URLQueryItem(name: "AllowAudioStreamCopy", value: "false"),
            URLQueryItem(name: "CopyTimestamps", value: "false"),
        ]
        if let audioBitRate { query.append(URLQueryItem(name: "AudioBitRate", value: String(audioBitRate))) }
        if let mediaSourceID { query.append(URLQueryItem(name: "MediaSourceId", value: mediaSourceID)) }
        if let playSessionID { query.append(URLQueryItem(name: "PlaySessionId", value: playSessionID)) }
        if let startTimeTicks { query.append(URLQueryItem(name: "StartTimeTicks", value: String(startTimeTicks))) }
        return authenticatedURL("Audio/\(itemID)/stream.\(container)", query: query)
    }

    func universalAudioURL(
        itemID: String,
        container: String? = nil,
        audioCodec: String? = nil,
        maxStreamingBitrate: Int? = nil,
        mediaSourceID: String? = nil,
        playSessionID: String? = nil,
        staticStream: Bool = true
    ) -> URL? {
        var query = [
            URLQueryItem(name: "Static", value: staticStream ? "true" : "false"),
            URLQueryItem(name: "DeviceId", value: deviceID),
        ]
        if let container { query.append(URLQueryItem(name: "Container", value: container)) }
        if let audioCodec { query.append(URLQueryItem(name: "AudioCodec", value: audioCodec)) }
        if let maxStreamingBitrate { query.append(URLQueryItem(name: "MaxStreamingBitrate", value: String(maxStreamingBitrate))) }
        if let mediaSourceID { query.append(URLQueryItem(name: "MediaSourceId", value: mediaSourceID)) }
        if let playSessionID { query.append(URLQueryItem(name: "PlaySessionId", value: playSessionID)) }
        return authenticatedURL("Audio/\(itemID)/universal", query: query)
    }

    /// Resolve PlaybackInfo's relative URL against the configured server prefix.
    /// Never attach credentials to a server-supplied URL on another origin.
    func transcodingStreamURL(_ path: String) -> URL? {
        guard var parts = URLComponents(string: path) else { return nil }
        if parts.scheme != nil || parts.host != nil {
            guard parts.scheme?.lowercased() == baseURL.scheme?.lowercased(),
                  parts.host?.lowercased() == baseURL.host?.lowercased(),
                  parts.port == baseURL.port else { return nil }
        } else {
            let prefix = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let relativePath = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            parts.scheme = baseURL.scheme
            parts.host = baseURL.host
            parts.port = baseURL.port
            parts.path = "/" + (prefix.isEmpty || relativePath.hasPrefix(prefix + "/")
                ? relativePath : prefix + "/" + relativePath)
        }
        var query = parts.queryItems ?? []
        if let accessToken, !query.contains(where: { $0.name.lowercased() == "api_key" }) {
            query.append(URLQueryItem(name: "api_key", value: accessToken))
        }
        parts.queryItems = query
        return parts.url
    }

    func hlsURL(
        itemID: String,
        audioCodec: String? = nil,
        maxStreamingBitrate: Int? = nil,
        mediaSourceID: String? = nil,
        playSessionID: String? = nil
    ) -> URL? {
        var query = [URLQueryItem(name: "DeviceId", value: deviceID)]
        if let audioCodec { query.append(URLQueryItem(name: "AudioCodec", value: audioCodec)) }
        if let maxStreamingBitrate { query.append(URLQueryItem(name: "MaxStreamingBitrate", value: String(maxStreamingBitrate))) }
        if let mediaSourceID { query.append(URLQueryItem(name: "MediaSourceId", value: mediaSourceID)) }
        if let playSessionID { query.append(URLQueryItem(name: "PlaySessionId", value: playSessionID)) }
        return authenticatedURL("Audio/\(itemID)/main.m3u8", query: query)
    }

    func originalFileURL(itemID: String, mediaSourceID: String? = nil, playSessionID: String? = nil) -> URL? {
        var query = [URLQueryItem(name: "DeviceId", value: deviceID)]
        if let mediaSourceID { query.append(URLQueryItem(name: "MediaSourceId", value: mediaSourceID)) }
        if let playSessionID { query.append(URLQueryItem(name: "PlaySessionId", value: playSessionID)) }
        return authenticatedURL("Items/\(itemID)/File", query: query)
    }

    func downloadURL(itemID: String) -> URL? {
        authenticatedURL("Items/\(itemID)/Download")
    }

    func artworkURL(itemID: String, type: String = "Primary", index: Int? = nil, maxWidth: Int? = nil) -> URL? {
        var path = "Items/\(itemID)/Images/\(type)"
        if let index { path += "/\(index)" }
        var query: [URLQueryItem] = []
        if let maxWidth { query.append(URLQueryItem(name: "MaxWidth", value: String(maxWidth))) }
        return authenticatedURL(path, query: query)
    }

    private struct EmptyBody: Encodable {}

    private func reportPlayback(
        path: String,
        itemID: String,
        positionTicks: Int64,
        playSessionID: String?,
        mediaSourceID: String? = nil,
        playMethod: JellyfinPlayMethod? = nil,
        isPaused: Bool? = nil,
        isMuted: Bool? = nil,
        volumeLevel: Int? = nil,
        repeatMode: JellyfinRepeatMode? = nil
    ) async throws {
        struct Body: Encodable {
            let ItemId: String
            let PositionTicks: Int64
            let PlaySessionId: String?
            let MediaSourceId: String?
            let PlayMethod: String?
            let IsPaused: Bool?
            let IsMuted: Bool?
            let VolumeLevel: Int?
            let RepeatMode: String?
        }
        try await requestWithoutResponse(
            path,
            method: "POST",
            body: Body(
                ItemId: itemID,
                PositionTicks: positionTicks,
                PlaySessionId: playSessionID,
                MediaSourceId: mediaSourceID,
                PlayMethod: playMethod?.rawValue,
                IsPaused: isPaused,
                IsMuted: isMuted,
                VolumeLevel: volumeLevel,
                RepeatMode: repeatMode?.rawValue
            )
        )
    }

    private func request<Response: Decodable>(
        _ path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        authenticated: Bool = true
    ) async throws -> Response {
        try await request(path, method: method, query: query, body: Optional<EmptyBody>.none, authenticated: authenticated)
    }

    private func request<Response: Decodable, Body: Encodable>(
        _ path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        body: Body?,
        authenticated: Bool = true
    ) async throws -> Response {
        let (data, _) = try await perform(path, method: method, query: query, body: body, authenticated: authenticated)
        guard !data.isEmpty else { throw JellyfinClientError.malformedResponse }
        do { return try JSONDecoder().decode(Response.self, from: data) }
        catch { throw JellyfinClientError.malformedResponse }
    }

    private func requestWithoutResponse<Body: Encodable>(
        _ path: String,
        method: String,
        query: [URLQueryItem] = [],
        body: Body? = Optional<EmptyBody>.none
    ) async throws {
        _ = try await perform(path, method: method, query: query, body: body, authenticated: true)
    }

    private func perform<Body: Encodable>(
        _ path: String,
        method: String,
        query: [URLQueryItem],
        body: Body?,
        authenticated: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        if authenticated && accessToken == nil { throw JellyfinClientError.authenticationRequired }
        guard let url = endpoint(path, query: query) else { throw JellyfinClientError.invalidBaseURL }
        var outgoing = signedRequest(to: url, method: method, timeout: 20)
        if let body {
            // Set after the custom headers, so a JSON body always declares itself as JSON.
            outgoing.setValue("application/json", forHTTPHeaderField: "Content-Type")
            outgoing.httpBody = try JSONEncoder().encode(body)
        }
        let (payload, reply) = try await urlSession.data(for: outgoing)
        let http = try acceptedResponse(reply)
        return (payload, http)
    }

    private func performData(
        _ path: String,
        method: String,
        query: [URLQueryItem] = [],
        contentType: String,
        data: Data,
        authenticated: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        if authenticated && accessToken == nil { throw JellyfinClientError.authenticationRequired }
        guard let url = endpoint(path, query: query) else { throw JellyfinClientError.invalidBaseURL }
        var outgoing = signedRequest(to: url, method: method, timeout: 30, contentType: contentType)
        outgoing.httpBody = data
        let (payload, reply) = try await urlSession.data(for: outgoing)
        let http = try acceptedResponse(reply)
        return (payload, http)
    }

    /// A request carrying Jellyfin's authorization headers followed by the account's custom
    /// headers. A `contentType` given here is set before the custom headers, so a custom
    /// `Content-Type` replaces it.
    private func signedRequest(to url: URL, method: String, timeout: TimeInterval, contentType: String? = nil) -> URLRequest {
        var outgoing = URLRequest(url: url)
        outgoing.httpMethod = method
        outgoing.timeoutInterval = timeout
        outgoing.setValue("application/json", forHTTPHeaderField: "Accept")
        if let contentType {
            outgoing.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let authorization = authorizationHeader
        outgoing.setValue(authorization, forHTTPHeaderField: "Authorization")
        outgoing.setValue(authorization, forHTTPHeaderField: "X-Emby-Authorization")
        if let accessToken { outgoing.setValue(accessToken, forHTTPHeaderField: "X-Emby-Token") }
        for (headerName, headerValue) in customHeaders {
            outgoing.setValue(headerValue, forHTTPHeaderField: headerName)
        }
        return outgoing
    }

    /// The HTTP response when it succeeded and still points inside the Jellyfin base path.
    private func acceptedResponse(_ reply: URLResponse) throws -> HTTPURLResponse {
        guard let http = reply as? HTTPURLResponse else { throw JellyfinClientError.malformedResponse }
        let jellyfinRoot = baseURL.path.lowercased()
        guard let landedPath = http.url?.path.lowercased(), landedPath.hasPrefix(jellyfinRoot) else {
            // Reverse proxies commonly redirect a disabled /jellyfin route to the web app.
            // Treat that as endpoint absence while leaving OpenSubsonic fully operational.
            throw JellyfinClientError.unavailable(statusCode: 404)
        }
        guard (200..<300).contains(http.statusCode) else { throw JellyfinClientError.unavailable(statusCode: http.statusCode) }
        return http
    }

    private func endpoint(_ path: String, query: [URLQueryItem]) -> URL? {
        var url = baseURL
        for component in path.split(separator: "/") { url.appendPathComponent(String(component)) }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if !query.isEmpty { components.queryItems = query }
        return components.url
    }

    private func authenticatedURL(_ path: String, query: [URLQueryItem] = []) -> URL? {
        var query = query
        if let accessToken { query.append(URLQueryItem(name: "api_key", value: accessToken)) }
        return endpoint(path, query: query)
    }

    private var authorizationHeader: String {
        let fields = [
            ("Client", clientName),
            ("Device", deviceName),
            ("DeviceId", deviceID),
            ("Version", clientVersion),
        ]
        return "MediaBrowser " + fields.map { name, value in
            let sanitized = value
                .replacingOccurrences(of: "\\", with: "_")
                .replacingOccurrences(of: "\"", with: "_")
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
            return "\(name)=\"\(sanitized)\""
        }.joined(separator: ", ")
    }
}
