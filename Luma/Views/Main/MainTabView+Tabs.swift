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
    // MARK: - Tabs View
    /// iOS 26 places the search role apart wherever it is declared. The iOS 18
    /// iPhone tab bar follows declaration order, where Search belongs last.
    private var searchTabLeads: Bool {
        if #available(iOS 26.0, *) { return true }
        return UIDevice.current.userInterfaceIdiom == .pad
    }

    private var searchTab: some TabContent<AppTab> {
        Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
            NavigationStack(path: $searchPath) {
                accountContent(title: "Search") {
                    SearchView(path: $searchPath)
                        .environment(\.registersHomeDestinations, true)
                }
            }
            .environment(\.detailNavigationPath, $searchPath)
            .safeAreaInset(edge: .bottom, spacing: 0) { legacyTabMiniPlayer(for: .search) }
            .environment(\.playbackVisualsPresented, tabVisualsPresented(.search))
            .onChange(of: searchPath.count) { old, new in logPathChange(.search, from: old, to: new) }
        }
    }

    @ViewBuilder
    var tabHierarchy: some View {
        TabView(selection: tabSelection) {
            // Search first so the sidebar lists it at the top (Apple Music).
            if searchTabLeads { searchTab }

            Tab(value: AppTab.home) {
                NavigationStack(path: $homePath) {
                    accountContent(title: "Home") {
                        if let librarySyncStatus {
                            LibraryAccountLoadingView(status: librarySyncStatus, onRetry: retryLibrarySync)
                                .navigationTitle(Text("Home"))
                        } else {
                            DashboardHomeView(isHeaderScrolled: $isHomeHeaderScrolled)
                        }
                    }
                        // One profile button for every state of Home, so it is there
                        // from the first frame and is not reinserted when sync ends.
                        .modifier(AccountProfileToolbarModifier(
                            isVisible: !isHomeHeaderScrolled || librarySyncStatus != nil || activeAccountID == nil))
                        // Destination registration must survive cellular/reachability changes.
                        .navigationDestination(for: HomeDestination.self, destination: homeDestinationView)
                }
                .environment(\.detailNavigationPath, $homePath)
                .safeAreaInset(edge: .bottom, spacing: 0) { legacyTabMiniPlayer(for: .home) }
                .environment(\.playbackVisualsPresented, tabVisualsPresented(.home))
                .onChange(of: homePath.count) { old, new in logPathChange(.home, from: old, to: new) }
            } label: {
                Label { Text("Home") } icon: { homeTabIcon }
            }

            Tab(discoverTabTitle, systemImage: discoverTabSymbol, value: AppTab.discover) {
                NavigationStack(path: $discoverPath) {
                    accountContent(title: LocalizedStringKey(discoverTabTitle)) { DiscoverView() }
                        // Destination registration must survive cellular/reachability changes.
                        .navigationDestination(for: HomeDestination.self, destination: homeDestinationView)
                }
                .environment(\.detailNavigationPath, $discoverPath)
                .safeAreaInset(edge: .bottom, spacing: 0) { legacyTabMiniPlayer(for: .discover) }
                .environment(\.playbackVisualsPresented, tabVisualsPresented(.discover))
                .onChange(of: discoverPath.count) { old, new in logPathChange(.discover, from: old, to: new) }
            }

            Tab("Radio", systemImage: "dot.radiowaves.left.and.right", value: AppTab.radio) {
                NavigationStack(path: $radioPath) {
                    accountContent(title: "Radio") { RadioHomeView() }
                        .navigationDestination(for: HomeDestination.self, destination: homeDestinationView)
                }
                .environment(\.detailNavigationPath, $radioPath)
                .safeAreaInset(edge: .bottom, spacing: 0) { legacyTabMiniPlayer(for: .radio) }
                .environment(\.playbackVisualsPresented, tabVisualsPresented(.radio))
                .onChange(of: radioPath.count) { old, new in logPathChange(.radio, from: old, to: new) }
            }

            Tab("Library", systemImage: libraryTabSymbol, value: AppTab.library) {
                NavigationStack(path: $libraryPath) {
                    accountContent(title: "Library") { libraryTabRoot }
                                .navigationDestination(for: HomeDestination.self, destination: libraryDestinationView)
                }
                .environment(\.detailNavigationPath, $libraryPath)
                .safeAreaInset(edge: .bottom, spacing: 0) { legacyTabMiniPlayer(for: .library) }
                .environment(\.playbackVisualsPresented, tabVisualsPresented(.library))
                .onChange(of: libraryPath.count) { old, new in logPathChange(.library, from: old, to: new) }
            }
            .defaultVisibility(showsSidebarLibrarySections ? .hidden : .automatic, for: .sidebar)
            if showsSidebarLibrarySections {
                Tab("Playlists", systemImage: "square.grid.3x3", value: AppTab.playlistHub) {
                    NavigationStack(path: $playlistHubPath) {
                        lazySidebarRoot(when: .playlistHub, title: "Playlists") { PlaylistListView() }
                            .navigationDestination(for: HomeDestination.self, destination: libraryDestinationView)
                    }
                    .environment(\.detailNavigationPath, $playlistHubPath)
                    .environment(\.playbackVisualsPresented, tabVisualsPresented(.playlistHub))
                }
                .defaultVisibility(.hidden, for: .sidebar)

                TabSection(String(localized: "Library", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                    // Pinned albums/artists/playlists sit above the library rows,
                    // matching Music's sidebar. Each keeps its own navigation path.
                    if !sidebarPinnedItems.isEmpty {
                        TabSection {
                            ForEach(sidebarPinnedItems) { pin in
                                Tab(value: AppTab.pin(pin.id)) {
                                    NavigationStack(path: pinPathBinding(pin.id)) {
                                        lazySidebarRoot(when: .pin(pin.id)) {
                                            pinnedItemRootView(pin)
                                        }
                                        .navigationDestination(for: HomeDestination.self) { libraryDestinationView($0) }
                                    }
                                    .environment(\.detailNavigationPath, pinPathBinding(pin.id))
                                    .environment(\.playbackVisualsPresented, tabVisualsPresented(.pin(pin.id)))
                                    .onChange(of: pinPaths[pin.id]?.count ?? 0) { old, new in
                                        logPathChange(.pin(pin.id), from: old, to: new)
                                    }
                                } label: {
                                    PinnedSidebarLabel(pin: pin, artwork: sidebarArtwork, scope: sidebarArtworkScope)
                                }
                                .tabPlacement(.sidebarOnly)
                            }
                        } header: {
                            Label(String(localized: "Pinned", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "pin")
                        }
                        .customizationID("luma.sidebar.pinned")
                    }

                    Tab("Recently Added Items", systemImage: "clock", value: AppTab.recentlyAdded) {
                        NavigationStack(path: $recentlyAddedPath) {
                            lazySidebarRoot(when: .recentlyAdded, title: "Recently Added Items") { RecentlyAddedAlbumsView() }
                                .navigationDestination(for: HomeDestination.self) { libraryDestinationView($0) }
                        }
                        .environment(\.detailNavigationPath, $recentlyAddedPath)
                        .environment(\.playbackVisualsPresented, tabVisualsPresented(.recentlyAdded))
                        .onChange(of: recentlyAddedPath.count) { old, new in logPathChange(.recentlyAdded, from: old, to: new) }
                    }
                    .tabPlacement(.sidebarOnly)
                    Tab("Artists", systemImage: "music.mic", value: AppTab.artists) {
                        NavigationStack(path: $artistsPath) {
                            lazySidebarRoot(when: .artists, title: "Artists") { ArtistListView() }
                                .navigationDestination(for: HomeDestination.self) { libraryDestinationView($0) }
                        }
                        .environment(\.detailNavigationPath, $artistsPath)
                        .environment(\.playbackVisualsPresented, tabVisualsPresented(.artists))
                        .onChange(of: artistsPath.count) { old, new in logPathChange(.artists, from: old, to: new) }
                    }
                    .tabPlacement(.sidebarOnly)
                    Tab("Albums", systemImage: "square.stack", value: AppTab.albums) {
                        NavigationStack(path: $albumsPath) {
                            lazySidebarRoot(when: .albums, title: "Albums") { AlbumsListView() }
                                .navigationDestination(for: HomeDestination.self) { libraryDestinationView($0) }
                        }
                        .environment(\.detailNavigationPath, $albumsPath)
                        .environment(\.playbackVisualsPresented, tabVisualsPresented(.albums))
                        .onChange(of: albumsPath.count) { old, new in logPathChange(.albums, from: old, to: new) }
                    }
                    .tabPlacement(.sidebarOnly)
                    Tab("Sidebar Songs", systemImage: "music.note", value: AppTab.songs) {
                        NavigationStack(path: $songsPath) {
                            lazySidebarRoot(when: .songs, title: "Sidebar Songs") { SongsListView() }
                                .navigationDestination(for: HomeDestination.self) { libraryDestinationView($0) }
                        }
                        .environment(\.detailNavigationPath, $songsPath)
                        .environment(\.playbackVisualsPresented, tabVisualsPresented(.songs))
                        .onChange(of: songsPath.count) { old, new in logPathChange(.songs, from: old, to: new) }
                    }
                    .tabPlacement(.sidebarOnly)
                    Tab("Downloaded", systemImage: "arrow.down.circle", value: AppTab.downloads) {
                        NavigationStack(path: $downloadsPath) {
                            // Never gated: this is where offline listening lives.
                            lazySidebarRoot(when: .downloads, title: "Downloaded", serverBacked: false) { DownloadedView() }
                                .navigationDestination(for: HomeDestination.self) { libraryDestinationView($0) }
                        }
                        .environment(\.detailNavigationPath, $downloadsPath)
                        .environment(\.playbackVisualsPresented, tabVisualsPresented(.downloads))
                        .onChange(of: downloadsPath.count) { old, new in logPathChange(.downloads, from: old, to: new) }
                    }
                    .tabPlacement(.sidebarOnly)
                }
                .defaultVisibility(.hidden, for: .tabBar)

                TabSection(String(localized: "Sidebar Playlists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                    Tab("All Playlists", systemImage: "square.grid.3x3", value: AppTab.playlists) {
                        NavigationStack(path: $playlistsPath) {
                            lazySidebarRoot(when: .playlists, title: "All Playlists") { PlaylistListView() }
                                .navigationDestination(for: HomeDestination.self) { libraryDestinationView($0) }
                        }
                        .environment(\.detailNavigationPath, $playlistsPath)
                        .environment(\.playbackVisualsPresented, tabVisualsPresented(.playlists))
                        .onChange(of: playlistsPath.count) { old, new in logPathChange(.playlists, from: old, to: new) }
                    }
                    .tabPlacement(.sidebarOnly)

                    Tab(value: AppTab.favorites) {
                        NavigationStack(path: $favoritesPath) {
                            lazySidebarRoot(when: .favorites, title: "Favorite Songs") { FavoritesView() }
                                .navigationDestination(for: HomeDestination.self) { libraryDestinationView($0) }
                        }
                        .environment(\.detailNavigationPath, $favoritesPath)
                        .environment(\.playbackVisualsPresented, tabVisualsPresented(.favorites))
                    } label: {
                        Label {
                            Text("Favorite Songs")
                        } icon: {
                            Image(systemName: "star.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(LumaColors.accent)
                                .frame(width: 30, height: 30)
                                .background(LumaColors.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .labelStyle(SidebarArtworkLabelStyle())
                    }
                    .tabPlacement(.sidebarOnly)

                    // Server playlists sit directly below “All Playlists”, each with
                    // its live cover thumbnail and title. They are sidebar-only so the
                    // iPhone tab bar keeps its compact five-destination layout.
                    ForEach(sidebarPlaylists) { playlist in
                        Tab(value: AppTab.playlist(playlist.id)) {
                            NavigationStack(path: playlistPathBinding(playlist.id)) {
                                lazySidebarRoot(when: .playlist(playlist.id)) {
                                    PlaylistDetailView(playlist: playlist)
                                }
                                .navigationDestination(for: HomeDestination.self) { libraryDestinationView($0) }
                            }
                            .environment(\.detailNavigationPath, playlistPathBinding(playlist.id))
                            .environment(\.playbackVisualsPresented, tabVisualsPresented(.playlist(playlist.id)))
                            .onChange(of: playlistPaths[playlist.id]?.count ?? 0) { old, new in
                                logPathChange(.playlist(playlist.id), from: old, to: new)
                            }
                        } label: {
                            PlaylistSidebarLabel(playlist: playlist, artwork: sidebarArtwork, scope: sidebarArtworkScope)
                        }
                        .tabPlacement(.sidebarOnly)
                    }
                }
                .sectionActions {
                    Button(String(localized: "New Playlist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "plus") {
                        isCreatingPlaylist = true
                    }
                    .disabled(activeAccountID == nil || librarySyncStatus == .syncing)
                }
                .defaultVisibility(.hidden, for: .tabBar)
                .customizationID("luma.sidebar.playlists")
            }

            if !searchTabLeads { searchTab }
        }
        .tabViewStyle(.sidebarAdaptable)
        // iPadOS starts in the full sidebar (Apple Music style) instead of the
        // compact top tab bar. The system still remembers any later choice.
        .defaultAdaptableTabBarPlacement(.sidebar)
        // The system sidebar toggle stays: it remains reachable when the
        // sidebar is hidden, which a toggle inside the sidebar could not be.
        .contentToolbar(for: .tabViewSidebar) {
            ToolbarItem(placement: .topBarLeading) { sidebarEditButton }
        }
        .tabViewSidebarBottomBar {
            SidebarAccountButton(username: accountDisplayName, accountID: librarySyncAccountID,
                                 isLoadingLibrary: librarySyncStatus == .syncing) {
                guard container?.serverState.isSigningOut != true else { return }
                accountPresentation.destination = .profile(serverState: container?.serverState)
            }
            .environment(\.colorScheme, colorScheme)
        }
        // No container `.tint` here: the AccentColor asset already supplies
        // the brand accent for tab selection and prominent actions. An explicit
        // tint would also re-colour every toolbar glyph, which iOS 26 renders
        // monochrome by default (see docs/NATIVE_UI_GUIDELINES.md).
    }

    private var libraryTabSymbol: String {
        // The stacked-note symbol ships with iOS 26; iOS 18 draws nothing for it.
        if #available(iOS 26.0, *) { return "music.note.square.stack.fill" }
        return "music.note.list"
    }

    /// The tab bar uses a solid house with no chimney, which SF Symbols lacks.
    /// The iPad sidebar keeps the outline system symbol like its other rows.
    private var homeTabIcon: Image {
        if showsSidebarLibrarySections { return Image(systemName: "house") }
        return Image(.lumaHouseFill)
    }

    private var discoverTabSymbol: String {
        if showsSidebarLibrarySections { return "square.grid.2x2" }
        return "square.grid.2x2.fill"
    }

    private var discoverTabTitle: String {
        String(localized: "New Music", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    /// Before iOS 26 there is no tab bottom accessory, so the mini player sits at the
    /// bottom of the selected tab's content, just above the tab bar. An inset around the
    /// whole TabView would be laid over the tab bar and hide it.
    @ViewBuilder
    private func legacyTabMiniPlayer(for tab: AppTab) -> some View {
        if #unavailable(iOS 26.0) {
            if !showsSidebarLibrarySections, selectedTab == tab {
                miniPlayerAccessory(usesSystemAccessory: false)
            }
        }
    }
}
