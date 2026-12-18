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
    // Opaque subview boundaries keep each modifier chain independently
    // type-checkable without changing the mounted navigation hierarchy.
    private var playerAccessoryTabs: some View {
        Group {
            if #available(iOS 26.1, *) {
                minimizingTabs
                    .tabViewBottomAccessory(isEnabled: !showsSidebarLibrarySections) {
                        miniPlayerAccessory(usesSystemAccessory: true)
                    }
            } else if #available(iOS 26.0, *) {
                minimizingTabs
                    .tabViewBottomAccessory {
                        if !showsSidebarLibrarySections {
                            miniPlayerAccessory(usesSystemAccessory: true)
                        }
                    }
            } else {
                tabHierarchy
            }
        }
        .background {
            if #available(iOS 26.0, *), showsSidebarLibrarySections {
                IPadTabContentGuide(sidebarInsets: sidebarInsets)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { insetMiniPlayer }
    }

    /// Search activation and scroll-to-minimize shared by both iOS 26 accessory variants.
    @available(iOS 26.0, *)
    private var minimizingTabs: some View {
        tabHierarchy
            .tabViewSearchActivation(.automatic)
            .tabBarMinimizeBehavior(.onScrollDown)
    }

    /// The mini player as an inset on iPad, aligned to the content column.
    @ViewBuilder
    private var insetMiniPlayer: some View {
        if showsSidebarLibrarySections {
            miniPlayerAccessory(usesSystemAccessory: false)
                .padding(EdgeInsets(top: 0, leading: LumaSpacing.l, bottom: LumaSpacing.s, trailing: LumaSpacing.l))
                .modifier(IPadPlayerAlignment(sidebarInsets: sidebarInsets))
        }
    }

    var playerPresentedTabs: some View {
        playerAccessoryTabs
        .onReceive(notifications(named: .lumaOpenFullPlayer)) { _ in
            presentFullPlayer(lyrics: false, queue: false)
        }
        .onReceive(notifications(named: .lumaOpenFullPlayerLyrics)) { _ in
            presentFullPlayer(lyrics: true, queue: false,
                              mode: SiriPlayerRequestStore.consumeLyrics() ?? .lyrics)
        }
        .onAppear {
            guard let mode = SiriPlayerRequestStore.consumeLyrics() else { return }
            presentFullPlayer(lyrics: true, queue: false, mode: mode)
        }
        .lumaFullScreenCover(isPresented: $showingFullPlayer, onDismiss: fullPlayerDidDismiss) {
            FullPlayerView(openWithLyrics: openPlayerWithLyrics, openWithQueue: openPlayerWithQueue,
                           openWithLyricsMode: openPlayerLyricsMode)
                .environment(\.playbackVisualsPresented, showingFullPlayer)
                .presentationBackground(.black)
                .lumaZoomTransition(sourceID: playerZoomSourceID, in: fullPlayerNamespace)
        }
        .onChange(of: showingFullPlayer) { _, presented in
            if presented {
                NotificationCenter.default.post(name: .lumaFullPlayerPresentationChanged,
                    object: nil, userInfo: ["isPresented": true])
            }
        }
        .modifier(TabBarChromeAppearance())
    }

    /// Where a sidebar-only selection lands once the iPad sidebar goes away; `nil` keeps the selection.
    func compactFallbackTab(for tab: AppTab) -> AppTab? {
        switch tab {
        case .recentlyAdded, .artists, .albums, .songs, .playlists, .playlistHub, .downloads, .pin: .library
        case .playlist, .favorites: .home
        default: nil
        }
    }

    private var sheetPresentedTabs: some View {
        @Bindable var presentation = accountPresentation
        return sidebarObservedTabs
        .environment(accountPresentation)
        .sheet(item: $presentation.destination) { destination in
            AccountSheetContent(destination: destination, container: container)
        }
        .sheet(isPresented: $showSidebarEditor) {
            SidebarPinsEditor()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: $isCreatingPlaylist) {
            CreatePlaylistSheet { _ in refreshSidebarPlaylists() }
        }
    }

    var navigationObservedTabs: some View {
        sheetPresentedTabs
        .onReceive(notifications(named: .lumaNavigateToArtist)) { note in
            handleNavigateToArtist(note)
        }
        .onReceive(notifications(named: .lumaNavigateToAlbum)) { note in
            handleNavigateToAlbum(note)
        }
        .onReceive(notifications(named: .lumaNavigateToPlaylist)) { note in
            handleNavigateToPlaylist(note)
        }
        .onReceive(notifications(named: .lumaSearchInApp)) { _ in
            selectedTab = .search
        }
        .onReceive(notifications(named: .lumaSelectMainSection)) { note in
            guard let raw = note.userInfo?[LumaMainSection.notificationKey] as? String,
                  let section = LumaMainSection(rawValue: raw) else { return }
            showingFullPlayer = false
            selectedTab = switch section {
            case .home: .home
            case .discover: .discover
            case .radio: .radio
            case .library: showsSidebarLibrarySections ? .recentlyAdded : .library
            case .search: .search
            }
        }
        .task {
            // Rebuild indicator: one line per `MainTabView` instance. A new id here (without a
            // relaunch) means the whole tab hierarchy — every stack and pushed page — was rebuilt,
            // which is what leaves a pushed page's back gesture dead.
            Logger.ui.debug("[TABS] MainTabView instance=\(tabsInstanceID, privacy: .public) appeared")
            if #available(iOS 27.0, *), UserDefaults.standard.string(forKey: "luma.siri.pendingSearchQuery") != nil {
                selectedTab = .search
            }
        }
        .task(id: "\(activeAccountID?.uuidString ?? "-"):\(showsSidebarLibrarySections):\(librarySyncStatus == nil)") {
            // The sidebar lists server playlists directly. Home normally warms
            // this feed, but a launch straight into Search or a deep link must
            // populate the sidebar too; the feed coalesces concurrent loads.
            // iPad-only: the iPhone tab bar has no playlist rows.
            guard showsSidebarLibrarySections, librarySyncStatus == nil, activeAccountID != nil, let container else { return }
            await container.homeDiscoveryFeed.load()
        }
        .background {
            if #unavailable(iOS 26.0) {
                SearchTabReselectObserver(isSearchSelected: selectedTab == .search && searchPath.isEmpty) {
                    NotificationCenter.default.post(Notification(name: .lumaFocusSearch))
                }
                .frame(width: .zero, height: .zero)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    func refreshSidebarPlaylists() {
        guard showsSidebarLibrarySections, let feed = container?.homeDiscoveryFeed else { return }
        Task { await feed.load(forceRefresh: true) }
    }

    func miniPlayerAccessory(usesSystemAccessory: Bool) -> some View {
        MiniPlayerAccessoryView(showingFullPlayer: $showingFullPlayer,
            onOpenLyrics: { presentFullPlayer(lyrics: true, queue: false) },
            onOpenQueue: { presentFullPlayer(lyrics: false, queue: true) },
            usesSystemAccessory: usesSystemAccessory)
            .environment(\.marqueePaused, showingFullPlayer)
            // The tab accessory stays mounted behind the full player on iOS 26. Without
            // this, its now-playing bars keep an audio-analysis listener alive for an
            // invisible surface, so the FFT/pulse work runs while the player is open.
            .environment(\.playbackVisualsPresented, !showingFullPlayer)
            .lumaMatchedTransitionSource(id: playerZoomSourceID, in: fullPlayerNamespace)
    }

    private func presentFullPlayer(lyrics: Bool, queue: Bool, mode: LumaLyricsViewMode = .lyrics) {
        if lyrics, container?.playerState.currentTrack == nil { return }
        openPlayerWithLyrics = lyrics
        openPlayerWithQueue = queue
        openPlayerLyricsMode = mode
        showingFullPlayer = true
    }

    private func resetFullPlayerLaunchFlags() {
        openPlayerWithLyrics = false
        openPlayerWithQueue = false
        openPlayerLyricsMode = .lyrics
    }

    private func fullPlayerDidDismiss() {
        NotificationCenter.default.post(name: .lumaFullPlayerPresentationChanged,
            object: nil, userInfo: ["isPresented": false])
        resetFullPlayerLaunchFlags()
        guard let request = pendingNavigation else { return }
        pendingNavigation = nil
        Logger.ui.debug("[NAV] pending execute tab=\(String(describing: request.tab), privacy: .public) mode=\(String(describing: request.mode), privacy: .public)")
        runNavigation(to: request.destination, tab: request.tab, mode: request.mode)
    }
}
