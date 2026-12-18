// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import OSLog

/// Backs the new-playlist sheet: creates the playlist, then applies visibility and any songs
/// the AI draft picked, and reports the outcome with a toast.
@MainActor
@Observable
final class CreatePlaylistViewModel {
    var name: String = ""
    var description: String = ""
    var isPublic: Bool = false
    /// Songs chosen by the AI draft; they are added right after creation when there are any.
    var pendingSongs: [Song] = []
    private(set) var isCreating: Bool = false

    private let playlistService: any PlaylistServiceProtocol
    private let toastService: ToastService

    init(playlistService service: any PlaylistServiceProtocol, toastService toasts: ToastService) {
        playlistService = service
        toastService = toasts
    }

    /// Returns the finished playlist, or `nil` when the name is blank or the server failed.
    func create() async -> PlaylistWithSongs? {
        let playlistName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !playlistName.isEmpty else { return nil }
        let summary = description.trimmingCharacters(in: .whitespacesAndNewlines)

        isCreating = true
        defer { isCreating = false }

        do {
            let created = try await playlistService.createPlaylist(
                name: playlistName,
                description: summary.isEmpty ? nil : summary
            )
            let finished = try await applyRequestedExtras(to: created)
            toastService.showSuccess("Playlist Created")
            return finished
        } catch {
            Logger.playlist.error("Failed to create playlist: \(error)")
            toastService.showError("Couldn’t create the playlist. Try again.")
            return nil
        }
    }

    /// Publishes the playlist and adds the drafted songs when asked to, reloading it from the
    /// server after each change so the returned value reflects what was stored.
    private func applyRequestedExtras(to playlist: PlaylistWithSongs) async throws -> PlaylistWithSongs {
        var latest = playlist
        if isPublic {
            try await playlistService.updateVisibility(id: latest.id, isPublic: true)
            latest = try await playlistService.getPlaylist(id: latest.id)
        }
        if !pendingSongs.isEmpty {
            try await playlistService.addTracks(playlistId: latest.id, songs: pendingSongs)
            latest = try await playlistService.getPlaylist(id: latest.id)
        }
        return latest
    }
}
