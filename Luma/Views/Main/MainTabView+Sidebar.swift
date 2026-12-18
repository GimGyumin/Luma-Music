// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import UIKit

extension MainTabView {
    /// Server playlists exposed as first-class sidebar rows under “All Playlists”.
    /// Only present on a regular-width iPad where the sidebar hierarchy is shown.
    var sidebarPlaylists: [Playlist] {
        guard showsSidebarLibrarySections, activeAccountID != nil, librarySyncStatus != .syncing else { return [] }
        return container?.homeDiscoveryFeed.playlists ?? []
    }

    private var sidebarPlaylistIDs: [String] {
        sidebarPlaylists.map(\.id)
    }

    /// The active account's pins, in Home's order. An empty result removes the
    /// entire Pinned group, not just its rows. Song rows play without leaving the current tab.
    var sidebarPinnedItems: [PinnedItem] {
        guard showsSidebarLibrarySections,
              let sid = activeAccountID, librarySyncStatus != .syncing else { return [] }
        return pinnedRows.filter {
            $0.serverId == sid && PinnedItemType(rawValue: $0.itemType) != nil
        }
    }

    private var sidebarPinnedIDs: [String] {
        sidebarPinnedItems.map(\.id)
    }

    var sidebarArtworkScope: SidebarArtworkStore.Scope {
        .init(serverID: container?.serverState.activeServer?.id,
              accountRevision: container?.serverState.accountRevision ?? 0,
              coverVersion: sidebarCoverVersion, displayScale: displayScale)
    }

    private var sidebarArtworkRequest: SidebarArtworkStore.Request? {
        guard showsSidebarLibrarySections else { return nil }
        let entries = sidebarPinnedItems.map { pin in
            SidebarArtworkStore.Entry(coverArtID: pin.coverArtId ?? pin.itemId,
                playlistID: pin.itemType == PinnedItemType.playlist.rawValue ? pin.itemId : nil,
                isArtist: pin.itemType == PinnedItemType.artist.rawValue)
        } + sidebarPlaylists.map {
            SidebarArtworkStore.Entry(coverArtID: $0.coverArt ?? $0.id, playlistID: $0.id)
        }
        var seen = Set<SidebarArtworkStore.Entry>()
        return .init(scope: sidebarArtworkScope, entries: entries.filter { seen.insert($0).inserted },
                     networkRevision: container?.serverState.artworkNetworkRevision ?? 0)
    }

    func playPinnedSong(_ pin: PinnedItem) {
        guard let appContainer = container,
              let identity = try? appContainer.serverState.requestIdentity(for: pin.serverId) else { return }
        let songID = pin.itemId
        let title = LocalizedTitles.shared.item(pin.itemId, pin.displayName)
        let artist = pin.displaySubtitle
        let coverArtID = pin.coverArtId
        Task {
            let downloaded = await appContainer.downloadService.isDownloaded(songId: songID, serverId: identity.serverID)
            guard !Task.isCancelled, appContainer.serverState.requestIsCurrent(identity) else { return }
            do {
                let song = DisplayableSong(id: songID, title: title,
                    artist: artist.isEmpty ? nil : artist, isDownloaded: downloaded, coverArtId: coverArtID)
                try await appContainer.playerService.play(tracks: [song], startIndex: 0)
            } catch is CancellationError {
                return
            } catch {
                guard appContainer.serverState.requestIsCurrent(identity) else { return }
                appContainer.toastService.showError(String(localized: "Unable to load tracks.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                Logger.player.error("[PLAYBACK] sidebar pinned song failed: \(error.logSummary, privacy: .public)")
            }
        }
    }

    func playlistPathBinding(_ id: String) -> Binding<NavigationPath> {
        Binding(
            get: { playlistPaths[id] ?? NavigationPath() },
            set: { playlistPaths[id] = $0 }
        )
    }

    func pinPathBinding(_ id: String) -> Binding<NavigationPath> {
        Binding(
            get: { pinPaths[id] ?? NavigationPath() },
            set: { pinPaths[id] = $0 }
        )
    }

    /// Text label is the HIG exception for Edit; the toolbar supplies the
    /// glass, hit target, and label colour.
    var sidebarEditButton: some View {
        Button("Edit") { showSidebarEditor = true }
    }

    /// Mount on first selection and preserve the root thereafter, including scroll/task state.
    @ViewBuilder
    func lazySidebarRoot<Content: View>(
        when tab: AppTab,
        title: LocalizedStringKey = "Library",
        serverBacked: Bool = true,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if selectedTab == tab || mountedTabs.contains(tab) {
            if activeAccountID == nil {
                accountAccess.navigationTitle(title)
            } else if serverBacked, tab != .radio, librarySyncStatus == .syncing {
                LibraryAccountLoadingView(status: .syncing, onRetry: retryLibrarySync)
                    .navigationTitle(title)
            } else if serverBacked {
                content().lumaServerReachability(showsDeviceOffline: false)
                    .safeAreaInset(edge: .top) {
                        if tab != .radio, selectedTab == tab, librarySyncStatus == .failed {
                            LibraryAccountSyncCard(status: .failed, onRetry: retryLibrarySync)
                                .padding(.horizontal, LumaSpacing.l)
                        }
                    }
                    .id(activeAccountID)
            } else {
                content().id(activeAccountID)
            }
        } else {
            Color.clear
        }
    }

    var sidebarObservedTabs: some View {
        playerPresentedTabs
        .onChange(of: selectedTab) { _, tab in mountedTabs.insert(tab) }
        .onChange(of: showsSidebarLibrarySections) { _, hasIPadTabs in
            guard !hasIPadTabs, let fallback = compactFallbackTab(for: selectedTab) else { return }
            selectedTab = fallback
        }
        .onChange(of: sidebarPlaylistIDs) { _, ids in
            if case .playlist(let id) = selectedTab, !ids.contains(id) {
                selectedTab = showsSidebarLibrarySections ? .playlists : .library
            }
        }
        .onChange(of: sidebarPinnedIDs) { _, ids in
            if case .pin(let id) = selectedTab, !ids.contains(id) {
                selectedTab = showsSidebarLibrarySections ? .recentlyAdded : .library
            }
        }
        .onReceive(notifications(named: .lumaPlaylistDeleted)) { _ in
            refreshSidebarPlaylists()
        }
        .onReceive(notifications(named: .lumaPlaylistMetadataChanged)) { note in
            guard showsSidebarLibrarySections,
                  let serverID = note.userInfo?["serverID"] as? UUID,
                  serverID == container?.serverState.activeServer?.id else { return }
            refreshSidebarPlaylists()
        }
        .task(id: sidebarArtworkRequest) {
            await sidebarArtwork.load(sidebarArtworkRequest, container: container)
        }
    }
}
