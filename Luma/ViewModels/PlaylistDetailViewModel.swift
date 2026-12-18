// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftUI
import SwiftSonic
import OSLog

/// Backs the playlist page: loads a server playlist, a generated collection or a
/// downloaded copy, and applies downloads and track edits to the shown list.
@Observable
@MainActor
final class PlaylistDetailViewModel {
    var name = ""
    var owner: String?
    var coverArtId: String?
    var songs = [DisplayableSong]()
    var isOffline: Bool = false
    var isLoading = false
    var error: UserFacingError?
    /// Why the page has nothing to show. Set when a load ends, and kept while the next one
    /// runs, so a retry does not flash an empty playlist.
    private(set) var loadFailure: UserFacingError?
    /// The server that supplied the shown songs. Nil for a downloaded copy.
    @ObservationIgnored private var liveContentServerID: UUID?
    var isDownloadingPlaylist: Bool = false
    var downloadingIds = Set<String>()

    private(set) var playlistDetail: PlaylistWithSongs?
    private(set) var generatedUpdatedAt: Date?
    let generatedSource: GeneratedPlaylistSource?
    var isGenerated: Bool { generatedSource != nil }
    var updatedAt: Date? { generatedUpdatedAt ?? playlistDetail?.changed }
    private let generatedLoader: (@MainActor (Bool) async -> GeneratedPlaylistSnapshot?)?

    /// Bumped by every load and by a suspension; a result whose ticket no longer
    /// matches belongs to a superseded request and is dropped.
    @ObservationIgnored private var loadTicket = 0
    @ObservationIgnored private var reloadOnResume = false
    @ObservationIgnored private var isSuspended = false
    /// Palette and foreground tasks read this to avoid publishing while the page is
    /// shrinking into its zoom source after an interactive pop.
    var acceptsPresentationUpdates: Bool { !isSuspended }

    /// One row of the shown list with an identity that survives reorders, so a
    /// queued edit can find "its" row even after an earlier edit moved things.
    private struct RowToken {
        let token: UUID
        let songID: String
    }
    @ObservationIgnored private var rowTokens: [RowToken] = []

    private struct QueuedEdit {
        let marker: UUID
        let work: Task<Void, Never>
    }
    @ObservationIgnored private var lastQueuedEdit: QueuedEdit?

    private let sourcePlaylistID: String
    private let library: any LibraryServiceProtocol
    private let downloads: any DownloadServiceProtocol
    private let playlists: any PlaylistServiceProtocol
    private let toasts: ToastService
    private let server: ServerState

    init(
        playlistId: String,
        libraryService: any LibraryServiceProtocol,
        downloadService: any DownloadServiceProtocol,
        playlistService: any PlaylistServiceProtocol,
        toastService: ToastService,
        serverState: ServerState,
        generatedSource: GeneratedPlaylistSource? = nil,
        generatedLoader: (@MainActor (Bool) async -> GeneratedPlaylistSnapshot?)? = nil
    ) {
        sourcePlaylistID = playlistId
        library = libraryService
        downloads = downloadService
        playlists = playlistService
        toasts = toastService
        server = serverState
        self.generatedSource = generatedSource
        self.generatedLoader = generatedLoader
    }

    // MARK: - Presentation gate

    /// Called at willDisappear, before the zoom snapshot is taken. Leave the
    /// already-published page content untouched; only invalidate in-flight loads.
    func suspendPendingLoad() {
        isSuspended = true
        if isLoading { reloadOnResume = true }
        loadTicket &+= 1
    }

    func resumePendingLoadIfNeeded() async {
        if Task.isCancelled { return }
        isSuspended = false
        if reloadOnResume { await load() }
    }

    // MARK: - Loading

    private enum LoadRoute {
        case generated
        case remote
        case downloadedOnly
    }

    private var loadRoute: LoadRoute {
        if isGenerated { return .generated }
        return server.canUseServer ? .remote : .downloadedOnly
    }

    private var offlineReason: UserFacingError { server.isOnline ? .serverUnreachable : .noNetwork }

    /// The whole list is already on screen. When the connection drops it stays, with the
    /// songs the device cannot play dimmed.
    private var showsLiveContent: Bool {
        !songs.isEmpty && liveContentServerID != nil && liveContentServerID == server.activeServer?.id
    }

    private func isLive(_ ticket: Int) -> Bool {
        ticket == loadTicket && !Task.isCancelled
    }

    private func isLive(_ ticket: Int, for identity: ServerRequestIdentity) -> Bool {
        isLive(ticket) && server.requestIsCurrent(identity)
    }

