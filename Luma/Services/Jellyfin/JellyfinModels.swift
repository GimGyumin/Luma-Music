// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import Foundation

nonisolated struct JellyfinPublicSystemInfo: Codable, Sendable, Equatable {
    let localAddress: String?
    let serverName: String?
    let version: String?
    let productName: String?
    let operatingSystem: String?, id: String?

    private enum CodingKeys: String, CodingKey {
        case localAddress = "LocalAddress"
        case serverName = "ServerName"
        case version = "Version"
        case productName = "ProductName"
        case operatingSystem = "OperatingSystem"
        case id = "Id"
    }
}

nonisolated struct JellyfinAuthenticationResult: Codable, Sendable {
    let accessToken: String
    let serverId: String?
    let user: JellyfinUser?

    private enum CodingKeys: String, CodingKey {
        case accessToken = "AccessToken"
        case serverId = "ServerId"
        case user = "User"
    }
}

nonisolated struct JellyfinUser: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String?

    enum CodingKeys: String, CodingKey { case id = "Id"; case name = "Name" }
}

nonisolated struct JellyfinQuickConnectState: Codable, Sendable {
    let authenticated: Bool?
    let secret: String?
    let code: String?
    let deviceId: String?
    let deviceName: String?
    let appName: String?
    let appVersion: String?
    let dateAdded: String?

    private enum CodingKeys: String, CodingKey {
        case authenticated = "Authenticated"
        case secret = "Secret"
        case code = "Code"
        case deviceId = "DeviceId"
        case deviceName = "DeviceName"
        case appName = "AppName"
        case appVersion = "AppVersion"
        case dateAdded = "DateAdded"
    }
}

nonisolated struct JellyfinItem: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let name: String?
    let type: String?
    let album: String?, albumId: String?
    let albumArtist: String?
    let isCompilation: Bool?
    let albumArtists: [JellyfinNameIDPair]?
    let artists: [String]?
    let artistItems: [JellyfinNameIDPair]?
    let genreItems: [JellyfinNameIDPair]?
    let studios: [JellyfinNameIDPair]?
    let runTimeTicks: Int64?
    let playlistItemId: String?
    let imageTags: [String: String]?
    let genres: [String]?
    let productionYear: Int?
    let indexNumber: Int?
    let parentIndexNumber: Int?
    let hasLyrics: Bool?
    let normalizationGain: Double?
    let albumNormalizationGain: Double?
    let userData: JellyfinUserItemData?
    let mediaSources: [JellyfinMediaSource]?
    let playlistInfo: JellyfinPlaylistInfo?
    var childCount: Int? = nil
    var recursiveItemCount: Int? = nil
    var overview: String? = nil
    var dateCreated: String? = nil

    private enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case type = "Type"
        case album = "Album"
        case albumId = "AlbumId"
        case albumArtist = "AlbumArtist"
        case isCompilation = "IsCompilation"
        case albumArtists = "AlbumArtists"
        case artists = "Artists"
        case artistItems = "ArtistItems"
        case genreItems = "GenreItems"
        case studios = "Studios"
        case runTimeTicks = "RunTimeTicks"
        case playlistItemId = "PlaylistItemId"
        case imageTags = "ImageTags"
        case genres = "Genres"
        case productionYear = "ProductionYear"
        case indexNumber = "IndexNumber"
        case parentIndexNumber = "ParentIndexNumber"
        case hasLyrics = "HasLyrics"
        case normalizationGain = "NormalizationGain"
        case albumNormalizationGain = "AlbumNormalizationGain"
        case userData = "UserData"
        case mediaSources = "MediaSources"
        case childCount = "ChildCount"
        case recursiveItemCount = "RecursiveItemCount"
        case overview = "Overview"
        case dateCreated = "DateCreated"
        case playlistInfo = "PlaylistInfo"
    }
}

