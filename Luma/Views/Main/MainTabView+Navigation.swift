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
    func logPathChange(_ tab: AppTab, from old: Int, to new: Int) {
        Logger.ui.debug("[NAV] path tab=\(String(describing: tab), privacy: .public) \(old, privacy: .public) -> \(new, privacy: .public) tabs=\(tabsInstanceID, privacy: .public)")
    }

    func notifications(named name: Notification.Name) -> NotificationCenter.Publisher {
        NotificationCenter.default.publisher(for: name)
    }

    func handleNavigateToArtist(_ note: Notification) {
        guard let id = note.userInfo?["artistId"] as? String else { return }
        let name = note.userInfo?["artistName"] as? String ?? ""
        let cover = note.userInfo?["coverArtId"] as? String
        // One token per tap. `HomeDestination` artist values are equal by content, and NavigationStack maps
        // an equal path value onto the entry that already holds it — an artist already in the path would be
        // reused (pop, not push) and the back button would point at a removed entry. Created here so it
        // stays stable for the life of the entry.
        let dest = HomeDestination.artistPush(id: id, name: name, coverArtId: cover, token: UUID())
        // Push into the tab the user is looking at (the player covers it) so Back returns to the page they
        // came from instead of dropping the whole path.
        navigateAppending(to: dest, tab: selectedTab)
    }

    func handleNavigateToAlbum(_ note: Notification) {
        guard let id = note.userInfo?["albumId"] as? String else { return }
        let name = note.userInfo?["albumName"] as? String ?? ""
        let cover = note.userInfo?["coverArtId"] as? String
        Logger.ui.debug("[NAV] notification album id=\(id, privacy: .public) tab=\(String(describing: self.selectedTab), privacy: .public) player=\(self.showingFullPlayer, privacy: .public)")
        if note.userInfo?["fromCurrentTab"] as? Bool == true {
            let destination = HomeDestination.albumPush(id: id, name: name, coverArtId: cover, token: UUID())
            navigateAppending(to: destination, tab: selectedTab)
            return
        }
        let dest = HomeDestination.albumById(id: id, name: name, subtitle: "", coverArtId: cover)
        navigateReplacingPath(to: dest, tab: .home)
    }

    func handleNavigateToPlaylist(_ note: Notification) {
        guard let id = note.userInfo?["playlistId"] as? String else { return }
        let name = note.userInfo?["name"] as? String ?? ""
        let cover = note.userInfo?["coverArtId"] as? String
        let dest = HomeDestination.playlistById(id: id, name: name, coverArtId: cover)
        // The Library hub tab is hidden in the iPad sidebar; use All Playlists
        // as the visible destination for Siri/Spotlight playlist links.
        let targetTab: AppTab = showsSidebarLibrarySections ? .playlists : .library
        navigateReplacingPath(to: dest, tab: targetTab)
    }

    /// Dismiss the player first, then navigate from its real completion callback. A fixed
    /// delay races the full-screen dismissal animation and can leave the destination under
    /// a stale black presentation layer.
    private func navigateReplacingPath(to destination: HomeDestination, tab: AppTab) {
        requestNavigation(to: destination, tab: tab, mode: .replace)
    }

    /// Pushes the destination onto the tab the user is in, after any presentation has fully gone.
    private func navigateAppending(to destination: HomeDestination, tab: AppTab) {
        requestNavigation(to: destination, tab: tab, mode: .append)
    }

    /// Signed-in only. With the full player up, the request is parked until the player's dismissal completes.
    private func requestNavigation(to destination: HomeDestination, tab: AppTab, mode: NavigationMode) {
        guard activeAccountID != nil else { return }
        let verb = switch mode {
        case .replace: "replace"
        case .append: "append"
        }
        Logger.ui.debug("[NAV] \(verb, privacy: .public) request tab=\(String(describing: tab), privacy: .public) player=\(self.showingFullPlayer, privacy: .public)")
        guard showingFullPlayer else {
            runNavigation(to: destination, tab: tab, mode: mode)
            return
        }
        pendingNavigation = (destination, tab, mode)
        showingFullPlayer = false
    }

    func runNavigation(to destination: HomeDestination, tab: AppTab, mode: NavigationMode) {
        switch mode {
        case .replace: performNavigation(to: destination, tab: tab)
        case .append: appendDestination(destination, to: tab)
        }
    }

    private func performNavigation(to destination: HomeDestination, tab: AppTab) {
        selectedTab = tab
        applyingAfterPresentationsSettle {
            // Give TabView one update cycle to mount the selected NavigationStack.
            await Task.yield()
            var path = NavigationPath()
            path.append(destination)
            replacePath(path, in: tab)
        }
    }

    private func appendDestination(_ destination: HomeDestination, to tab: AppTab) {
        applyingAfterPresentationsSettle {
            await Task.yield()
            appendPath(destination, in: tab)
        }
    }

    /// A zoom-dismissed cover (and any closing sheet) keeps its presentation layer on top for a runloop or
    /// two after `onDismiss`, and the tab's stack only mounts on the following update cycle. Mutating a
    /// NavigationPath in that window leaves the pushed page under that stale layer: it renders blank (or
    /// black) and taps on the back button never reach it. Wait until UIKit reports no presented controller,
    /// then apply the change on the next main-queue pass. Bounded so a stuck presentation cannot block
    /// navigation forever.
    private func applyingAfterPresentationsSettle(_ change: @escaping @MainActor () async -> Void) {
        Task { @MainActor in
            var pollsLeft = 40
            while pollsLeft > 0, Self.hasPresentedViewController() {
                pollsLeft -= 1
                try? await Task.sleep(for: .milliseconds(16))
            }
            await Task.yield()
            await change()
        }
    }

    private func replacePath(_ path: NavigationPath, in tab: AppTab) {
        Logger.ui.debug("[NAV] replace requested tab=\(String(describing: tab), privacy: .public) count=\(path.count, privacy: .public)")
        switch tab {
        case .home: homePath = path
        case .library: libraryPath = path
        case .discover: discoverPath = path
        case .search: searchPath = path
        case .recentlyAdded: recentlyAddedPath = path
        case .artists: artistsPath = path
        case .albums: albumsPath = path
        case .songs: songsPath = path
        case .playlists: playlistsPath = path
        case .playlistHub: playlistHubPath = path
        case .downloads: downloadsPath = path
        case .favorites: favoritesPath = path
        case .radio: radioPath = path
        case .playlist(let id): playlistPaths[id] = path
        case .pin(let id): pinPaths[id] = path
        }
    }

    private func appendPath(_ destination: HomeDestination, in tab: AppTab) {
        Logger.ui.debug("[NAV] append requested tab=\(String(describing: tab), privacy: .public)")
        switch tab {
        case .home: homePath.append(destination)
        case .library: libraryPath.append(destination)
        case .discover: discoverPath.append(destination)
        case .search: searchPath.append(destination)
        case .recentlyAdded: recentlyAddedPath.append(destination)
        case .artists: artistsPath.append(destination)
        case .albums: albumsPath.append(destination)
        case .songs: songsPath.append(destination)
        case .playlists: playlistsPath.append(destination)
        case .playlistHub: playlistHubPath.append(destination)
        case .downloads: downloadsPath.append(destination)
        case .favorites: favoritesPath.append(destination)
        case .radio: radioPath.append(destination)
        case .playlist(let id):
            var path = playlistPaths[id] ?? NavigationPath()
            path.append(destination)
            playlistPaths[id] = path
        case .pin(let id):
            var path = pinPaths[id] ?? NavigationPath()
            path.append(destination)
            pinPaths[id] = path
        }
    }

    /// True while any view controller sits above the key window's root (the full player's cover, a sheet, an
    /// alert…). The path change must wait for it to go.
    private static func hasPresentedViewController() -> Bool {
        let activeScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard let root = activeScene?.windows.first(where: \.isKeyWindow)?.rootViewController else { return false }
        // Anything presented from the root means the chain is not empty.
        return root.presentedViewController != nil
    }
}
