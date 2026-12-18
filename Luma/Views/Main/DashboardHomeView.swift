// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic

/// Home uses the user's playlists and listening history, with one horizontal row per section.
struct DashboardHomeView: View {
    @Environment(\.appContainer) private var container
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var vm: DiscoverViewModel?
    @State private var loadedServerID: String?
    @State private var listenAgain: AlbumListenAgainRecommendation?
    @State private var featuredMixOrder: [PersonalMixKind] = Self.featuredMixKinds
    @State private var songToAddToPlaylist: DisplayableSong?
    /// Owned by the tab so its one profile button follows this page's scroll.
    /// Do not read `isScrolled` in this body; see `RootHeaderState`.
    let header: RootHeaderState
    private var isOnline: Bool { container?.serverState.canUseServer != false }
    private var usesIPadLayout: Bool { LumaDashboardLayout.usesRegularCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass) }
    private var homeHorizontalPadding: CGFloat {
        usesIPadLayout ? LumaSpacing.xxxl : LumaSpacing.l
    }

    private static let featuredMixKinds: [PersonalMixKind] = [.getUp, .heavyRotation, .essentials]

    private var newMusicMix: PersonalMix? {
        vm?.personalMixes.first { $0.kind == .newMusic && !$0.tracks.isEmpty }
    }

    /// The newest release among albums recently added by artists you play.
    private var latestRelease: AlbumID3? {
        guard let feed = container?.homeDiscoveryFeed, let vm else { return nil }
        return feed.recentAlbumsFromYourArtists(vm.mostPlayed)
            .filter { $0.id != listenAgain?.albumId }
            .max { ($0.year ?? 0) < ($1.year ?? 0) }
    }

    private var featuredMixes: [PersonalMix] {
        guard let vm, vm.personalMixesLoaded else { return [] }
        let candidates = featuredMixOrder.compactMap { kind in
            vm.personalMixes.first { $0.kind == kind && !$0.tracks.isEmpty }
        }
        return Array(candidates.prefix(usesIPadLayout && listenAgain == nil ? 2 : 1))
    }

    var body: some View {
        let feed = container?.homeDiscoveryFeed
        let genreShelves = if let vm, let feed, !vm.isInitialLoading {
            HomeDiscoveryFeed.genreShelves(from: feed.recentlyAdded + vm.mostPlayed + vm.suggestedSelection)
        } else {
            [(title: String, albums: [AlbumID3])]()
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                // Music's Home owns a large page header inside the scroll content;
                // the macOS shell hides the window toolbar for this root page.

                let featuredMixes = self.featuredMixes
                if let feed {
                    HomeFeaturedAlbumsShelf(listenAgain: listenAgain,
                        recentlyAdded: feed.recentlyAdded, featuredMixes: featuredMixes,
                        favoriteCount: feed.favoriteSongs.count, newMusic: newMusicMix,
                        latestRelease: latestRelease,
                        stationArtists: feed.stationArtists(from: feed.recentlyAdded))
                }
                if let vm {
                    albumShelf("Recently Played", albums: vm.recentlyPlayed)
                }
                if usesIPadLayout, let firstGenre = genreShelves.first {
                    albumShelf(firstGenre.title, albums: firstGenre.albums, localized: false)
                }
                if let feed {
                    HomePlaylistShelf(
                        playlists: feed.playlists,
                        mixes: (vm?.personalMixes ?? []).filter { mix in
                            mix.kind != newMusicMix?.kind && !featuredMixes.contains { $0.kind == mix.kind }
                        },
                        isLoadingMixes: vm?.personalMixesLoaded != true
                    )
                    if !feed.favoriteSongs.isEmpty {
                        favoriteSongs(feed.favoriteSongs)
                    }
                }
                if let vm {
                    if vm.isErrorState || vm.isInitialLoading {
                        EmptyView()
                    } else {
                        albumShelf("In Heavy Rotation", albums: vm.mostPlayed)
                        albumShelf("Rediscover", albums: vm.suggestedSelection)
                        if let feed {
                            albumShelf("Recently Added from Your Artists", albums: feed.recentAlbumsFromYourArtists(vm.mostPlayed))
                            albumShelf("Recently Added", albums: feed.recentlyAdded)
                            ForEach(genreShelves.dropFirst(usesIPadLayout ? 1 : 0), id: \.title) { shelf in
                                albumShelf(shelf.title, albums: shelf.albums, localized: false)
                            }
                        }
                        MoodPlaylistShelf()
                    }
                } else { EmptyView() }
            }
            .padding(.horizontal, homeHorizontalPadding)
            .padding(.top, usesIPadLayout ? LumaSpacing.l : LumaSpacing.xl)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .miniPlayerBottomMargin()
        .navigationTitle(String(localized: "Home", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        .accessibilityIdentifier("luma.home.dashboard")
        .lumaScrollingRootHeader(header, enabled: isOnline)
        .overlay {
            // Shelves that did load stay in view; only an empty Home becomes a failed page.
            if let vm, vm.isErrorState, container?.homeDiscoveryFeed.recentlyAdded.isEmpty != false {
                LoadFailureView(
                    title: String(localized: "Unable to Load", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    message: String(localized: "Check your connection and try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    error: vm.loadError.map(UserFacingError.from)) { await reload(forceRefresh: true) }
                    .background { PlatformColors.systemBackground.ignoresSafeArea() }
            }
        }
        .lumaServerReachability()
        .lumaContentWidth(.fill)
        .task(id: "\(container?.serverState.activeServer?.id.uuidString ?? ""):\(isOnline)") {
            guard let container else { return }
            guard isOnline else {
                AppBootGate.markHomeReady()
                return
            }
            let sid = container.serverState.activeServer?.id.uuidString
            if vm == nil || loadedServerID != sid {
                vm = DiscoverViewModel(libraryService: container.libraryService,
                    recommendationService: container.recommendationService,
                    personalMixService: container.personalMixService, serverId: sid)
                loadedServerID = sid
                featuredMixOrder = Self.featuredMixKinds.shuffled()
                listenAgain = nil
            }
            await loadListenAgain(container: container, serverID: sid)
            guard !Task.isCancelled else { return }
            await vm?.loadHomeDashboard(serverId: sid)
            guard !Task.isCancelled else { return }
            await container.homeDiscoveryFeed.load()
        }
        .refreshable { await reload(forceRefresh: true) }
        .onReceive(NotificationCenter.default.publisher(for: .lumaFavoritesChanged)) { _ in
            guard isOnline else { return }
            Task { await container?.homeDiscoveryFeed.load(forceRefresh: true) }
        }
        .sheet(item: $songToAddToPlaylist) { song in AddToPlaylistSheet(song: song) }
    }

    @ViewBuilder
    private func albumShelf(_ title: String, albums: [AlbumID3], localized: Bool = true) -> some View {
        if !albums.isEmpty {
            AdaptiveAlbumShelf(title: localized ? String(localized: String.LocalizationValue(title), bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale) : title,
                albums: albums, prominent: true, showsSeeAll: true)
        }
    }

    private func favoriteSongs(_ songs: [DisplayableSong]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: HomeDestination.libraryFavorites) {
                HomeShelfHeading(title: String(localized: "Your Favorite Songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), showsChevron: true)
            }.buttonStyle(.plain)
            VStack(spacing: 0) {
                ForEach(Array(songs.prefix(3).enumerated()), id: \.element.id) { index, song in
                    SongRow(song: song, index: index + 1, showCoverArt: true, isFavorite: true,
                        onAddToPlaylist: { songToAddToPlaylist = $0 }, showsEllipsisInsteadOfDuration: true,
                        onPlay: {
                            Task { try? await container?.playerService.play(tracks: songs, startIndex: index) }
                        })
                }
            }
        }
    }

    private func reload(forceRefresh: Bool) async {
        if let container {
            await loadListenAgain(container: container,
                                  serverID: container.serverState.activeServer?.id.uuidString)
        }
        await vm?.loadHomeDashboard(forceRefresh: forceRefresh, serverId: container?.serverState.activeServer?.id.uuidString)
        await container?.homeDiscoveryFeed.load(forceRefresh: forceRefresh)
        if forceRefresh { featuredMixOrder.shuffle() }
    }

    private func loadListenAgain(container: AppContainer, serverID: String?) async {
        guard let serverID else {
            listenAgain = nil
            return
        }
        let recommendation = await container.statsService
            .albumListenAgainRecommendation(serverId: serverID)
        guard !Task.isCancelled,
              container.serverState.activeServer?.id.uuidString == serverID else { return }
        listenAgain = recommendation
    }

}