nonisolated struct JellyfinPlaylistInfo: Codable, Sendable, Equatable {
    let openAccess: Bool?
    let shares: [JellyfinPlaylistUserPermission]?
    let itemIDs: [String]?

    private enum CodingKeys: String, CodingKey {
        case openAccess = "OpenAccess"
        case shares = "Shares"
        case itemIDs = "ItemIds"
    }
}

nonisolated struct JellyfinPlaylistUserPermission: Codable, Sendable, Equatable {
    let userID: String?
    let canEdit: Bool?

    private enum CodingKeys: String, CodingKey {
        case userID = "UserId"
        case canEdit = "CanEdit"
    }
}

nonisolated struct JellyfinUserItemData: Codable, Sendable, Equatable {
    let playbackPositionTicks: Int64?
    let playCount: Int?
    let isFavorite: Bool?
    let played: Bool?
    let likes: Bool?
    let rating: Double?

    private enum CodingKeys: String, CodingKey {
        case playbackPositionTicks = "PlaybackPositionTicks"
        case playCount = "PlayCount"
        case isFavorite = "IsFavorite"
        case played = "Played"
        case likes = "Likes"
        case rating = "Rating"
    }
}

nonisolated enum JellyfinItemType: String, Sendable, Equatable {
    case audio = "Audio"
    case musicAlbum = "MusicAlbum"
    case musicArtist = "MusicArtist"
    case musicGenre = "MusicGenre"
    case playlist = "Playlist"
    case collectionFolder = "CollectionFolder"
}

nonisolated enum JellyfinItemFilter: String, Sendable, Equatable {
    case favorite = "IsFavorite"
    case favoriteOrLiked = "IsFavoriteOrLikes"
    case played = "IsPlayed"
    case unplayed = "IsUnplayed"
}

nonisolated enum JellyfinSortOrder: String, Sendable, Equatable {
    case ascending = "Ascending"
    case descending = "Descending"
}

/// Complete collection query used by Navidrome's Jellyfin browsing endpoint.
/// IDs must be the GUID-form values returned by that endpoint.
nonisolated struct JellyfinItemsQuery: Sendable, Equatable {
    var parentID: String?
    var recursive = true
    var includeItemTypes: [JellyfinItemType] = []
    var excludeItemTypes: [JellyfinItemType] = []
    var itemIDs: [String] = []
    var artistIDs: [String] = []
    var albumArtistIDs: [String] = []
    var albumIDs: [String] = []
    var genreIDs: [String] = []
    var searchTerm: String?
    var filters: [JellyfinItemFilter] = []
    var sortBy: [String] = []
    var sortOrder: JellyfinSortOrder?
    var startIndex: Int?
    var limit: Int?
    var fields: [String] = []
    /// Passes supported server-specific filters (for example year or record label)
    /// without forcing callers to wait for a client release when Navidrome adds one.
    var additionalParameters: [String: [String]] = [:]

    var queryItems: [URLQueryItem] {
        var query = [URLQueryItem(name: "Recursive", value: recursive ? "true" : "false")]
        append(parentID, named: "ParentId", to: &query)
        append(includeItemTypes.map(\.rawValue), named: "IncludeItemTypes", to: &query)
        append(excludeItemTypes.map(\.rawValue), named: "ExcludeItemTypes", to: &query)
        append(itemIDs, named: "Ids", to: &query)
        append(artistIDs, named: "ArtistIds", to: &query)
        append(albumArtistIDs, named: "AlbumArtistIds", to: &query)
        append(albumIDs, named: "AlbumIds", to: &query)
        append(genreIDs, named: "GenreIds", to: &query)
        append(searchTerm, named: "SearchTerm", to: &query)
        append(filters.map(\.rawValue), named: "Filters", to: &query)
        append(sortBy, named: "SortBy", to: &query)
        append(sortOrder?.rawValue, named: "SortOrder", to: &query)
        append(startIndex.map(String.init), named: "StartIndex", to: &query)
        append(limit.map(String.init), named: "Limit", to: &query)
        append(fields, named: "Fields", to: &query)
        for name in additionalParameters.keys.sorted() {
            append(additionalParameters[name] ?? [], named: name, to: &query)
        }
        return query
    }

    private func append(_ value: String?, named name: String, to query: inout [URLQueryItem]) {
        guard let value, !value.isEmpty else { return }
        query.append(URLQueryItem(name: name, value: value))
    }

    private func append(_ values: [String], named name: String, to query: inout [URLQueryItem]) {
        guard !values.isEmpty else { return }
        query.append(URLQueryItem(name: name, value: values.joined(separator: ",")))
    }
}