    func load(forceRefresh: Bool = false) async {
        if Task.isCancelled { return }
        if isSuspended {
            reloadOnResume = true
            return
        }
        reloadOnResume = false
        loadTicket += 1
        let ticket = loadTicket
        isLoading = true
        error = nil

        switch loadRoute {
        case .generated:
            await loadGeneratedCollection(ticket: ticket, forceRefresh: forceRefresh)
        case .remote:
            await loadServerPlaylist(ticket: ticket)
        case .downloadedOnly:
            isOffline = true
            if !showsLiveContent { await adoptDownloadedCopy(ticket: ticket) }
        }

        if ticket != loadTicket { return }
        isLoading = false
        if !Task.isCancelled {
            loadFailure = songs.isEmpty ? error ?? (isOffline ? offlineReason : nil) : nil
        }
        let stillDownloading = await downloads.isDownloadingPlaylist(sourcePlaylistID)
        if isLive(ticket) { isDownloadingPlaylist = stillDownloading }
    }

    private func loadGeneratedCollection(ticket: Int, forceRefresh: Bool) async {
        guard let serverID = server.activeServer?.id,
              let identity = try? server.requestIdentity(for: serverID) else { return }

        guard server.canUseServer else {
            owner = server.activeServer?.username
            isOffline = true
            if !showsLiveContent { await adoptDownloadedCopy(ticket: ticket) }
            return
        }

        let result = await generatedLoader?(forceRefresh)
        guard isLive(ticket, for: identity) else { return }
        guard let built = result else {
            if showsLiveContent { return }
            let restored = await adoptDownloadedCopy(ticket: ticket)
            if !restored { error = .unexpected }
            return
        }

        let storedIDs = await downloads.downloadedSongIds(serverId: serverID)
        guard isLive(ticket, for: identity) else { return }
        name = built.name
        owner = built.owner
        generatedUpdatedAt = built.updatedAt
        songs = built.tracks.map { track in track.withDownloaded(storedIDs.contains(track.id)) }
        liveContentServerID = serverID
        rebuildRowTokens()
        isOffline = false
    }

    private func loadServerPlaylist(ticket: Int) async {
        do {
            let remote = try await library.playlist(id: sourcePlaylistID)
            guard isLive(ticket) else { return }
            let entries = remote.entry ?? []
            // A captive proxy or edge network can answer 200 with no entries instead
            // of failing, which the catch below never sees. Treat that like an outage
            // and prefer the downloaded copy over showing an empty playlist.
            if entries.isEmpty, await adoptDownloadedCopy(ticket: ticket) { return }
            guard let serverID = server.activeServer?.id else { return }
            let storedIDs = await downloads.downloadedSongIds(serverId: serverID)
            let rows = try await DisplayableSong.prepare(entries, downloadedIDs: storedIDs)
            guard isLive(ticket), server.activeServer?.id == serverID else { return }

            playlistDetail = remote
            name = remote.name
            owner = remote.owner
            coverArtId = remote.coverArt
            songs = rows
            liveContentServerID = serverID
            rebuildRowTokens()
            isOffline = false

            // A copy saved before the song order was recorded (or saved with none)
            // gets the authoritative order now, so it reads correctly offline later.
            await downloads.backfillPlaylistSongIds(
                playlistId: sourcePlaylistID,
                serverId: serverID,
                orderedSongIds: entries.map(\.id)
            )
        } catch is CancellationError {
            return
        } catch {
            guard isLive(ticket) else { return }
            // The server could not be reached even though the app believed it was
            // online: show the downloaded copy, if any, before reporting a failure.
            if !showsLiveContent, await adoptDownloadedCopy(ticket: ticket) { return }
            guard isLive(ticket) else { return }
            self.error = UserFacingError.from(error)
        }
    }

    /// Shows the downloaded copy when it has at least one track and reports whether
    /// it did. Only a successful restore marks the page offline, so a brief online
    /// failure never flips the UI while songs from an earlier load are still shown.
    @discardableResult
    private func adoptDownloadedCopy(ticket: Int) async -> Bool {
        guard let serverID = server.activeServer?.id else { return false }
        let fetched = await downloads.localPlaylistData(playlistId: sourcePlaylistID, serverId: serverID)
        guard let stored = fetched, !stored.songs.isEmpty, isLive(ticket),
              server.activeServer?.id == serverID else { return false }
        name = stored.name
        coverArtId = stored.coverArtId
        songs = stored.songs
        liveContentServerID = nil
        rebuildRowTokens()
        isOffline = true
        return true
    }

    // MARK: - Downloads

    private func markDownloaded(_ storedIDs: Set<String>) {
        songs = songs.map { row in row.withDownloaded(storedIDs.contains(row.id)) }
    }

    private func showErrorUnlessCancelled(_ failure: any Error) {
        guard !UserFacingError.isCancellation(failure) else { return }
        toasts.showError(UserFacingError.from(failure).displayMessage)
    }

