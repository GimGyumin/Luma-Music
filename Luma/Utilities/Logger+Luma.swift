// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import OSLog

// The module defaults to main-actor isolation, so every logger below is declared `nonisolated`:
// actors and background tasks log through them too, and Logger is Sendable. Without the keyword
// each access from off the main actor would raise a concurrency diagnostic.
//
// Each logger lives in its own `app.luma.<area>` subsystem; the category names the component
// that writes to it. Log export keeps entries whose subsystem starts with "app.luma".
extension Logger {
    /// A logger in the `app.luma.<area>` subsystem.
    private nonisolated static func lumaArea(_ area: String, _ category: String) -> Logger {
        Logger(subsystem: "app.luma." + area, category: category)
    }

    // MARK: Server, library and network
    nonisolated static let server = lumaArea("server", "ServerService")
    nonisolated static let library = lumaArea("library", "LibraryService")
    nonisolated static let network = lumaArea("network", "NetworkMonitor")
    nonisolated static let keychain = lumaArea("keychain", "KeychainService")
    nonisolated static let httpTransport = lumaArea("transport", "CustomHeadersTransport")

    // MARK: Playback
    nonisolated static let player = lumaArea("player", "PlayerService")
    nonisolated static let resolver = lumaArea("resolver", "MediaResolver")
    nonisolated static let nowPlaying = lumaArea("nowplaying", "NowPlayingService")
    nonisolated static let session = lumaArea("session", "PlaybackSessionService")
    nonisolated static let radio = lumaArea("radio", "RadioService")
    nonisolated static let lyrics = lumaArea("lyrics", "LyricsService")
    nonisolated static let watch = lumaArea("watch", "WatchConnection")

    // MARK: Storage
    nonisolated static let cache = lumaArea("cache", "CacheService")
    nonisolated static let download = lumaArea("download", "DownloadService")
    nonisolated static let pin = lumaArea("pin", "PinService")
    nonisolated static let migration = lumaArea("migration", "Migration")

    // MARK: Collections and listening data
    nonisolated static let favorites = lumaArea("favorites", "FavoritesService")
    nonisolated static let playlist = lumaArea("playlist", "PlaylistService")
    nonisolated static let stats = lumaArea("stats", "StatsService")
    nonisolated static let wrapped = lumaArea("wrapped", "WrappedPlaylistService")
    nonisolated static let discover = lumaArea("discover", "DiscoverViewModel")
    nonisolated static let recommendations = lumaArea("recommendations", "RecommendationService")

    // MARK: Artwork and interface
    nonisolated static let ui = lumaArea("ui", "UI")
    nonisolated static let dominantColor = lumaArea("dominantColor", "DominantColorExtractor")
    nonisolated static let externalArtwork = lumaArea("externalartwork", "ExternalArtworkCache")
    nonisolated static let artistArtwork = lumaArea("artistartwork", "ExternalArtistImageResolver")
    nonisolated static let artworkCache = lumaArea("artworkcache", "ArtworkCache")

    // MARK: Integrations and system features
    nonisolated static let widget = lumaArea("widget", "WidgetSyncService")
    nonisolated static let listenBrainz = lumaArea("listenbrainz", "ListenBrainz")
    nonisolated static let integrations = lumaArea("integrations", "Integrations")
    nonisolated static let siri = lumaArea("siri", "Siri")

    // MARK: App lifecycle
    nonisolated static let settings = lumaArea("settings", "Settings")
    nonisolated static let boot = lumaArea("boot", "Boot")
    nonisolated static let performance = lumaArea("performance", "PerformanceGovernor")
    /// Quick Connect logs to the bare app subsystem rather than an area of its own.
    nonisolated static let quickConnect = Logger(subsystem: "app.luma", category: "QuickConnect")
}