nonisolated struct JellyfinNameIDPair: Codable, Sendable, Equatable {
    let name: String?, id: String?

    enum CodingKeys: String, CodingKey { case name = "Name"; case id = "Id" }
}

nonisolated struct JellyfinItemsResponse: Codable, Sendable, Equatable {
    let items: [JellyfinItem]
    let totalRecordCount: Int?

    private enum CodingKeys: String, CodingKey {
        case items = "Items"
        case totalRecordCount = "TotalRecordCount"
    }
}

nonisolated struct JellyfinMediaStream: Codable, Sendable, Equatable {
    let type: String?
    let codec: String?
    let channels: Int?
    let sampleRate: Int?
    let bitDepth: Int?
    let bitRate: Int?
    let isDefault: Bool?

    private enum CodingKeys: String, CodingKey {
        case type = "Type"
        case codec = "Codec"
        case channels = "Channels"
        case sampleRate = "SampleRate"
        case bitDepth = "BitDepth"
        case bitRate = "BitRate"
        case isDefault = "IsDefault"
    }
}

nonisolated struct JellyfinMediaSource: Codable, Sendable, Equatable {
    let id: String?, name: String?
    let path: String?
    let container: String?
    let supportsDirectPlay: Bool?
    let supportsDirectStream: Bool?
    let supportsTranscoding: Bool?
    let transcodingURL: String?
    /// Container the server would produce when transcoding (for example `aac` or `mp3`).
    let transcodingContainer: String?
    /// `hls` means the transcode is segmented; anything else is a progressive stream.
    let transcodingSubProtocol: String?
    /// Jellyfin reports the audio codec, channel count, sample rate and bit depth per stream, not on
    /// the source. Navidrome's compatibility layer fills in only the fields it knows, so the array
    /// (and every field in it) is optional and must never be required for a decision.
    let mediaStreams: [JellyfinMediaStream]?
    let bitrate: Int?
    let containerSize: Int64?

    private enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case path = "Path"
        case container = "Container"
        case supportsDirectPlay = "SupportsDirectPlay"
        case supportsDirectStream = "SupportsDirectStream"
        case supportsTranscoding = "SupportsTranscoding"
        case transcodingURL = "TranscodingUrl"
        case transcodingContainer = "TranscodingContainer"
        case transcodingSubProtocol = "TranscodingSubProtocol"
        case mediaStreams = "MediaStreams"
        case bitrate = "Bitrate"
        case containerSize = "Size"
    }
}

