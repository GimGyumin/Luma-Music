// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

nonisolated enum DownloadSelection: Hashable, Sendable {
    case album(String)
    case playlist(String)
    case song(String)
}

nonisolated struct DownloadLookup: Equatable, Sendable {
    let text: String
    let selecting: Bool
    let trackCount: Int
    let revision: Int
}

extension DownloadedContent {
    var downloadSearchPrompt: String {
        String(localized: "Search Downloads", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    var downloadLookup: DownloadLookup {
        .init(text: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
              selecting: selecting, trackCount: tracks.count, revision: lookupRevision)
    }

    private var listedSongs: [DisplayableSong] {
        completedLookup == downloadLookup ? songResults : []
    }

    private var listedAlbums: [DownloadedAlbumDisplay] {
        let text = downloadLookup.text
        let results = Set(listedSongs.compactMap(\.albumId))
        return displayAlbums.filter {
            text.isEmpty || results.contains($0.albumId) || $0.name.localizedStandardContains(text)
                || $0.artist?.localizedStandardContains(text) == true
                || LocalizedTitleIndex.matches(text, album: $0.albumId, $0.name)
                || LocalizedTitleIndex.matches(text, artist: $0.artist)
        }
    }

    private var listedPlaylists: [DownloadedPlaylist] {
        let text = downloadLookup.text
        return playlists.filter { text.isEmpty || $0.name.localizedStandardContains(text) }
    }

    /// In the full list albums already cover their tracks. Searches expose song-level selection.
    private var displayedSongs: [DisplayableSong] {
        downloadLookup.text.isEmpty ? listedSongs.filter { $0.albumId == nil } : listedSongs
    }

    private var listedSelection: Set<DownloadSelection> {
        let albums = listedAlbums.map { DownloadSelection.album($0.albumId) }
        let lists = listedPlaylists.map { DownloadSelection.playlist($0.playlistId) }
        let songs = displayedSongs.map { DownloadSelection.song($0.id) }
        return Set((albums + lists + songs).filter { !isTransferring($0) })
    }

    private var pendingSongIDs: Set<String> {
        Set(activity.transfers.keys).union(activity.pendingByAlbum.values.joined())
    }

    var activeDownloadCount: Int { pendingSongIDs.count }

    var downloadProgressSummary: some View {
        HStack(spacing: LumaSpacing.s) {
            ProgressView()
            Text("\(activeDownloadCount) downloads in progress")
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, LumaSpacing.s)
    }

    private func isTransferring(_ item: DownloadSelection) -> Bool {
        switch item {
        case .album(let id):
            activity.pendingByAlbum[id] != nil
        case .playlist(let id):
            playlists.first { $0.playlistId == id }?.songIds.contains {
                activity.transfers[$0] != nil
            } == true
        case .song(let id):
            pendingSongIDs.contains(id)
        }
    }

    @ViewBuilder
    var downloadSelectionControls: some View {
        if selecting {
            Menu {
                Button("Select All") { selection.formUnion(listedSelection) }
                    .disabled(listedSelection.isSubset(of: selection))
                Button("Deselect All") { selection.removeAll() }
                    .disabled(selection.isEmpty)
                Button("Remove Downloads", systemImage: "trash", role: .destructive) {
                    confirmingRemoval = true
                }
                .disabled(selection.isEmpty)
            } label: {
                Label("Download Selection", systemImage: "ellipsis.circle")
            }
            .disabled(removing)
            LumaToolbarConfirmButton(isEnabled: !removing) {
                selecting = false
                selection.removeAll()
            }
        } else {
            Button("Select") { selecting = true }
                .disabled(displayAlbums.isEmpty && playlists.isEmpty && tracks.isEmpty)
                .accessibilityIdentifier("downloads.select")
        }
    }

    var downloadResults: some View {
        List {
            if activeDownloadCount > 0 { downloadProgressSummary }
            if !listedAlbums.isEmpty {
                Section("Albums") {
                    ForEach(listedAlbums) { album in
                        downloadResult(
                            .album(album.albumId), title: LocalizedTitles.shared.album(album.albumId, album.name),
                            subtitle: album.artist.map(LocalizedTitles.shared.artist), cover: album.coverArtId ?? album.albumId
                        ) { label in
                            NavigationLink(value: HomeDestination.downloadedAlbum(album)) { label }
                        }
                    }
                }
            }
            if !listedPlaylists.isEmpty {
                Section("Playlists") {
                    ForEach(listedPlaylists) { playlist in
                        downloadResult(
                            .playlist(playlist.playlistId), title: playlist.name,
                            subtitle: nil, cover: playlist.coverArtId ?? playlist.playlistId
                        ) { label in
                            NavigationLink(value: HomeDestination.playlistById(
                                id: playlist.playlistId, name: playlist.name, coverArtId: playlist.coverArtId)
                            ) { label }
                        }
                    }
                }
            }
            if !displayedSongs.isEmpty {
                Section("Songs") {
                    ForEach(displayedSongs) { song in
                        downloadResult(
                            .song(song.id), title: song.shownTitle, subtitle: song.shownArtist,
                            cover: song.coverArtId ?? song.albumId ?? song.id
                        ) { label in
                            Button {
                                Task { try? await container?.playerService.play(tracks: [song], startIndex: 0) }
                            } label: { label }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .miniPlayerBottomMargin()
        .overlay {
            if completedLookup == downloadLookup, listedAlbums.isEmpty, listedPlaylists.isEmpty,
               displayedSongs.isEmpty, activeDownloadCount == 0 {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting, !selection.isEmpty {
                Button("Remove Downloads", systemImage: "trash", role: .destructive) {
                    confirmingRemoval = true
                }
                .tint(.red)
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .padding(LumaSpacing.s)
                .background(.regularMaterial)
                .disabled(removing)
            }
        }
    }

    @ViewBuilder
    private func downloadResult<Destination: View>(
        _ item: DownloadSelection, title: String, subtitle: String?, cover: String,
        @ViewBuilder destination: (DownloadResultLabel) -> Destination
    ) -> some View {
        let transferring = isTransferring(item)
        let label = DownloadResultLabel(
            title: title, subtitle: subtitle, cover: cover, transferring: transferring)
        if selecting {
            let selected = selection.contains(item)
            Button {
                if selection.remove(item) == nil { selection.insert(item) }
            } label: {
                HStack(spacing: LumaSpacing.m) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                    label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .disabled(removing || transferring)
        } else {
            destination(label)
        }
    }

    func refreshDownloadSearch(_ lookup: DownloadLookup) async {
        if !lookup.text.isEmpty {
            try? await Task.sleep(for: .milliseconds(160))
        }
        guard !Task.isCancelled, let container else { return }
        let store = SearchDownloadStore(modelContainer: container.modelContainer)
        let songs: [DisplayableSong]
        if lookup.text.isEmpty {
            songs = lookup.selecting ? await store.downloadedSongs(serverId: serverId) : []
        } else {
            songs = await store.matching(lookup.text, serverId: serverId)
        }
        guard !Task.isCancelled, lookup == downloadLookup else { return }
        songResults = songs
        completedLookup = lookup
    }

    func removeSelection() async {
        guard let container, container.serverState.activeServer?.id == serverId, !removing else { return }
        removing = true
        defer { removing = false }
        let service = container.downloadService
        var remaining = selection
        var removalFailed = false
        for item in selection {
            if Task.isCancelled { break }
            guard !isTransferring(item), !containsCurrentTrack(item) else { continue }
            do {
                switch item {
                case .album(let id):
                    guard !(await service.isDownloadingAlbum(id)), !containsCurrentTrack(item) else { continue }
                    try await service.remove(albumId: id, serverId: serverId)
                case .playlist(let id):
                    guard !(await service.isDownloadingPlaylist(id)), !containsCurrentTrack(item) else { continue }
                    try await service.remove(playlistId: id, serverId: serverId)
                case .song(let id):
                    guard !(await service.isDownloading(songId: id, serverId: serverId)),
                          !containsCurrentTrack(item) else { continue }
                    try await service.remove(songId: id, serverId: serverId)
                }
                remaining.remove(item)
            } catch {
                if !UserFacingError.isCancellation(error) { removalFailed = true }
            }
        }
        selection = remaining
        if remaining.isEmpty {
            selecting = false
        } else if removalFailed {
            container.toastService.showError(UserFacingError.downloadRemovalFailed.displayMessage)
        } else if !Task.isCancelled {
            container.toastService.showError(String(
                localized: "Some downloads could not be removed. Wait for playback or downloads to finish and try again.",
                bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    private func containsCurrentTrack(_ item: DownloadSelection) -> Bool {
        guard let state = container?.playerState,
              state.playbackState != .idle, let current = state.currentTrack else { return false }
        let saved = tracks.first {
            $0.songId == current.id || $0.currentRemoteID == current.id || $0.legacyRemoteIDs?.contains(current.id) == true
        }
        let ids = Set([current.id, saved?.songId].compactMap { $0 })
        switch item {
        case .album(let id):
            return current.albumId == id || saved?.albumId == id
                || albums.first { $0.albumId == id }?.songIds?.contains(where: ids.contains) == true
        case .playlist(let id):
            return playlists.first { $0.playlistId == id }?.songIds.contains(where: ids.contains) == true
        case .song(let id): return ids.contains(id)
        }
    }
}

private struct DownloadResultLabel: View {
    let title: String
    let subtitle: String?
    let cover: String
    let transferring: Bool

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            CoverArtCard(id: cover, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.lumaCellSubtitle).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if transferring {
                ProgressView().accessibilityLabel("Downloading")
            } else {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Downloaded")
            }
        }
    }
}