    func downloadPlaylist() async {
        guard !isGenerated else {
            await downloadGeneratedCollection()
            return
        }
        guard let detail = playlistDetail, let serverID = server.activeServer?.id else { return }
        isDownloadingPlaylist = true
        defer { isDownloadingPlaylist = false }
        do {
            try await downloads.download(playlist: detail, serverId: serverID)
        } catch {
            showErrorUnlessCancelled(error)
        }
        let storedIDs = await downloads.downloadedSongIds(serverId: serverID)
        markDownloaded(storedIDs)
    }

    func cancelPlaylistDownload() async {
        guard let serverID = server.activeServer?.id else { return }
        await downloads.cancelPlaylistDownload(playlistId: sourcePlaylistID, serverId: serverID)
        let pendingIDs = songs.map(\.id)
        for songID in pendingIDs {
            await downloads.cancelDownload(songId: songID, serverId: serverID)
        }
        isDownloadingPlaylist = false
    }

    /// The full server song for a row: taken from the loaded playlist, or fetched
    /// for a generated collection. Nil when the row isn't part of this page.
    private func serverSong(for songID: String) async throws -> Song? {
        if let entry = playlistDetail?.entry?.first(where: { $0.id == songID }) {
            return entry
        }
        guard isGenerated, songs.contains(where: { $0.id == songID }) else { return nil }
        return try await library.song(id: songID)
    }

    func downloadSong(id: String) async {
        guard let serverID = server.activeServer?.id,
              let identity = try? server.requestIdentity(for: serverID) else { return }
        downloadingIds.insert(id)
        defer { downloadingIds.remove(id) }
        do {
            guard let target = try await serverSong(for: id) else { return }
            guard server.requestIsCurrent(identity), !Task.isCancelled else { return }
            try await downloads.download(song: target, serverId: serverID)
        } catch {
            toasts.showError(UserFacingError.from(error).displayMessage)
        }
        let storedIDs = await downloads.downloadedSongIds(serverId: serverID)
        guard server.requestIsCurrent(identity),
              let row = songs.firstIndex(where: { $0.id == id }) else { return }
        songs[row] = songs[row].withDownloaded(storedIDs.contains(id))
    }

    func downloadMissingTracks() async {
        guard !isGenerated else {
            await downloadGeneratedCollection()
            return
        }
        guard let detail = playlistDetail,
              let serverID = server.activeServer?.id,
              let entries = detail.entry else { return }
        let alreadyStored = Set(songs.compactMap { $0.isDownloaded ? $0.id : nil })
        let pending = entries.filter { !alreadyStored.contains($0.id) }
        if pending.isEmpty { return }
        isDownloadingPlaylist = true
        defer { isDownloadingPlaylist = false }
        var failureCount = 0
        for entry in pending {
            do {
                try await downloads.download(song: entry, serverId: serverID)
            } catch {
                failureCount += 1
            }
        }
        let storedIDs = await downloads.downloadedSongIds(serverId: serverID)
        markDownloaded(storedIDs)
        let nothingStored = songs.allSatisfy { !$0.isDownloaded }
        if failureCount > 0, nothingStored {
            toasts.showError(UserFacingError.downloadFailed.displayMessage)
        }
    }

    /// Fetches full server metadata for a generated collection only when a download
    /// is asked for. The download store keeps the local snapshot; the generated ID
    /// never reaches a playlist API.
    private func downloadGeneratedCollection() async {
        guard !isDownloadingPlaylist, !songs.isEmpty,
              let serverID = server.activeServer?.id,
              let identity = try? server.requestIdentity(for: serverID) else { return }
        let rows = songs
        let ticket = loadTicket
        isDownloadingPlaylist = true
        defer { isDownloadingPlaylist = false }
        do {
            var fullSongs: [Song] = []
            for row in rows {
                let fetchedSong = try await library.song(id: row.id)
                fullSongs.append(fetchedSong)
                guard isLive(ticket, for: identity) else { return }
            }
            let totalSeconds = rows.reduce(0) { $0 + $1.duration }
            let localCopy = PlaylistWithSongs(
                id: sourcePlaylistID,
                name: name,
                songCount: fullSongs.count,
                duration: Int(totalSeconds),
                owner: owner,
                changed: generatedUpdatedAt,
                entry: fullSongs
            )
            try await downloads.download(playlist: localCopy, serverId: serverID)
            let storedIDs = await downloads.downloadedSongIds(serverId: serverID)
            guard isLive(ticket, for: identity) else { return }
            markDownloaded(storedIDs)
        } catch {
            guard server.requestIsCurrent(identity) else { return }
            showErrorUnlessCancelled(error)
        }
    }

