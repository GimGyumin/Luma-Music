// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import UIKit

struct HomeView: View {
    @Environment(\.appContainer) private var container
    @Environment(\.modelContext) private var dataContext
    @Environment(AccountSheetPresentation.self) private var accountPresentation: AccountSheetPresentation?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.tabBarPlacement) private var tabBarPlacement
    @Query(sort: \PinnedItem.sortOrder) private var pinRows: [PinnedItem]
    @Query private var latestAlbumDownloads: [DownloadedAlbum]
    @Query private var latestPlaylistDownloads: [DownloadedPlaylist]
    var librarySyncStatus: LibraryAccountSyncCard.Status?
    var onLibrarySyncRetry: () -> Void

    /// Each download query reads only this many of the newest rows, and the merged shelf keeps as many.
    nonisolated private static let recentDownloadLimit = 24

    init(librarySyncStatus: LibraryAccountSyncCard.Status? = nil, onLibrarySyncRetry: @escaping () -> Void = {}) {
        self.librarySyncStatus = librarySyncStatus
        self.onLibrarySyncRetry = onLibrarySyncRetry
        var albumFetch = FetchDescriptor<DownloadedAlbum>(sortBy: [SortDescriptor(\DownloadedAlbum.downloadedAt, order: .reverse)])
        albumFetch.fetchLimit = Self.recentDownloadLimit
        _latestAlbumDownloads = Query(albumFetch)
        var playlistFetch = FetchDescriptor<DownloadedPlaylist>(sortBy: [SortDescriptor(\DownloadedPlaylist.downloadedAt, order: .reverse)])
        playlistFetch.fetchLimit = Self.recentDownloadLimit
        _latestPlaylistDownloads = Query(playlistFetch)
    }

    @Namespace private var pinnedCardsZoom
    @Namespace private var recentAlbumsZoom
    @Namespace private var playlistsZoom
    /// Owned by the Home page, not by each downloaded card. LazyVGrid can rebuild a
    /// card while its album detail is pushed; a per-card namespace then no longer
    /// matches the namespace stored in the navigation route on pop.
    @Namespace private var downloadsZoomNamespace
    /// When false (Pad / Library stack parent), destinations are registered once above.
    @Environment(\.registersHomeDestinations) private var registersHomeDestinations
    @State private var homeModel: HomeViewModel?
    @State private var isCreatingPlaylist = false
    @State private var isEditingPins = false
    @State private var isHeaderScrolled = false
    // Local mutable copy for smooth drag-to-reorder; re-synced from @Query when pin identity/order changes.
    @State private var orderedPins = [PinnedItem]()
    @State private var offlineSongIDs = Set<String>()
    @State private var offlineAvailability: [String: Bool] = [:]
    @State private var offlineAvailabilityReady = false
    @State private var offlineAvailabilityRefresh = 0
    @State private var hoveredDropTargetID: String?

    private var recentGrid: [GridItem] {
        [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: LumaSpacing.m)]
    }

    private var pinnedGrid: [GridItem] {
        [GridItem(.adaptive(minimum: 100, maximum: 140), spacing: LumaSpacing.m)]
    }

    private var isOnline: Bool { container?.serverState.canUseServer == true }
    private var isSwitchingLibrary: Bool { librarySyncStatus == .syncing }

    /// Albums and playlists downloaded for the active account, newest first.
    private var recentDownloads: [RecentDownload] {
        guard let serverID = container?.serverState.activeServer?.id else { return [] }
        let albums = latestAlbumDownloads
            .filter { $0.serverId == serverID && $0.tracksCount > 0 }
            .map { Self.recentDownload(album: $0, serverID: serverID) }
        let playlists = latestPlaylistDownloads
            .filter { $0.serverId == serverID && $0.tracksCount > 0 }
            .map { Self.recentDownload(playlist: $0, serverID: serverID) }
        let newestFirst = (albums + playlists).sorted { $0.savedAt > $1.savedAt }
        return Array(newestFirst.prefix(Self.recentDownloadLimit))
    }

    private static func recentDownload(album row: DownloadedAlbum, serverID: UUID) -> RecentDownload {
        RecentDownload(
            id: "\(serverID.uuidString):album:\(row.albumId)",
            contentID: row.albumId,
            kind: .album,
            name: row.name,
            byline: row.artist ?? "",
            coverArtId: row.coverArtId,
            savedAt: row.downloadedAt,
            serverId: serverID
        )
    }

    private static func recentDownload(playlist row: DownloadedPlaylist, serverID: UUID) -> RecentDownload {
        RecentDownload(
            id: "\(serverID.uuidString):playlist:\(row.playlistId)",
            contentID: row.playlistId,
            kind: .playlist,
            name: row.name,
            byline: "",
            coverArtId: row.coverArtId,
            savedAt: row.downloadedAt,
            serverId: serverID
        )
    }

    /// The active account's pins in their local order; offline, only pins that can still play.
    private var displayedPins: [PinnedItem] {
        guard let serverID = container?.serverState.activeServer?.id else { return [] }
        let accountPins = orderedPins.filter { $0.serverId == serverID }
        return isOnline ? accountPins : accountPins.filter { pinIsUsableOffline($0) }
    }

    private func pinIsUsableOffline(_ pin: PinnedItem) -> Bool {
        // The first frame keeps the legacy synchronous answer; subsequent
        // evaluations use the task-owned snapshot below instead of fetching
        // SwiftData from a view computed property on every body pass.
        guard offlineAvailabilityReady else { return computeOfflineAvailability(pin) }
        return offlineAvailability[pin.id] ?? false
    }

    private func computeOfflineAvailability(
        _ item: PinnedItem,
        downloadedSongIDs: Set<String>? = nil
    ) -> Bool {
        let targetID = item.itemId
        let serverID = item.serverId
        let usableSongs = downloadedSongIDs ?? offlineSongIDs
        switch PinnedItemType(rawValue: item.itemType) {
        case .album:
            return hasAnyRow(FetchDescriptor<DownloadedAlbum>(
                predicate: #Predicate { $0.albumId == targetID && $0.serverId == serverID && $0.tracksCount > 0 }
            ))
        case .playlist:
            return hasAnyRow(FetchDescriptor<DownloadedPlaylist>(
                predicate: #Predicate { $0.playlistId == targetID && $0.serverId == serverID && $0.tracksCount > 0 }
            ))
        case .song:
            return usableSongs.contains(targetID)
        case .artist:
            // An artist counts when at least one of their downloaded tracks is actually playable.
            let artistTracks = FetchDescriptor<DownloadedTrack>(
                predicate: #Predicate { $0.artistId == targetID && $0.serverId == serverID }
            )
            let rows = (try? dataContext.fetch(artistTracks)) ?? []
            return rows.contains { usableSongs.contains($0.songId) }
        case nil:
            return false
        }
    }

    private func hasAnyRow<Row: PersistentModel>(_ descriptor: FetchDescriptor<Row>) -> Bool {
        (try? dataContext.fetch(descriptor).first) != nil
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LumaSpacing.xl) {
                if let librarySyncStatus {
                    LibraryAccountSyncCard(status: librarySyncStatus, onRetry: onLibrarySyncRetry)
                }
                if !isSwitchingLibrary, !displayedPins.isEmpty {
                    pinnedGridSection
                }
                libraryLinks
                if !isSwitchingLibrary { recentShelf }
            }
            .padding(.horizontal, LumaSpacing.l)
            .padding(.top, LumaSpacing.m)
            .padding(.bottom, LumaSpacing.xl)
        }
        .miniPlayerBottomMargin()
        .navigationTitle(String(localized: "Library", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .lumaRootTabTitleAlignment()
        .lumaScrollingRootHeader(isScrolled: $isHeaderScrolled)
        .toolbar {
            if !isHeaderScrolled {
                if isEditingPins {
                    ToolbarItem(placement: .topBarTrailing) {
                        LumaToolbarConfirmButton {
                            HapticFeedback.light.trigger()
                            withAnimation(LumaAnimation.chrome) { isEditingPins = false }
                        }
                    }
                } else {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            isCreatingPlaylist = true
                        } label: {
                            Image(systemName: "text.badge.plus")
                        }
                        .disabled(!isOnline || isSwitchingLibrary)
                        .accessibilityLabel(String(localized: "New Playlist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))

                        Menu {
                            Button {
                                HapticFeedback.light.trigger()
                                withAnimation(LumaAnimation.chrome) { isEditingPins = true }
                            } label: {
                                Label(
                                    String(localized: "Edit Pins", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                                    systemImage: "pin"
                                )
                            }
                            .disabled(displayedPins.isEmpty || isSwitchingLibrary)
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel(String(localized: "More", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    }
                }
            }
        }
        .sheet(isPresented: $isCreatingPlaylist) { CreatePlaylistSheet { _ in } }
        .modifier(HomeDestinationRegistrar(
            isActive: registersHomeDestinations,
            recentlyAddedZoomNamespace: recentAlbumsZoom,
            playlistZoomNamespace: playlistsZoom,
            pinnedZoomNamespace: pinnedCardsZoom
        ))
        .onAppear { orderedPins = pinRows }
        .task(id: "offline-\(container?.serverState.accountRevision ?? 0)-\(isOnline)-\(orderedPins.map(\.id).joined(separator: ","))-\(offlineAvailabilityRefresh)") {
            guard let container, let sid = container.serverState.activeServer?.id,
                  let identity = try? container.serverState.requestIdentity(for: sid) else {
                offlineSongIDs = []
                offlineAvailability = [:]
                offlineAvailabilityReady = false
                return
            }
            let ids = await container.downloadService.downloadedSongIds(serverId: sid)
            guard container.serverState.requestIsCurrent(identity), !Task.isCancelled else { return }
            let accountPins = orderedPins.filter { $0.serverId == sid }
            // A repeated id keeps its last answer, exactly like assigning in a loop.
            let availability = Dictionary(
                accountPins.map { ($0.id, computeOfflineAvailability($0, downloadedSongIDs: ids)) },
                uniquingKeysWith: { _, latest in latest }
            )
            guard container.serverState.requestIsCurrent(identity), !Task.isCancelled else { return }
            offlineSongIDs = ids
            offlineAvailability = availability
            offlineAvailabilityReady = true
        }
        // One notification per finished track: debounce, as the storage screen does, so a large
        // album or playlist download does not restart a full downloads scan for every track.
        .onReceive(NotificationCenter.default.publisher(for: .lumaDownloadCompleted)
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)) { _ in
            offlineAvailabilityRefresh &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumaOfflineMetadataChanged)) { _ in
            offlineAvailabilityRefresh &+= 1
        }
        // Track identity + order, not just count: detect same-count replacement and reorder edits.
        .onChange(of: pinRows.map(\.id)) { _, _ in orderedPins = pinRows }
        .onChange(of: displayedPins.isEmpty) { _, isEmpty in
            if isEmpty, isEditingPins {
                withAnimation(LumaAnimation.chrome) { isEditingPins = false }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumaServerCredentialsChanged)) { _ in
            guard !isSwitchingLibrary else { return }
            Task {
                await homeModel?.loadLibrary(force: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumaFavoritesChanged)) { _ in
            guard !isSwitchingLibrary else { return }
            Task { await homeModel?.loadStarred(force: true) }
        }
        .task(id: isOnline && !isSwitchingLibrary) {
            guard isOnline, !isSwitchingLibrary, let svc = container?.libraryService else { return }
            if homeModel == nil { homeModel = HomeViewModel(libraryService: svc) }
            guard let vm = homeModel, isOnline else { return }
            // Wait for Listen Now's first claim on the Subsonic client before starring/library lists.
            await AppBootGate.waitForHome()
            await vm.loadLibrary()
        }
    }

    // MARK: - Favorites shelf (starred artists / albums / songs)

    // MARK: - macOS carousels

    // MARK: - Pinned section

    private var pinnedGridSection: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            LazyVGrid(columns: pinnedGrid, spacing: LumaSpacing.m) {
                ForEach(displayedPins) { pin in
                    reorderablePinCard(pin)
                }
            }
        }
    }

    /// A pin tile that shows a remove badge while editing and accepts other pins dropped onto it.
    private func reorderablePinCard(_ pin: PinnedItem) -> some View {
        HomePinTile(pin: pin, zoomNamespace: pinnedCardsZoom)
            .overlay(alignment: .topLeading) {
                if isEditingPins {
                    unpinBadge(for: pin)
                }
            }
            .scaleEffect(hoveredDropTargetID == pin.id ? 1.05 : 1.0)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: hoveredDropTargetID)
            .draggable(pin.id)
            .dropDestination(for: String.self) { droppedIDs, _ in
                guard let draggedID = droppedIDs.first else { return false }
                return movePin(withID: draggedID, onto: pin)
            } isTargeted: { isHovering in
                hoveredDropTargetID = isHovering ? pin.id : nil
            }
    }

    private func unpinBadge(for pin: PinnedItem) -> some View {
        Button {
            unpin(pin)
        } label: {
            Image(systemName: "minus.circle.fill")
                .font(.title2)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black)
        }
        .buttonStyle(.plain)
        .padding(LumaSpacing.xs)
        .accessibilityLabel(String(localized: "Unpin", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }

    /// Puts the dragged pin in `target`'s slot and saves the new order. Dropping a pin on itself,
    /// or an id that is no longer listed, is rejected.
    private func movePin(withID draggedID: String, onto target: PinnedItem) -> Bool {
        guard draggedID != target.id,
              let fromIndex = orderedPins.firstIndex(where: { $0.id == draggedID }),
              let toIndex = orderedPins.firstIndex(where: { $0.id == target.id })
        else { return false }
        // `move(toOffset:)` counts the gap before an element, so moving down lands one past the target.
        let insertionOffset = toIndex > fromIndex ? toIndex + 1 : toIndex
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            orderedPins.move(fromOffsets: IndexSet(integer: fromIndex), toOffset: insertionOffset)
        }
        container?.pinService.reorder(items: orderedPins)
        return true
    }

    /// Removes a pinned item from Home and mirrors it locally for instant feedback.
    private func unpin(_ pin: PinnedItem) {
        guard pin.serverId == container?.serverState.activeServer?.id,
              let kind = PinnedItemType(rawValue: pin.itemType) else { return }
        HapticFeedback.light.trigger()
        container?.pinService.unpin(itemType: kind, itemId: pin.itemId)
        withAnimation(LumaAnimation.chrome) {
            orderedPins.removeAll { $0.id == pin.id }
        }
    }

    // MARK: - Library section

    /// One Library destination; both layouts below read the same ordered list.
    private struct LibraryEntry: Identifiable {
        let destination: HomeDestination
        let title: String
        let symbol: String
        var lockedWhileSwitching = true
        var id: String { symbol }
    }

    private var libraryEntries: [LibraryEntry] {
        [
            LibraryEntry(destination: .libraryPlaylists,
                         title: String(localized: "Playlists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                         symbol: "music.note.list"),
            LibraryEntry(destination: .libraryArtists,
                         title: String(localized: "Artists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                         symbol: "music.mic"),
            LibraryEntry(destination: .libraryAlbums,
                         title: String(localized: "Albums", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                         symbol: "square.stack"),
            LibraryEntry(destination: .librarySongs,
                         title: String(localized: "Songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                         symbol: "music.note"),
            // Downloads stay reachable while the library switches accounts.
            LibraryEntry(destination: .libraryDownloads,
                         title: String(localized: "Downloaded", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                         symbol: "arrow.down.circle",
                         lockedWhileSwitching: false)
        ]
    }

    /// iPhone Duo inner display: reflow the stacked rows into two columns
    /// instead of stretching them (HIG, Designing for iPhone Duo). Accessibility
    /// text sizes keep one column so titles are not truncated.
    private var usesLibraryLinkGrid: Bool {
        LumaDashboardLayout.isExpandedPhoneCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
            && !dynamicTypeSize.isAccessibilitySize
    }

    @ViewBuilder
    private var libraryLinks: some View {
        let entries = libraryEntries
        if usesLibraryLinkGrid {
            // Row-major order keeps reading and VoiceOver order equal to the list.
            LazyVGrid(columns: [GridItem(.flexible(), spacing: LumaSpacing.l),
                                GridItem(.flexible())],
                      spacing: LumaSpacing.m) {
                ForEach(entries) { entry in
                    libraryLink(to: entry.destination, title: entry.title, symbol: entry.symbol,
                                lockedWhileSwitching: entry.lockedWhileSwitching)
                        .padding(.horizontal, LumaSpacing.l)
                        .background(.fill.tertiary, in: .capsule)
                }
            }
        } else {
            VStack(spacing: 0) {
                ForEach(entries) { entry in
                    VStack(spacing: 0) {
                        if entry.id != entries.first?.id {
                            Divider().padding(.leading, 40)
                        }
                        libraryLink(to: entry.destination, title: entry.title, symbol: entry.symbol,
                                    lockedWhileSwitching: entry.lockedWhileSwitching)
                    }
                }
            }
        }
    }

    private func libraryLink(
        to destination: HomeDestination,
        title: String,
        symbol: String,
        lockedWhileSwitching: Bool = true
    ) -> some View {
        NavigationLink(value: destination) {
            LibraryLinkLabel(title: title, symbol: symbol)
        }
        .buttonStyle(.plain)
        .disabled(lockedWhileSwitching && isSwitchingLibrary)
    }

    // MARK: - Recently section (online = Recently Added, offline = Recently Downloaded)

    @ViewBuilder
    private var recentShelf: some View {
        if isOnline {
            recentlyAddedShelf
        } else {
            recentlyDownloadedShelf
        }
    }

    @ViewBuilder
    private var recentlyAddedShelf: some View {
        if let model = homeModel, model.isLoading || !model.recentAlbums.isEmpty {
            VStack(alignment: .leading, spacing: LumaSpacing.s) {
                Text("Recently Added")
                    .font(.lumaSectionTitle)
                if model.isLoading && model.recentAlbums.isEmpty {
                    EmptyView()
                } else {
                    LazyVGrid(columns: recentGrid, spacing: LumaSpacing.m) {
                        ForEach(model.recentAlbums) { album in
                            AlbumNavigationLink(album: album, namespace: recentAlbumsZoom) { sourceID, namespace in
                                RecentAlbumTile(album: album, sourceID: sourceID, zoomNamespace: namespace)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .lumaContentReveal(isReady: !model.recentAlbums.isEmpty)
        }
    }

    private var recentlyDownloadedShelf: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            Text("Recently Downloaded")
                .font(.lumaSectionTitle)
            let downloads = recentDownloads
            if downloads.isEmpty {
                EmptyStateView(
                    systemImage: "arrow.down.circle",
                    title: "No downloads yet",
                    subtitle: "Albums and playlists you download will appear here"
                )
            } else {
                LazyVGrid(columns: recentGrid, spacing: LumaSpacing.m) {
                    ForEach(downloads) { download in
                        HomeDownloadedItemCard(
                            download: download,
                            destination: Self.destination(for: download),
                            zoomNamespace: downloadsZoomNamespace
                        )
                    }
                }
            }
        }
    }

    private static func destination(for download: RecentDownload) -> HomeDestination {
        switch download.kind {
        case .album:
            .albumById(id: download.contentID, name: download.name, subtitle: download.byline, coverArtId: download.coverArtId)
        case .playlist:
            .playlistById(id: download.contentID, name: download.name, coverArtId: download.coverArtId)
        }
    }
}