/// Body for `POST /Items/{id}/PlaybackInfo`.
///
/// This is what tells the server *what this device and this connection can take*: Jellyfin's whole
/// Direct Play vs Transcoding decision is meant to be driven by it. Sending an empty body (what the
/// app used to do) makes the server answer "Direct Play is fine" for a lossless original even on a
/// 1 Mbps cellular link, so the constraints have to travel with the request.
///
/// Navidrome's Jellyfin compatibility layer is experimental and may ignore parts of it, which is why
/// the client still makes the final decision (`PlaybackDecisionPolicy`).
nonisolated struct JellyfinPlaybackInfoRequest: Encodable, Sendable, Equatable {

    nonisolated struct DeviceProfile: Encodable, Sendable, Equatable {
        nonisolated struct DirectPlayProfile: Encodable, Sendable, Equatable {
            let Container: String
            var AudioCodec: String?
            /// Jellyfin calls this `Type`. Swift reserves `Type` as a member name, so it is mapped.
            var mediaType: String = "Audio"

            private enum CodingKeys: String, CodingKey {
                case Container, AudioCodec
                case mediaType = "Type"
            }
        }

        nonisolated struct TranscodingProfile: Encodable, Sendable, Equatable {
            let Container: String
            var mediaType: String = "Audio"
            var AudioCodec: String?
            /// Jellyfin calls this `Protocol`; Swift reserves that name too.
            var transport: String?
            var Context: String?
            var MaxAudioChannels: String?

            private enum CodingKeys: String, CodingKey {
                case Container, AudioCodec, Context, MaxAudioChannels
                case mediaType = "Type"
                case transport = "Protocol"
            }
        }

        let Name: String
        var MaxStreamingBitrate: Int?
        var DirectPlayProfiles: [DirectPlayProfile]
        var TranscodingProfiles: [TranscodingProfile]
    }

    var UserId: String?
    /// Bits per second. Jellyfin expects bit/s here, not the kbps Subsonic uses.
    var MaxStreamingBitrate: Int?
    var DeviceProfile: DeviceProfile?
    var AutoOpenLiveStream: Bool = false
}

nonisolated struct JellyfinPlaybackInfo: Codable, Sendable, Equatable {
    let mediaSources: [JellyfinMediaSource]
    let playSessionId: String?

    private enum CodingKeys: String, CodingKey {
        case mediaSources = "MediaSources"
        case playSessionId = "PlaySessionId"
    }
}

nonisolated struct JellyfinLyricLine: Codable, Sendable, Equatable {
    let text: String?
    let start: Int64?
    let cues: [JellyfinLyricCue]?

    private enum CodingKeys: String, CodingKey {
        case text = "Text"
        case start = "Start"
        case cues = "Cues"
    }
}

nonisolated struct JellyfinLyricCue: Codable, Sendable, Equatable {
    /// Text offsets into the parent line's `Text` value.
    let position: Int?
    let endPosition: Int?
    let start: Int64?
    let end: Int64?

    private enum CodingKeys: String, CodingKey {
        case position = "Position"
        case endPosition = "EndPosition"
        case start = "Start"
        case end = "End"
    }
}

nonisolated struct JellyfinLyricMetadata: Codable, Sendable, Equatable {
    let artist: String?, album: String?
    let title: String?
    let length: Int64?
    let offset: Int64?
    let isSynced: Bool?

    private enum CodingKeys: String, CodingKey {
        case artist = "Artist"
        case album = "Album"
        case title = "Title"
        case length = "Length"
        case offset = "Offset"
        case isSynced = "IsSynced"
    }
}

nonisolated struct JellyfinLyricsResult: Codable, Sendable, Equatable {
    let metadata: JellyfinLyricMetadata?
    let lyrics: [JellyfinLyricLine]?
    let text: String?
    let synced: Bool?

    private enum CodingKeys: String, CodingKey {
        case metadata = "Metadata"
        case lyrics = "Lyrics"
        case text = "Text"
        case synced = "IsSynced"
    }
}

nonisolated enum JellyfinInstantMixSource: String, Sendable {
    case item = "Items"
    case song = "Songs"
    case album = "Albums"
    case artist = "Artists"
    case playlist = "Playlists"
    case genre = "MusicGenres"
}

nonisolated enum JellyfinPlayMethod: String, Sendable {
    case directPlay = "DirectPlay"
    case directStream = "DirectStream"
    case transcode = "Transcode"
}

nonisolated enum JellyfinRepeatMode: String, Sendable {
    case repeatNone = "RepeatNone"
    case repeatAll = "RepeatAll"
    case repeatOne = "RepeatOne"
}
