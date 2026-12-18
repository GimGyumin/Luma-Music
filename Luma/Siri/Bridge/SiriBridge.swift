// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// The seam between App Intents (which the system may run before, during, or
/// after app launch) and Luma's injected services.
///
/// Mirrors the existing `NowPlayingBridge` pattern: `AppContainer` injects a
/// closure during init — no new global singleton, and tests inject a fake.
/// The closure itself decides whether the app is ready yet, so Siri requests
/// that arrive during a cold start can wait for boot instead of failing.
@available(iOS 27.0, macOS 27.0, *)
@MainActor
enum SiriBridge {
    /// Resolves the live Siri catalog. Returns `nil` when the app has no active
    /// server or the bootstrap has not finished.
    static var catalogProvider: (@Sendable () async -> (any SiriCatalogServiceProtocol)?)?

    static var catalogIdentityProvider: (@Sendable () async -> ServerRequestIdentity?)?

    /// Resolves the player. Returns `nil` before `AppContainer` wires it.
    static var playbackProvider: (@Sendable () async -> (any PlayerServiceProtocol)?)?

    /// Resolves the favorites service (for affinity / add-to-library).
    /// The service is an actor; synchronous UI reads are explicitly MainActor-bound.
    static var favoritesProvider: (@Sendable () async -> (any FavoritesServiceProtocol)?)?

    /// Resolves the playlist service (for add-to-playlist).
    static var playlistProvider: (@Sendable () async -> (any PlaylistServiceProtocol)?)?

    /// Resolves the local listening-history service for Siri's history tools.
    static var statsProvider: (@Sendable () async -> StatsService?)?

    /// Resolves the live library service for starred lists and other bounded
    /// server reads that are not part of the Siri catalog facade.
    static var libraryProvider: (@Sendable () async -> (any LibraryServiceProtocol)?)?

    /// Resolves Luma's existing lyrics pipeline. Tools never read lyrics aloud;
    /// they only report availability or seek to a matched line.
    static var lyricsProvider: (@Sendable () async -> LyricsService?)?

    /// Resolves the streaming-cache service for the storage settings tool.
    static var cacheProvider: (@Sendable () async -> (any CacheServiceProtocol)?)?

    /// Opens a Luma entity deep link in the host app.
    static var openURLAction: (@Sendable (URL) async -> Void)?

    /// Waits for the app to finish booting (`AppContainer` init + persisted-server load)
    /// before a Siri request touches any provider. Prevents "can't play" on cold starts,
    /// where the intent or query can run before the SwiftUI scene has wired the bridge.
    nonisolated static func waitUntilReady() async {
        await SiriBootGate.waitUntilReady()
    }
}

