// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import UIKit

struct MainTabView: View {
    @Environment(\.appContainer) var container
    @AppStorage("onboardingComplete") private var hasFinishedOnboarding = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.displayScale) var displayScale
    /// Read here and handed to the sidebar bottom bar, whose separate host keeps the
    /// appearance it launched with and would leave the account name black in Dark Mode.
    @Environment(\.colorScheme) var colorScheme
    @AppStorage("coverArtUploadVersion") var sidebarCoverVersion = 0
    @State var homeHeader = RootHeaderState()
    @State var sidebarArtwork = SidebarArtworkStore()
    @State var sidebarInsets = IPadSidebarInsets()
    @State var accountPresentation = AccountSheetPresentation()
    @State var searchPath = NavigationPath()
    @State var homePath = NavigationPath()
    @State var libraryPath = NavigationPath()
    @State var discoverPath = NavigationPath()
    @State var recentlyAddedPath = NavigationPath()
    @State var artistsPath = NavigationPath()
    @State var albumsPath = NavigationPath()
    @State var playlistsPath = NavigationPath()
    @State var playlistHubPath = NavigationPath()
    @State var playlistPaths: [String: NavigationPath] = [:]
    @State var songsPath = NavigationPath()
    @State var favoritesPath = NavigationPath()
    @State var radioPath = NavigationPath()
    @State var pinPaths: [String: NavigationPath] = [:]
    @State var downloadsPath = NavigationPath()
    @Query(sort: \PinnedItem.sortOrder) var pinnedRows: [PinnedItem]
    @State var selectedTab = AppTab.home
    @State var mountedTabs: Set<AppTab> = [.home]
    @State var showingFullPlayer = false
    @State private var syncedLibraryAccount: UUID?
    @State private var failedLibraryAccount: UUID?
    @State private var librarySyncRetry = 0
    @State var openPlayerWithLyrics = false
    @State var openPlayerWithQueue = false
    @State var openPlayerLyricsMode: LumaLyricsViewMode = .lyrics
    @State var isCreatingPlaylist = false
    @State var showSidebarEditor = false
    /// Path change requested from the full player / a notification, applied after the player's cover is
    /// completely gone. `mode` decides whether the tab's existing stack is preserved.
    @State var pendingNavigation: (destination: HomeDestination, tab: AppTab, mode: NavigationMode)?
    @Namespace var fullPlayerNamespace
    let playerZoomSourceID = "full-player"
    /// Identity of this `tabHierarchy`, so a device log can tell a re-render from a rebuild.
    @State var tabsInstanceID = UUID()

    init(initialAccountID: UUID? = nil) {
        _syncedLibraryAccount = State(initialValue: initialAccountID)
    }

    var showsSidebarLibrarySections: Bool {
        // Large iPhones can become regular-width in landscape. Keep their tab
        // destinations mounted while rotating instead of swapping in iPad tabs.
        horizontalSizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad
    }

    enum AppTab: Hashable {
        case home, discover, library, search
        case recentlyAdded, artists, albums, songs, playlists, playlistHub, downloads, favorites, radio
        /// A server playlist opened from its own sidebar row. The string is the
        /// playlist id, so each row keeps an independent navigation path.
        case playlist(String)
        /// A pinned album, artist, or playlist promoted into the Library sidebar.
        case pin(String)
    }

    /// Whether a deferred navigation replaces the tab's stack or pushes onto it.
    enum NavigationMode {
        /// Show the destination as the only entry (deep-link semantics).
        case replace
        /// Push the destination on top of what the user was looking at, so Back returns there.
        case append
    }

    /// Preserve mounted tab state. User re-taps are handled by SearchTabReselectObserver.
    var tabSelection: Binding<AppTab> {
        Binding(
            get: { selectedTab },
            set: { requested in
                // Song pins play in place; selecting them would open an empty tab.
                if case .pin(let id) = requested,
                   let pin = sidebarPinnedItems.first(where: { $0.id == id }),
                   PinnedItemType(rawValue: pin.itemType) == .song {
                    playPinnedSong(pin)
                    return
                }
                guard requested != selectedTab else { return }
                mountedTabs.insert(requested)
                selectedTab = requested
            }
        )
    }

    var accountDisplayName: String {
        let username = activeAccountID == nil ? "" : container?.serverState.activeServer?.username.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return username.isEmpty
            ? String(localized: "Account", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            : username
    }

    var activeAccountID: UUID? {
        container?.serverState.authenticatedAccountID
    }

    var librarySyncStatus: LibraryAccountSyncCard.Status? {
        guard let accountID = librarySyncAccountID, accountID != syncedLibraryAccount else { return nil }
        return failedLibraryAccount == accountID ? .failed : .syncing
    }

    var librarySyncAccountID: UUID? {
        guard hasFinishedOnboarding else { return nil }
        guard accountPresentation.destination != .signIn else { return nil }
        return activeAccountID
    }

    var accountAccess: some View {
        AccountAccessView(isSigningOut: container?.serverState.isSigningOut == true) {
            accountPresentation.destination = .signIn
        }
    }

    @ViewBuilder
    func accountContent<Content: View>(title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        if let activeAccountID {
            content().id(activeAccountID)
        } else {
            accountAccess.navigationTitle(title)
        }
    }

    func tabVisualsPresented(_ tab: AppTab) -> Bool {
        let uncovered = selectedTab == tab && !showingFullPlayer && !isCreatingPlaylist
        return uncovered && accountPresentation.destination == nil
    }

    var body: some View {
        Group {
            navigationObservedTabs
                .modifier(LocalizedTitlePreparation())
        }
        .task(id: LibrarySyncRequest(accountID: librarySyncAccountID, retry: librarySyncRetry)) {
            guard let container, let activeAccountID = librarySyncAccountID, activeAccountID != syncedLibraryAccount else { return }
            let ready = await container.libraryIndexService.ensureIndexedAndWait(using: container.libraryService)
            guard !Task.isCancelled, self.librarySyncAccountID == activeAccountID else { return }
            if ready { syncedLibraryAccount = activeAccountID } else { failedLibraryAccount = activeAccountID }
        }
        .onChange(of: activeAccountID) { _, _ in resetAccountNavigation() }
    }

    private struct LibrarySyncRequest: Equatable {
        let accountID: UUID?
        let retry: Int
    }

    func retryLibrarySync() {
        guard let container, let accountID = librarySyncAccountID, failedLibraryAccount == accountID else { return }
        failedLibraryAccount = nil
        container.libraryIndexService.rebuild(using: container.libraryService)
        librarySyncRetry += 1
    }

    private func resetAccountNavigation() {
        failedLibraryAccount = nil
        homePath = NavigationPath()
        discoverPath = NavigationPath()
        searchPath = NavigationPath()
        libraryPath = NavigationPath()
        recentlyAddedPath = NavigationPath()
        artistsPath = NavigationPath()
        albumsPath = NavigationPath()
        playlistsPath = NavigationPath()
        playlistHubPath = NavigationPath()
        songsPath = NavigationPath()
        favoritesPath = NavigationPath()
        radioPath = NavigationPath()
        downloadsPath = NavigationPath()
        pinPaths.removeAll()
        playlistPaths.removeAll()
        pendingNavigation = nil
        showingFullPlayer = false
        isCreatingPlaylist = false
        showSidebarEditor = false
    }
}
