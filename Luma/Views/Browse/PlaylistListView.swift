// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import AppIntents

/// The Playlists library screen: the server's playlists (or only those downloaded here), searchable and
/// sortable, with an offline fallback built from the downloaded copies.
struct PlaylistListView: View {
    let zoomNamespace: Namespace.ID?
    @Environment(\.appContainer) private var container
    @State private var model: LibraryPageModel<[Playlist]>?
    @State private var isCreatingPlaylist = false
    @State private var query = ""
    @State private var playlistFilter: PlaylistLibraryFilter
    @AppStorage("luma.playlistSort") private var playlistSort: PlaylistSort = .title
    @Query private var downloadedPlaylists: [DownloadedPlaylist]

    init(zoomNamespace namespace: Namespace.ID? = nil, initialFilter: PlaylistLibraryFilter = .all) {
        self.zoomNamespace = namespace
        _playlistFilter = State(initialValue: initialFilter)
    }

    /// True only when the container reports the server as reachable.
    private var isOnline: Bool { container?.serverState.isOnline == true }

    var body: some View {
        VStack(spacing: 0) {

            Group {
                if let model {
                    stateView(model)
                        .transition(.opacity)
                } else {
                    LoadingStateView()
                }
            }
            .lumaContentReveal(isReady: model.map { !($0.isLoading && $0.content.isEmpty) } ?? false)
            .navigationTitle(String(localized: "Playlists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .navigationBarTitleDisplayModeLarge()
            .lumaLibrarySearch(
                text: $query,
                prompt: String(localized: "Search Playlists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )
            .toolbar { listToolbar }
        }
        .lumaContentWidth()
        .sheet(isPresented: $isCreatingPlaylist) {
            CreatePlaylistSheet { _ in reload() }
        }
        .task(id: container?.serverState.isOnline) {
            guard let library = container?.libraryService else { return }
            if model == nil {
                model = LibraryPageModel.playlists(from: library)
            }
            guard isOnline else { return }
            await model?.load()
        }
        // Deleting a playlist from a detail surface posts this — reload so the list reflects it on return,
        // without a blanket `.onAppear` reload (which would re-fetch on every navigation).
        .onReceive(NotificationCenter.default.publisher(for: .lumaPlaylistDeleted)) { _ in reload() }
    }

    private func reload() {
        Task { await model?.load() }
    }

    @ToolbarContentBuilder
    private var listToolbar: some ToolbarContent {
        // Music: [+ | sort] share one capsule; More stands apart.
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                isCreatingPlaylist = true
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(Text("New Playlist"))
            .disabled(!isOnline)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Sort By", selection: $playlistSort) {
                    ForEach(PlaylistSort.allCases, id: \.self) { sort in
                        Label(sort.label, systemImage: sort.systemImage).tag(sort)
                    }
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
            }
            .accessibilityLabel("Sort playlists")
        }
        if #available(iOS 26, *) {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Playlists", selection: $playlistFilter) {
                    ForEach(PlaylistLibraryFilter.allCases, id: \.self) { filter in
                        Label(filter.label, systemImage: filter.systemImage).tag(filter)
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("Filter playlists")
        }
    }

    /// Loading, offline, error and empty states, falling through to the list itself.
    @ViewBuilder
    private func stateView(_ model: LibraryPageModel<[Playlist]>) -> some View {
        let nothingLoaded = model.content.isEmpty
        VStack(spacing: 0) {
            if model.isLoading && nothingLoaded {
                LoadingStateView()
            } else if container?.serverState.isOnline == false && nothingLoaded {
                if let activeServerID = container?.serverState.activeServer?.id {
                    OfflinePlaylistsView(server: activeServerID)
                } else {
                    LoadFailureView(
                        title: String(localized: "No Internet Connection", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                        message: String(localized: "Connect to your server to browse playlists.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                }
            } else if nothingLoaded, let loadError = model.error {
                LoadFailureView(
                    title: String(localized: "Unable to Load Playlists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    error: loadError) { await model.load() }
            } else if nothingLoaded {
                EmptyStateView(systemImage: "list.bullet", title: "No Playlists",
                               subtitle: "Create playlists on your server to see them here.")
            } else {
                playlistList(model)
                    .transition(.opacity)
            }
        }
    }

    private func playlistList(_ model: LibraryPageModel<[Playlist]>) -> some View {
        let shown = displayedPlaylists(model.content)
        return List {
            if shown.isEmpty {
                ContentUnavailableView.search(text: query)
                    .listRowSeparator(.hidden)
            }

            ForEach(shown) { entry in
                NavigationLink(value: HomeDestination.playlist(entry)) {
                    ServerPlaylistRow(summary: entry, namespace: zoomNamespace,
                                      onListChanged: { Task { await model.load() } })
                        .appEntityIdentifier(playlistEntityIdentifier(entry))
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await model.load() }
        .miniPlayerBottomMargin()
    }

    /// Narrows to downloaded playlists when that filter is on, applies the search text (name or owner),
    /// then sorts.
    private func displayedPlaylists(_ playlists: [Playlist]) -> [Playlist] {
        var scoped = playlists
        if playlistFilter == .downloads, let serverId = container?.serverState.activeServer?.id {
            let downloadedIDs = Set(downloadedPlaylists.lazy.filter { $0.serverId == serverId }.map(\.playlistId))
            scoped = playlists.filter { downloadedIDs.contains($0.id) }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return playlistSort.sorted(scoped) }
        return playlistSort.sorted(scoped.filter { entry in
            entry.name.localizedCaseInsensitiveContains(needle)
                || (entry.owner?.localizedCaseInsensitiveContains(needle) == true)
        })
    }

    private func playlistEntityIdentifier(_ item: Playlist) -> EntityIdentifier? {
        guard #available(iOS 27.0, macOS 27.0, *) else { return nil }
        return OnscreenEntityAnnotation.playlistIdentifier(
            id: item.id,
            title: item.name,
            trackCount: item.songCount,
            serverId: container?.serverState.activeServer?.id
        )
    }
}

enum PlaylistLibraryFilter: String, CaseIterable {
    case all, downloads

    var label: String { self == .all ? "All Playlists" : "Downloaded" }

    var systemImage: String { self == .all ? "music.note.list" : "arrow.down.circle" }
}

private enum PlaylistSort: String, CaseIterable {
    case title, recentlyUpdated, recentlyCreated

    /// Menu title and SF Symbol for each order.
    private var presentation: (title: String, symbol: String) {
        switch self {
        case .title: ("Title", "textformat")
        case .recentlyUpdated: ("Recently Updated", "clock.arrow.circlepath")
        case .recentlyCreated: ("Date Added", "calendar")
        }
    }

    var label: String { presentation.title }

    var systemImage: String { presentation.symbol }

    func sorted(_ playlists: [Playlist]) -> [Playlist] {
        switch self {
        case .title:
            return playlists.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .recentlyUpdated:
            return playlists.sorted { ($0.changed ?? .distantPast) > ($1.changed ?? .distantPast) }
        case .recentlyCreated:
            return playlists.sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
        }
    }
}

// MARK: - Online playlist row

private enum PlaylistRowStyle {
    case row
    case grid
}

private struct ServerPlaylistRow: View {
    let summary: Playlist
    let namespace: Namespace.ID?
    let style: PlaylistRowStyle
    /// Called after the playlist was deleted on the server, so the list can refetch.
    let onListChanged: (() -> Void)?

    @Environment(\.appContainer) private var container
    @State private var isConfirmingDelete = false
    /// Drives the delete dialog's "playlist only / + downloads" choice — present only when the playlist has a
    /// downloaded copy on this device.
    @Query private var localCopies: [DownloadedPlaylist]

    init(summary: Playlist, namespace zoom: Namespace.ID? = nil, style layout: PlaylistRowStyle = .row,
         onListChanged: (() -> Void)? = nil) {
        self.summary = summary
        self.namespace = zoom
        self.style = layout
        self.onListChanged = onListChanged
        let targetID = summary.id
        _localCopies = Query(filter: #Predicate<DownloadedPlaylist> { copy in copy.playlistId == targetID })
    }

    var body: some View {
        Group {
            if style == .grid {
                gridBody
            } else {
                rowBody
            }
        }
        .playlistMenu(id: summary.id, name: summary.name, coverArtId: summary.coverArt) {
            isConfirmingDelete = true
        }
        .deletePlaylistConfirmation(playlistName: summary.name, isPresented: $isConfirmingDelete,
                                    hasDownloads: localCopies.count > 0) { purge in
            delete(purgingDownloads: purge)
        }
    }

    private func delete(purgingDownloads purge: Bool) {
        Task {
            guard let container else { return }
            do {
                // The service deletes server-side first and rolls its own cache back on failure, so it is
                // safe to refresh the (server-fresh) list only AFTER a confirmed success.
                try await container.playlistService.deletePlaylist(id: summary.id, purgeDownloads: purge)
                onListChanged?()
                container.toastService.showConfirmation("Playlist Deleted")
            } catch {
                // Server refused / unreachable: surface it and leave the playlist in place. Do NOT refresh
                // or remove anything locally — the deletion never happened.
                Logger.playlist.error("[PLAYLIST] delete failed id=\(summary.id, privacy: .public): \(error.logSummary, privacy: .public)")
                container.toastService.showError("Couldn’t delete the playlist. Try again.")
            }
        }
    }

    /// Music's library row: a 64 pt cover and the title alone.
    private var rowBody: some View {
        HStack(spacing: LumaSpacing.l) {
            PlaylistCoverThumbnail(playlistId: summary.id, serverId: nil, coverArtId: summary.coverArt ?? summary.id,
                                   title: summary.name, size: 64, cornerRadius: LumaCornerRadius.s)
                .lumaMatchedTransitionSource(id: summary.id, in: namespace)
            Text(summary.name)
                .font(.title3)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.vertical, LumaSpacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(LumaCountLabel.tracks(summary.songCount)))
    }

    private var gridBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                PlaylistCoverThumbnail(
                    playlistId: summary.id,
                    serverId: nil,
                    coverArtId: summary.coverArt ?? summary.id,
                    title: summary.name,
                    size: max(1, geometry.size.width)
                )
                .lumaMatchedTransitionSource(id: summary.id, in: namespace)
            }
            .aspectRatio(1, contentMode: .fit)

            Text(summary.name)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(LumaCountLabel.tracks(summary.songCount))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Offline Playlists

/// Shown while the server is unreachable: the playlists downloaded for the active server, by name.
private struct OfflinePlaylistsView: View {
    let serverId: UUID
    @Query private var copies: [DownloadedPlaylist]

    init(server: UUID) {
        self.serverId = server
        let owner = server
        _copies = Query(
            filter: #Predicate<DownloadedPlaylist> { copy in copy.serverId == owner },
            sort: [SortDescriptor(\DownloadedPlaylist.name)]
        )
    }

    var body: some View {
        if copies.isEmpty {
            LoadFailureView(
                title: String(localized: "No Internet Connection", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                message: String(localized: "No downloaded playlists available. Download playlists while online to listen offline.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        } else {
            List {
                Section {
                    ForEach(copies) { copy in
                        NavigationLink(value: HomeDestination.playlistById(id: copy.playlistId, name: copy.name, coverArtId: copy.coverArtId)) {
                            DownloadedPlaylistRow(copy: copy)
                        }
                    }
                } header: {
                    Text("Downloaded Playlists")
                }
            }
            .listStyle(.plain)
        }
    }
}

private struct DownloadedPlaylistRow: View {
    let copy: DownloadedPlaylist

    var body: some View {
        HStack(spacing: LumaSpacing.l) {
            PlaylistCoverThumbnail(playlistId: copy.playlistId, serverId: nil,
                                   coverArtId: copy.coverArtId ?? copy.playlistId, title: copy.name,
                                   size: 64, cornerRadius: LumaCornerRadius.s)
            Text(copy.name)
                .font(.title3)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.vertical, LumaSpacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(LumaCountLabel.tracks(copy.tracksCount)))
        .playlistMenu(id: copy.playlistId, name: copy.name, coverArtId: copy.coverArtId)
    }
}

private extension View {
    /// The playlist context menu shared by server-backed and downloaded rows.
    func playlistMenu(id: String, name: String, coverArtId: String?, onDelete: (() -> Void)? = nil) -> some View {
        collectionContextMenu(itemType: .playlist, itemId: id, displayName: name, displaySubtitle: "Playlist",
                              coverArtId: coverArtId, coverImage: nil, onDelete: onDelete)
    }
}
