// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

extension Notification.Name {
    static let lumaFullPlayerPresentationChanged = Notification.Name(rawValue: "lumaFullPlayerPresentationChanged")
}

// MARK: - Player navigation helpers

/// Opens the album of `track` in the current tab. Does nothing for a track without an album id.
func postNavigateToAlbum(track: DisplayableSong) {
    guard let album = track.albumId else { return }
    postLumaRoute(.lumaNavigateToAlbum, details: [
        "albumId": album,
        "albumName": track.albumName ?? "",
        "coverArtId": track.coverArtId as Any,
        "fromCurrentTab": true,
    ])
}

/// Opens the artist of `track`. Does nothing for a track without an artist id.
func postNavigateToArtist(track: DisplayableSong) {
    guard let artist = track.artistId else { return }
    postNavigateToArtist(artistId: artist, artistName: track.artist ?? "", coverArtId: track.coverArtId)
}

func postNavigateToArtist(artistId: String, artistName: String, coverArtId: String?) {
    postLumaRoute(.lumaNavigateToArtist, details: [
        "artistId": artistId,
        "artistName": artistName,
        "coverArtId": coverArtId as Any,
    ])
}

func postNavigateToPlaylist(playlistId: String, name: String, coverArtId: String?) {
    postLumaRoute(.lumaNavigateToPlaylist, details: [
        "playlistId": playlistId,
        "name": name,
        "coverArtId": coverArtId as Any,
    ])
}

/// Announces that the server confirmed a playlist deletion made from a detail screen. The playlist
/// list reloads on this, so the playlist is already gone when the user returns, with no manual
/// refresh and no reload in `.onAppear`.
func postPlaylistDeleted() {
    postLumaRoute(.lumaPlaylistDeleted, details: nil)
}

/// Posts `name` on the default center with no sender object.
private func postLumaRoute(_ name: Notification.Name, details: [AnyHashable: Any]?) {
    NotificationCenter.default.post(name: name, object: nil, userInfo: details)
}

extension Notification.Name {
    // MARK: Library and downloads
    nonisolated static let lumaDownloadCompleted = Notification.Name(rawValue: "luma.downloadCompleted")

    // MARK: Search
    nonisolated static let lumaFocusSearch = Notification.Name(rawValue: "luma.focusSearch")
    nonisolated static let lumaSearchInApp = Notification.Name(rawValue: "luma.searchInApp")

    // MARK: Player surfaces
    nonisolated static let lumaOpenFullPlayer = Notification.Name(rawValue: "luma.openFullPlayer")
    nonisolated static let lumaOpenFullPlayerLyrics = Notification.Name(rawValue: "luma.openFullPlayerLyrics")

    // MARK: Navigation
    nonisolated static let lumaNavigateToAlbum = Notification.Name(rawValue: "lumaNavigateToAlbum")
    nonisolated static let lumaNavigateToArtist = Notification.Name(rawValue: "lumaNavigateToArtist")
    nonisolated static let lumaNavigateToPlaylist = Notification.Name(rawValue: "lumaNavigateToPlaylist")
    nonisolated static let lumaPlaylistDeleted = Notification.Name(rawValue: "luma.playlistDeleted")

    // MARK: Account and library state
    /// Sent when server credentials are saved or the active server changes. Cached API sessions
    /// must be dropped, and Home reloads.
    nonisolated static let lumaServerCredentialsChanged = Notification.Name(rawValue: "luma.serverCredentialsChanged")
    /// Sent after a star or unstar, or a favourites sync, so Library can refresh its Favorites shelf.
    nonisolated static let lumaFavoritesChanged = Notification.Name(rawValue: "luma.favoritesChanged")

    // MARK: Route picker
    /// The AirPlay route picker is about to appear. Apple Translation pauses so it cannot compete
    /// with the picker or starve audio.
    nonisolated static let lumaRoutePickerWillPresent = Notification.Name(rawValue: "luma.routePickerWillPresent")
    /// The route picker was dismissed; a deferred translation may resume.
    nonisolated static let lumaRoutePickerDidDismiss = Notification.Name(rawValue: "luma.routePickerDidDismiss")
}