    func deleteDownload() async {
        guard let serverID = server.activeServer?.id,
              let identity = try? server.requestIdentity(for: serverID) else { return }
        // Removing the playlist as a whole lets the store keep files that other
        // playlists or albums still reference; deleting song by song destroyed them.
        do {
            try await downloads.remove(playlistId: sourcePlaylistID, serverId: serverID)
        } catch {
            let shouldReport = !UserFacingError.isCancellation(error) && server.requestIsCurrent(identity)
            if shouldReport {
                toasts.showError(UserFacingError.downloadRemovalFailed.displayMessage)
            }
            return
        }
        let storedIDs = await downloads.downloadedSongIds(serverId: serverID)
        if server.requestIsCurrent(identity) { markDownloaded(storedIDs) }
    }

    // MARK: - Track edits

    private func rebuildRowTokens() {
        rowTokens = songs.map { RowToken(token: UUID(), songID: $0.id) }
    }

    private func syncRowTokens() {
        let tokenOrder = rowTokens.map(\.songID)
        if tokenOrder != songs.map(\.id) { rebuildRowTokens() }
    }

    /// Runs edits one after another so server index changes land in the same order
    /// as the list changes; row tokens keep each edit pointed at the row the user
    /// chose even if an earlier edit fails and puts a row back.
    private func runAfterPendingEdits(_ operation: @escaping @MainActor () async -> Void) async {
        let predecessor = lastQueuedEdit?.work
        let marker = UUID()
        let work = Task { @MainActor in
            await predecessor?.value
            if Task.isCancelled { return }
            await operation()
        }
        lastQueuedEdit = QueuedEdit(marker: marker, work: work)
        defer {
            if lastQueuedEdit?.marker == marker { lastQueuedEdit = nil }
        }
        await work.value
    }

    func removeTrack(at index: Int) async {
        guard !isGenerated, songs.indices.contains(index),
              let serverID = server.activeServer?.id,
              let identity = try? server.requestIdentity(for: serverID) else { return }
        syncRowTokens()
        let chosen = rowTokens[index].token
        let ticket = loadTicket
        await runAfterPendingEdits { [self] in
            guard server.requestIsCurrent(identity), ticket == loadTicket,
                  let position = rowTokens.firstIndex(where: { $0.token == chosen }),
                  songs.indices.contains(position) else { return }
            let removedSong = songs.remove(at: position)
            let removedToken = rowTokens.remove(at: position)
            do {
                try await playlists.removeTracks(playlistId: sourcePlaylistID, indices: [position])
            } catch {
                guard server.requestIsCurrent(identity), ticket == loadTicket else { return }
                let slot = min(position, songs.count)
                songs.insert(removedSong, at: slot)
                rowTokens.insert(removedToken, at: slot)
                guard !UserFacingError.isCancellation(error) else { return }
                toasts.showError("Couldn’t remove the track.")
            }
        }
    }

    func moveTracks(from source: IndexSet, to destination: Int) async {
        guard !isGenerated, !source.isEmpty,
              source.allSatisfy({ songs.indices.contains($0) }),
              destination >= 0, destination <= songs.count,
              let serverID = server.activeServer?.id,
              let identity = try? server.requestIdentity(for: serverID) else { return }
        syncRowTokens()
        let moving = Set(source.map { rowTokens[$0].token })
        // The first row at or after the drop point that isn't moving; the moved rows
        // land just before it (or at the end when there is none).
        let landmark = rowTokens.dropFirst(destination).first(where: { !moving.contains($0.token) })?.token
        let ticket = loadTicket
        await runAfterPendingEdits { [self] in
            guard server.requestIsCurrent(identity), ticket == loadTicket else { return }
            let liveSource = IndexSet(rowTokens.indices.filter { moving.contains(rowTokens[$0].token) })
            guard liveSource.count == moving.count else { return }
            var liveDestination = songs.count
            if let landmark, let landmarkIndex = rowTokens.firstIndex(where: { $0.token == landmark }) {
                liveDestination = landmarkIndex
            }
            let songsBefore = songs
            let tokensBefore = rowTokens
            songs.move(fromOffsets: liveSource, toOffset: liveDestination)
            rowTokens.move(fromOffsets: liveSource, toOffset: liveDestination)
            do {
                try await playlists.reorderTracks(playlistId: sourcePlaylistID, orderedSongIds: songs.map(\.id))
            } catch {
                guard server.requestIsCurrent(identity), ticket == loadTicket else { return }
                songs = songsBefore
                rowTokens = tokensBefore
                guard !UserFacingError.isCancellation(error) else { return }
                toasts.showError("Couldn’t reorder tracks.")
            }
        }
    }
}
