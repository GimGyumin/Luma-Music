// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Observation
import OSLog
import SwiftSonic

/// Load state of a library page that fetches everything in one request: albums, artists,
/// playlists and favorites differ only in what they ask the server for.
///
/// A failed or repeated load keeps the content that is already on screen; views show the error
/// only when there is nothing else to show.
@Observable
@MainActor
final class LibraryPageModel<Content> {
    private(set) var content: Content
    /// Bumped on every replacement so views can memoize derived lists cheaply.
    @ObservationIgnored private(set) var revision: UInt64 = 0
    private(set) var isLoading = false
    private(set) var error: UserFacingError?

    @ObservationIgnored private let fetch: () async throws -> Content

    init(empty: Content, fetch: @escaping () async throws -> Content) {
        content = empty
        self.fetch = fetch
    }

    func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let latest = try await fetch()
            revision &+= 1
            content = latest
        } catch let failure {
            // Leaving the page cancels the request; the next visit loads it again.
            if Task.isCancelled || UserFacingError.isCancellation(failure) { return }
            Logger.library.error("Library page load failed: \(failure.logSummary, privacy: .public)")
            error = UserFacingError.from(failure)
        }
    }
}

extension LibraryPageModel where Content == [AlbumID3] {
    static func albums(from library: any LibraryServiceProtocol) -> LibraryPageModel {
        LibraryPageModel(empty: []) { await library.presentedAlbums(try await library.allAlbums()) }
    }

    static func recentlyAddedAlbums(from library: any LibraryServiceProtocol) -> LibraryPageModel {
        LibraryPageModel(empty: []) { try await library.recentlyAddedAlbums(size: 100) }
    }
}

extension LibraryPageModel where Content == [ArtistIndex] {
    static func artists(from library: any LibraryServiceProtocol) -> LibraryPageModel {
        LibraryPageModel(empty: []) { try await library.artists() }
    }
}

extension LibraryPageModel where Content == [Playlist] {
    static func playlists(from library: any LibraryServiceProtocol) -> LibraryPageModel {
        LibraryPageModel(empty: []) { try await library.playlists() }
    }
}

/// Everything the listener starred, as one page.
struct FavoritesContent {
    var songs: [Song] = []
    var albums: [AlbumID3] = []
    var artists: [ArtistID3] = []

    var isEmpty: Bool { songs.isEmpty && albums.isEmpty && artists.isEmpty }
}

extension LibraryPageModel where Content == FavoritesContent {
    static func favorites(from library: any LibraryServiceProtocol) -> LibraryPageModel {
        LibraryPageModel(empty: FavoritesContent()) {
            let starred = try await library.getStarred2()
            return FavoritesContent(songs: starred.song ?? [], albums: starred.album ?? [], artists: starred.artist ?? [])
        }
    }
}
