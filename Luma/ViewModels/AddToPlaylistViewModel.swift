// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import OSLog

/// Outcome of one add-to-playlist attempt.
enum AddToPlaylistResult {
    case added, duplicate, failed
}

/// Backs the "Add to Playlist" sheet: lists the account's playlists, remembers the ones used most
/// recently and adds the selected songs, skipping any a playlist already holds.
@MainActor @Observable final class AddToPlaylistViewModel {
    private(set) var playlists = [Playlist]()
    private(set) var isLoading: Bool = false
    /// Playlists with an add currently in flight; their rows are disabled meanwhile.
    private(set) var addingToPlaylistIds = Set<String>()
    /// Playlist ID → every selected song is already in it. Filled lazily per visible row.
    private(set) var alreadyContains: [String: Bool] = [:]
    /// Playlists recently added to on this account, most recent first.
    private(set) var recentPlaylists: [Playlist] = []

    private let songs: [DisplayableSong]
    private let service: any PlaylistServiceProtocol
    private let toasts: ToastService
    private let serverID: UUID?
    private let store: UserDefaults
    var songCount: Int { songs.count }

    /// Checking membership reads the playlist; only worth it for a small selection.
    private static let membershipCheckLimit = 5
    private static let recentLimit = 3
    private static let log = Logger.playlist

    init(songs: [DisplayableSong], playlistService: any PlaylistServiceProtocol, toastService: ToastService,
         serverID: UUID? = nil, defaults: UserDefaults = .standard) {
        self.songs = songs
        self.service = playlistService
        self.toasts = toastService
        self.serverID = serverID
        self.store = defaults
    }

    private var recentKey: String? { serverID.map { "luma.addToPlaylist.recent.\($0.uuidString)" } }

    private func refreshRecent() {
        guard let recentKey else { recentPlaylists = []; return }
        let ids = store.stringArray(forKey: recentKey) ?? []
        let byID = Dictionary(playlists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        recentPlaylists = ids.compactMap { byID[$0] }.prefix(Self.recentLimit).map { $0 }
    }

    private func rememberRecent(_ playlistID: String) {
        guard let recentKey else { return }
        var ids = store.stringArray(forKey: recentKey) ?? []
        ids.removeAll { $0 == playlistID }
        ids.insert(playlistID, at: 0)
        store.set(Array(ids.prefix(10)), forKey: recentKey)
    }

    /// Marks rows that already hold every selected song ("Song already in playlist").
    func checkMembership(of playlist: Playlist) async {
        // An empty selection would satisfy `allSatisfy` for every playlist, so it is never checked.
        guard !songs.isEmpty, songs.count <= Self.membershipCheckLimit, alreadyContains[playlist.id] == nil,
              playlist.songCount > 0 else { return }
        guard let detail = try? await service.getPlaylist(id: playlist.id), !Task.isCancelled else { return }
        let existing = Set((detail.entry ?? []).map(\.id))
        alreadyContains[playlist.id] = songs.allSatisfy { existing.contains($0.id) }
    }

    /// Multi-select: adds the songs each playlist is missing. Returns true when any were added.
    func addToMany(_ targets: [Playlist]) async -> Bool {
        var addedAny = false
        for playlist in targets {
            let result = await checkAndAdd(to: playlist, announce: targets.count == 1)
            if result == .added { addedAny = true }
        }
        if addedAny, targets.count > 1 {
            toasts.showConfirmation(
                String(localized: "Added to \(targets.count) playlists", bundle: AppUILanguage.localizationBundle,
                       locale: AppUILanguage.locale))
        }
        return addedAny
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await service.listPlaylists()
            playlists = fetched
            refreshRecent()
        } catch {
            Self.log.error("AddToPlaylistViewModel: failed to load playlists: \(error)")
        }
    }

    /// Checks for a duplicate then adds. Returns `.duplicate` if the song is already in the
    /// playlist (caller shows confirmation), `.added` on success, `.failed` on error.
    func checkAndAdd(to playlist: Playlist, announce: Bool = true) async -> AddToPlaylistResult {
        // Nothing selected means nothing to add, which is not a duplicate.
        guard !songs.isEmpty else { return .failed }
        guard beginAdding(playlist.id) else { return .failed }
        defer { finishAdding(playlist.id) }

        let batch: [DisplayableSong]
        do {
            let current = try await service.getPlaylist(id: playlist.id)
            let present = Set((current.entry ?? []).map(\.id))
            let missing = songs.filter { !present.contains($0.id) }
            guard !missing.isEmpty else { return .duplicate }
            batch = missing
        } catch {
            Self.log.error("AddToPlaylistViewModel: duplicate check failed for playlist \(playlist.id): \(error)")
            // The playlist could not be read, so send the whole selection instead of giving up.
            batch = songs
        }
        return await performAdd(to: playlist, songs: batch, announce: announce)
    }

    /// Adds without a duplicate check — used after the user confirms "Add Anyway",
    /// or when adding to a newly-created (empty) playlist.
    @discardableResult
    func forceAdd(to playlist: Playlist) async -> Bool {
        guard beginAdding(playlist.id) else { return false }
        defer { finishAdding(playlist.id) }
        let outcome = await performAdd(to: playlist, songs: songs)
        return outcome == .added
    }

    /// Puts a playlist the sheet just created at the top of the list, then fills it with the selection.
    func handleNewPlaylistCreated(_ fresh: PlaylistWithSongs) async -> Bool {
        let entry = Playlist(
            id: fresh.id,
            name: fresh.name,
            songCount: fresh.songCount,
            duration: fresh.duration,
            comment: fresh.comment,
            owner: fresh.owner,
            isPublic: fresh.isPublic,
            created: fresh.created,
            changed: fresh.changed,
            coverArt: fresh.coverArt
        )
        playlists.insert(entry, at: 0)
        return await forceAdd(to: entry)
    }

    // MARK: - Private

    /// Marks `playlistID` as busy. False when an add to it is already running.
    private func beginAdding(_ playlistID: String) -> Bool {
        addingToPlaylistIds.insert(playlistID).inserted
    }

    private func finishAdding(_ playlistID: String) {
        addingToPlaylistIds.remove(playlistID)
    }

    private func performAdd(
        to target: Playlist,
        songs batch: [DisplayableSong],
        announce: Bool = true
    ) async -> AddToPlaylistResult {
        guard !batch.isEmpty else { return .failed }
        do {
            try await service.addTracks(playlistId: target.id, songs: batch.map { $0.asSong() })
        } catch {
            Self.log.error("AddToPlaylistViewModel: failed to add \(batch.count) song(s) to playlist \(target.id): \(error)")
            toasts.showError(String(format: String(localized: "Couldn’t add to “%@”.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), target.name))
            return .failed
        }
        rememberRecent(target.id)
        if announce {
            announceAdded(count: batch.count, to: target)
        }
        return .added
    }

    /// The success toast, which links straight to the playlist.
    private func announceAdded(count: Int, to target: Playlist) {
        let title = String(localized: "\(count) songs added", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        toasts.showConfirmation(
            title,
            subtitle: target.name,
            coverArtId: target.coverArt,
            action: .navigateToPlaylist(id: target.id, name: target.name, coverArtId: target.coverArt)
        )
    }
}
