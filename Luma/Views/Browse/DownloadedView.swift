// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData

/// Music stored on this device for the active server.
struct DownloadedView: View {
    @Environment(\.appContainer) private var container

    var body: some View {
        Group {
            if let serverId = container?.serverState.activeServer?.id {
                DownloadedContent(serverId: serverId).id(serverId)
            } else {
                EmptyStateView(systemImage: "arrow.down.circle", title: "No Server",
                               subtitle: "Connect to a server to manage downloads.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lumaContentWidth()
        .navigationTitle(String(localized: "Downloaded", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .navigationBarTitleDisplayModeInline()
    }
}

// MARK: - Content

struct DownloadedContent: View {
    @Namespace private var albumZoomNamespace
    @Environment(\.appContainer) var container
    let serverId: UUID
    @Query var albums: [DownloadedAlbum]
    @Query var playlists: [DownloadedPlaylist]
    @Query var tracks: [DownloadedTrack]
    @Query private var cachedTracks: [CachedTrack]
    @State var searchText = ""
    @State var selecting = false
    @State var selection: Set<DownloadSelection> = []
    @State var confirmingRemoval = false
    @State var removing = false
    @State var activity = DownloadActivity()
    @State var songResults: [DisplayableSong] = []
    @State var completedLookup: DownloadLookup?
    @State var lookupRevision = 0

    init(serverId: UUID) {
        self.serverId = serverId
        _albums = Query(filter: #Predicate { $0.serverId == serverId }, sort: [SortDescriptor(\.name)])
        _playlists = Query(filter: #Predicate { $0.serverId == serverId }, sort: [SortDescriptor(\.name)])
        _tracks = Query(filter: #Predicate { $0.serverId == serverId })
        _cachedTracks = Query(filter: #Predicate { $0.serverId == serverId })
    }

    var displayAlbums: [DownloadedAlbumDisplay] {
        DownloadedAlbumMerger.merge(records: albums, tracks: tracks)
    }

    private var hasNothing: Bool {
        displayAlbums.isEmpty && playlists.isEmpty && tracks.isEmpty && cachedTracks.isEmpty && activeDownloadCount == 0
    }

    private var recentItems: [DownloadedRecentItem] {
        let albumDates = Dictionary(albums.map { ($0.albumId, $0.downloadedAt) }, uniquingKeysWith: max)
        let trackDates = tracks.reduce(into: [String: Date]()) { dates, track in
            guard let id = track.albumId else { return }
            dates[id] = max(dates[id] ?? .distantPast, track.downloadedAt)
        }
        let albumItems = displayAlbums.map { display in
            DownloadedRecentItem(
                id: "album-\(display.albumId)",
                title: LocalizedTitles.shared.album(display.albumId, display.name),
                subtitle: display.artist.map(LocalizedTitles.shared.artist) ?? String(localized: "Album", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                coverArtId: display.coverArtId ?? display.albumId,
                downloadedAt: albumDates[display.albumId] ?? trackDates[display.albumId] ?? .distantPast,
                destination: .downloadedAlbum(display)
            )
        }
        let playlistItems = playlists.map { playlist in
            DownloadedRecentItem(
                id: "playlist-\(playlist.playlistId)",
                title: playlist.name,
                subtitle: String(localized: "Playlist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                coverArtId: playlist.coverArtId ?? playlist.playlistId,
                downloadedAt: playlist.downloadedAt,
                destination: .playlistById(id: playlist.playlistId, name: playlist.name, coverArtId: playlist.coverArtId)
            )
        }
        return (albumItems + playlistItems).sorted { $0.downloadedAt > $1.downloadedAt }
    }

    var body: some View {
        VStack(spacing: 0) {
            if selecting || !downloadLookup.text.isEmpty {
                downloadResults
            } else if hasNothing {
                ContentUnavailableView(
                    "Nothing downloaded", systemImage: "arrow.down.circle",
                    description: Text("Albums and playlists you download will be available here, even offline.")
                )
            } else {
                downloadedOverview
            }
        }
        .lumaLibrarySearch(text: $searchText, prompt: downloadSearchPrompt)
        .toolbar { ToolbarItem(placement: .primaryAction) { downloadSelectionControls } }
        .alert("Remove Downloads?", isPresented: $confirmingRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove Downloads", role: .destructive) {
                Task { await removeSelection() }
            }
        } message: {
            Text("Selected downloads will be removed from this device. Your library will stay on the server.")
        }
        .task(id: downloadLookup) { await refreshDownloadSearch(downloadLookup) }
        .task(id: serverId) {
            guard let container else { return }
            for await snapshot in container.downloadService.downloadActivity(serverId: serverId) {
                activity = snapshot
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumaOfflineMetadataChanged)) { _ in
            lookupRevision &+= 1
        }
    }

    // MARK: - Overview

    private var downloadedOverview: some View {
        let recent = recentItems
        return ScrollView {
            VStack(alignment: .leading, spacing: LumaSpacing.xl) {
                if activeDownloadCount > 0 { downloadProgressSummary }
                categoryLinks
                if !recent.isEmpty { recentGrid(recent) }
            }
            .padding(.horizontal, LumaSpacing.m)
            .padding(.top, LumaSpacing.s)
        }
        .miniPlayerBottomMargin()
    }

    /// The library pages, opened with their downloads filter on.
    private var categoryLinks: some View {
        VStack(spacing: 0) {
            NavigationLink { PlaylistListView(initialFilter: .downloads) } label: {
                categoryRow("Playlists", systemImage: "music.note.list")
            }
            categoryDivider
            NavigationLink { ArtistListView(initialFilter: .downloads) } label: {
                categoryRow("Artists", systemImage: "music.mic")
            }
            categoryDivider
            NavigationLink { AlbumsListView(initialFilter: .downloads) } label: {
                categoryRow("Albums", systemImage: "square.stack")
            }
            categoryDivider
            NavigationLink { SongsListView(initialFilter: .downloads) } label: {
                categoryRow("Songs", systemImage: "music.note")
            }
        }
        .buttonStyle(.plain)
    }

    /// Starts under the titles, past the symbol column.
    private var categoryDivider: some View { Divider().padding(.leading, 52) }

    private func categoryRow(_ title: LocalizedStringKey, systemImage: String) -> some View {
        HStack(spacing: LumaSpacing.m) {
            Image(systemName: systemImage).frame(width: 36)
            Text(title)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .font(.title2)
        .foregroundStyle(.primary)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }

    private func recentGrid(_ items: [DownloadedRecentItem]) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.m) {
            Text("Recently Downloaded Items").font(.title2.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: LumaSpacing.m)],
                      alignment: .leading, spacing: LumaSpacing.m) {
                ForEach(items) { item in
                    NavigationLink(value: item.destination.albumZoom(sourceID: item.id, namespace: albumZoomNamespace)) {
                        recentTile(item)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func recentTile(_ item: DownloadedRecentItem) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.xs) {
            GeometryReader { CoverArtCard(id: item.coverArtId, size: $0.size.width) }
                .aspectRatio(1, contentMode: .fit)
                .lumaMatchedTransitionSource(id: item.id, in: albumZoomNamespace)
            Text(item.title).font(.lumaCellTitle).foregroundStyle(.primary).lineLimit(1)
            Text(item.subtitle).font(.lumaCellSubtitle).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

private struct DownloadedRecentItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let coverArtId: String
    let downloadedAt: Date
    let destination: HomeDestination
}
