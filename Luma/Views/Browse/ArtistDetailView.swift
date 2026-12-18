// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import AppIntents
import OSLog
import UIKit

struct ArtistDetailView: View {
    let artist: ArtistID3

    @Environment(\.appContainer) var container
    @State var artistModel: ArtistDetailViewModel?
    @State var presentedExternalArtist: SimilarArtistRecommendation?
    @State var similarArtistsVisible = false

    private var artworkNetworkRevision: UInt64 { container?.serverState.artworkNetworkRevision ?? 0 }
    @Query private var favoriteRecordsForArtist: [FavoriteRecord]
    @AppStorage("coverArtUploadVersion") var coverVersion = 0
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var portrait: ArtistPortraitTreatment?
    @State var sharpPortrait: PlatformImage?
    @State var portraitCoverID: String?
    @State var portraitPlaceholderColor: Color?
    @State var collapsed = false
    @State private var didRevealContent = false
    @State private var portraitWaitExpired = false
    static let portraitCache: NSCache<NSString, ArtistPortraitTreatment> = {
        let cache = NSCache<NSString, ArtistPortraitTreatment>()
        cache.countLimit = 24
        return cache
    }()
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.colorSchemeContrast) var colorSchemeContrast
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) var preferredTypeSize
    @Environment(\.displayScale) var displayScale
    @State var loadedApplePortrait: ApplePortrait?
    @State var firstVideoColor: (selection: MotionArtworkSelection, color: AlbumThemeRGB)?
    @State var catalogSheet: CatalogSheet?
    @State var creditsSong: DisplayableSong?
    @State private var resolvedArtistLibrary: ArtistLibraryResult?
    @ScaledMetric(relativeTo: .largeTitle) var artistTitleSize = 34
    enum CatalogSheet: String, Identifiable {
        case topSongs, featuring
        var id: Self { self }
    }
    let heroHeight: CGFloat = 490
    @State var showBiographySheet = false
    @State var isPinLimitAlertPresented = false
    /// Identity of this page instance: a repeated `[ARTIST-PAGE] task start` with a new id means the
    /// page was destroyed and re-created while it was on top (the back-gesture regression signature).
    @State private var pageInstanceID = UUID()
    @Namespace var releaseZoomNamespace
    @State var similarArtistRouteToken = UUID()

    init(artist: ArtistID3) {
        self.artist = artist
        let itemId = artist.id
        let type = FavoriteType.artist.rawValue
        _favoriteRecordsForArtist = Query(filter: #Predicate<FavoriteRecord> {
            $0.itemId == itemId && $0.itemType == type
        })
    }

    init(artistId: String, artistName: String, coverArtId: String?) {
        self.init(artist: ArtistID3(id: artistId, name: artistName, coverArt: coverArtId))
    }

    var isArtistFavorite: Bool {
        guard let serverId = container?.serverState.activeServer?.id else { return false }
        return favoriteRecordsForArtist.contains { $0.serverId == serverId }
    }
    var isOnline: Bool { container?.serverState.isOnline == true }
    // iPad and the iPhone Duo inner display.
    var usesWideIPadProfile: Bool {
        LumaDashboardLayout.usesRegularCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }
    var shelfInset: CGFloat { usesWideIPadProfile ? 0 : LumaSpacing.l }

    private var loadFailed: Bool { artistModel?.error != nil && artistModel?.artist == nil }

    /// The artist payload and its photo (or the bounded wait for it).
    private var isContentReady: Bool {
        artistModel?.artist != nil
            && (visiblePortrait != nil || artistMotionSelection != nil || portraitWaitExpired)
    }

    var body: some View {
        let usesWideIPadProfile = self.usesWideIPadProfile
        Group {
            if let model = artistModel {
                if let error = model.error, model.artist == nil {
                    LoadFailureView(
                        title: String(localized: "Unable to Load Artist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                        error: error) { await model.load() }
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            if usesWideIPadProfile {
                                wideProfileHeader(model: model)
                            } else {
                                compactHero(model: model)
                            }
                            LazyVStack(alignment: .leading, spacing: usesWideIPadProfile ? LumaSpacing.xxxl : LumaSpacing.xl) {
                                if usesWideIPadProfile {
                                    wideProfileHighlights(model: model)
                                        .padding(.horizontal, ArtistIPadLayout.pageInset)
                                    iPadCatalogShelves
                                } else {
                                    if let item = applePortrait?.latestRelease, let album = localAlbum(for: item) {
                                        catalogLatestRelease(item, album: album)
                                    } else if let featured = newestRelease(model) {
                                        featuredReleaseCard(featured)
                                    }
                                    if hasTopSongs(model) {
                                        popularTracksSection(model: model)
                                            .transition(.opacity)
                                    }
                                    catalogShelf(.essentials)
                                    albumsSections
                                }
                                if !featuringSongs.isEmpty {
                                    featuringSection
                                        .padding(.horizontal, usesWideIPadProfile ? ArtistIPadLayout.pageInset : 0)
                                }
                                if model.artist != nil, model.artist?.album?.isEmpty != false, !hasTopSongs(model), featuringSongs.isEmpty {
                                    EmptyStateView(
                                        systemImage: "square.stack",
                                        title: String(localized: "No Albums", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                                        subtitle: String(localized: "This artist has no albums in the library.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                                    )
                                }
                                if model.isLoadingSimilarArtists || !model.similarArtists.isEmpty {
                                    relatedArtistsShelf(model: model)
                                        .padding(.horizontal, usesWideIPadProfile ? ArtistIPadLayout.pageInset : 0)
                                }
                            }
                            .padding(.vertical, LumaSpacing.l)
                            .frame(maxWidth: .infinity, alignment: usesWideIPadProfile ? .leading : .center)
                            .environment(\.colorScheme, usesWideIPadProfile ? colorScheme : atmosphere.preferredColorScheme ?? colorScheme)
                        }
                    }
                    .onScrollGeometryChange(for: Bool.self) { geometry in
                        !usesWideIPadProfile && geometry.contentOffset.y + geometry.contentInsets.top > heroHeight * 0.68
                    } action: { _, value in collapsed = value }
                    .chromeAppearance(navigationScheme)
                    .ignoresSafeArea(.container, edges: usesWideIPadProfile ? [] : .top)
                    .lumaSoftTopScrollEdge(isVisible: usesWideIPadProfile || collapsed)
                    .lumaStatusBarScrim(isLightPage: atmosphere.isLight, isEnabled: collapsed)
                    .background { pageBackground.ignoresSafeArea() }
                    .refreshable { await model.reloadAll() }
                    .miniPlayerBottomMargin()
                    // Mounted while hidden, so the page is laid out before it appears.
                    .opacity(didRevealContent ? 1 : 0)
                    .allowsHitTesting(didRevealContent)
                    .accessibilityHidden(!didRevealContent)
                }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The album page's loading screen: the page colour, then a spinner only
        // when the load takes a while.
        .overlay {
            if !didRevealContent, !loadFailed {
                AlbumDetailLoadingIndicator(tint: heroSecondaryInk)
            }
        }
        .onChange(of: isContentReady, initial: true) { _, ready in
            guard ready, !didRevealContent else { return }
            withAnimation(reduceMotion ? nil : LumaContentReveal.animation) { didRevealContent = true }
        }
        .task(id: artistModel?.artist != nil) {
            // The photo normally arrives with the page; never hold the page for it.
            guard artistModel?.artist != nil, !didRevealContent else { return }
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            portraitWaitExpired = true
        }
        .appEntityIdentifier(onscreenEntityIdentifier)
        .background { pageBackground.ignoresSafeArea() }
        .task(id: "\(portraitKey):\(artworkNetworkRevision):\(artistModel?.artist != nil):\(usesWideIPadProfile)") {
            guard artistModel?.artist != nil || artist.coverArt?.isEmpty == false else { return }
            await loadPortrait(key: portraitKey, coverID: heroArtworkID)
        }
        .task(id: appleArtistLookupKey) {
            await resolveAppleArtistArtwork()
        }
        .task(id: artistLibraryRequest) {
            await loadArtistLibrary()
        }
        .songCreditsSheet(Binding(get: { catalogSheet == nil ? creditsSong : nil },
                                  set: { creditsSong = $0 }))
        .sheet(item: $catalogSheet) { sheet in
            NavigationStack {
                Group {
                    if sheet == .topSongs, let model = artistModel {
                        ScrollView {
                            topSongsRows(model: model, limit: nil)
                                .padding(.horizontal, LumaSpacing.l)
                        }
                        .background { pageBackground.ignoresSafeArea() }
                        .navigationTitle(Text("Top Songs"))
                    } else {
                        ScrollView {
                            featuringRows(limit: nil)
                                .padding(.horizontal, LumaSpacing.l)
                        }
                        .background { pageBackground.ignoresSafeArea() }
                        .navigationTitle(Text("Featuring"))
                    }
                }
                // Inside the stack, so the navigation bar can host it.
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        LumaToolbarCloseButton { catalogSheet = nil }
                    }
                }
            }
            .songCreditsSheet($creditsSong)
            .environment(\.colorScheme, usesWideIPadProfile ? colorScheme : atmosphere.preferredColorScheme ?? colorScheme)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            Task { await AppleImmersiveImageLoader.shared.clearMemory() }
        }
        .onChange(of: artistModel?.artist != nil) { _, ready in
            if !usesWideIPadProfile, ready, portraitPlaceholderColor == nil, let newestReleaseArtworkID {
                portraitPlaceholderColor = container?.artworkImageCache.preparedPalette(for: newestReleaseArtworkID)?.background
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayModeInline()
        .lumaImmersiveStatusBar(colorScheme: navigationScheme, scrolledChromeProgress: collapsed ? 1 : 0,
                                floatingOverArtwork: !usesWideIPadProfile)
        // Let NavigationStack retain its own interactive pop recognizers.
        .navigationBarBackButtonHidden(false)
        .toolbar {
            if usesWideIPadProfile, artistModel?.artist != nil {
                ToolbarItem(placement: .primaryAction) {
                    Group {
                        if let artistURL = iPadArtistShareURL {
                            ShareLink(item: artistURL)
                        } else {
                            ShareLink(item: artist.name)
                        }
                    }
                    .labelStyle(.iconOnly)
                }
            }
            // Added when there is something to act on: a hidden item still draws
            // its glass circle over the loading screen.
            if didRevealContent {
                ToolbarItem(placement: .primaryAction) { artistMoreMenu }
            }
        }
        .homePinLimitAlert(isPresented: $isPinLimitAlertPresented)
        .task(id: artworkNetworkRevision) {
            Logger.ui.debug(
                "[ARTIST-PAGE] task start instance=\(pageInstanceID, privacy: .public) id=\(artist.id, privacy: .public)"
            )
            guard let services = container else { return }
            let model = artistModel ?? makeArtistModel(using: services)
            if artistModel == nil { artistModel = model }
            // Popping back from an album reuses the warm model instead of refetching.
            await model.load()
            await model.loadSimilarArtists()
        }
        .task(id: "\(artistModel?.artist?.name ?? ""):\(artworkNetworkRevision)") {
            // Album and track rows can arrive while the optional biography is still loading.
            guard let model = artistModel, model.artist != nil else { return }
            await model.loadTopSongs()
        }
        .onAppear {
            Logger.ui.debug("[NAV] artist appear instance=\(pageInstanceID, privacy: .public) artist=\(artist.id, privacy: .public)")
        }
        .onDisappear {
            Logger.ui.debug("[NAV] artist disappear instance=\(pageInstanceID, privacy: .public) artist=\(artist.id, privacy: .public)")
        }
        .sheet(item: $presentedExternalArtist) { suggestion in
            OutOfLibraryArtistSheet(
                artist: suggestion,
                imageURL: artistModel?.outOfLibraryArtistImages[suggestion.id],
                providers: container?.externalProvidersStore.load() ?? []
            )
        }
        // Presented as a sheet, not `.navigationDestination(isPresented:)`: declaring an isPresented
        // destination from inside a page that is itself a pushed path entry desyncs the stack (the pushed
        // page can be re-created or the back button stops responding). The album page's description sheet
        // uses the same shape.
        .sheet(isPresented: $showBiographySheet) {
            NavigationStack {
                ArtistInfoView(
                    artistName: artist.name,
                    coverArtId: heroArtworkID,
                    biography: artistModel?.artistBiography,
                    genres: artistModel?.primaryGenres ?? [],
                    musicBrainzId: artistModel?.musicBrainzId
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        LumaToolbarCloseButton {
                            showBiographySheet = false
                        }
                    }
                }
            }
        }
    }

    private func makeArtistModel(using services: AppContainer) -> ArtistDetailViewModel {
        ArtistDetailViewModel(
            artistId: artist.id,
            libraryService: services.libraryService,
            recommendationService: services.recommendationService,
            imageResolver: services.externalArtistImageResolver
        )
    }

    /// Parsing format only (POSIX); built once instead of on every shelf render.
    static let catalogDateParser: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "MMM d, yyyy"
        format.timeZone = .autoupdatingCurrent
        return format
    }()
}

extension ArtistDetailView {
    struct ArtistLibraryRequest: Equatable {
        let artistID: String
        let account: ServerRequestIdentity
        let snapshotDate: Date?
        let albumTitles: Set<String>
        let essentialTitles: Set<String>
        let online: Bool
    }

    struct ArtistLibraryResult {
        let artistID: String
        let account: ServerRequestIdentity
        let albums: [AlbumID3]
        let tracks: [DisplayableSong]
        let featuring: [DisplayableSong]
    }

    var artistLibraryAccount: ServerRequestIdentity? {
        guard let server = container?.serverState, let id = server.activeServer?.id else { return nil }
        return try? server.requestIdentity(for: id)
    }

    var artistLibrary: ArtistLibraryResult? {
        guard let resolvedArtistLibrary, resolvedArtistLibrary.artistID == artist.id,
              resolvedArtistLibrary.account == artistLibraryAccount else { return nil }
        return resolvedArtistLibrary
    }

    var artistLibraryRequest: ArtistLibraryRequest? {
        guard let container, let account = artistLibraryAccount else { return nil }
        let shelves = applePortrait?.shelves ?? [:]
        let titles = [.albums, .singles, .compilations, .essentials].flatMap { shelf in
            (shelves[shelf] ?? []).map(\.title)
        }
        let latestTitle = applePortrait?.latestRelease.map { [$0.title] } ?? []
        let chartTitles = (applePortrait?.chart ?? []).map(\.album)
        return .init(artistID: artist.id, account: account, snapshotDate: container.libraryIndexService.lastIndexedAt,
                     albumTitles: Set((titles + latestTitle + chartTitles).map(AppleAlbumMatch.titleWithoutMasteringLabel)),
                     essentialTitles: Set((shelves[.essentials] ?? []).map(\.title)), online: isOnline)
    }

    func loadArtistLibrary() async {
        guard let request = artistLibraryRequest, let container else { return }
        let index = container.libraryIndexService
        let library = container.libraryService
        index.ensureIndexed(using: library)
        let indexed = await index.artistPageLibrary(artistID: request.artistID, albumTitleKeys: request.albumTitles)
        guard !Task.isCancelled, artistLibraryRequest == request else { return }
        let account = request.account
        let albums = indexed?.albums ?? []
        let tracks = indexed?.tracks ?? []
        let featuring = indexed?.featuring ?? []
        resolvedArtistLibrary = .init(artistID: request.artistID, account: account, albums: albums, tracks: tracks, featuring: featuring)

        guard request.online else { return }
        // Essentials the library index could not place get a title search of their own.
        let unplacedTitles = Set((applePortrait?.shelves[.essentials] ?? [])
            .filter { localAlbum(for: $0, titleOnly: true) == nil }.map(\.title))
        if unplacedTitles.isEmpty { return }
        var matches: [AlbumID3] = []
        // Four searches at a time keep catalogue enrichment from swamping the server.
        let queries = unplacedTitles.sorted()
        for offset in stride(from: 0, to: queries.count, by: 4) {
            guard !Task.isCancelled, artistLibraryRequest == request else { return }
            let batch = queries.dropFirst(offset).prefix(4)
            matches += await withTaskGroup(of: [AlbumID3].self) { group in
                for title in batch {
                    group.addTask {
                        let results = try? await library.search(
                            title, page: .init(artistCount: 0, albumCount: 30, songCount: 0)
                        )
                        let key = AppleAlbumMatch.titleWithoutMasteringLabel(title)
                        return (results?.album ?? []).filter { AppleAlbumMatch.titleWithoutMasteringLabel($0.name) == key }
                    }
                }
                var found: [AlbumID3] = []
                for await albums in group { found += albums }
                return found.sorted { $0.id < $1.id }
            }
        }
        guard !Task.isCancelled, artistLibraryRequest == request else { return }
        resolvedArtistLibrary = .init(artistID: request.artistID, account: account, albums: albums + matches, tracks: tracks, featuring: featuring)
    }

    struct ApplePortraitRequest: Equatable {
        let match: AppleArtistMatch
        let account: ServerRequestIdentity
        let networkRevision: UInt64
        let allowNetwork: Bool
        let wide: Bool
        let usesProfilePortrait: Bool
    }

    struct ApplePortrait {
        let account: ServerRequestIdentity
        let artistID: String
        let musicBrainzID: UUID?
        let image: LoadedAppleArtwork?
        let catalog: MotionArtworkCatalogID?
        let chart: [AppleArtworkCatalogEntry.ChartTrack]
        let shelves: [AppleArtworkCatalogEntry.ArtistShelf: [AppleArtworkCatalogEntry.ArtistCatalogItem]]
        let latestRelease: AppleArtworkCatalogEntry.ArtistCatalogItem?
    }

    var appleArtistMusicBrainzID: UUID? {
        [artistModel?.artist?.musicBrainzId, artistModel?.musicBrainzId, artist.musicBrainzId]
            .compactMap { $0.flatMap(UUID.init(uuidString:)) }.first
    }

    var iPadArtistShareURL: URL? {
        guard let catalog = applePortrait?.catalog else { return nil }
        return URL(string: "https://music.apple.com/\(catalog.storefront)/artist/\(catalog.id)")
    }

    var appleArtistLookupKey: ApplePortraitRequest? {
        guard AppleArtworkNetworkAccess.isEnabled,
              let server = container?.serverState, let account = artistLibraryAccount else { return nil }
        let model = artistModel
        let profile = model?.artist ?? artist
        let hasLookupEvidence = model?.artist != nil || appleArtistMusicBrainzID != nil || profile.album?.isEmpty == false
        let serverID = account.serverID
        let albums = (profile.album ?? []).lazy
            .filter { $0.artistId == profile.id || ($0.artistId == nil && $0.artist == profile.name) }
            .compactMap(AppleAlbumMatch.init(album:)).prefix(12)
        let tracks: [AppleArtistMatch.Track] = (model?.topSongs ?? []).compactMap { song in
            guard song.artistId == profile.id, let album = song.albumName, song.duration.isFinite,
                  (0..<86_400).contains(song.duration) else { return nil }
            return .init(title: song.title, album: album, durationMS: Int((song.duration * 1_000).rounded()))
        }
        let match = AppleArtistMatch(localIdentity: "\(serverID.uuidString)|\(profile.id)", name: profile.name,
                                     musicBrainzID: appleArtistMusicBrainzID, albums: Array(albums), tracks: tracks)
        return .init(match: match, account: account, networkRevision: artworkNetworkRevision,
                     allowNetwork: hasLookupEvidence && server.isOnline && !server.isNetworkConstrained,
                     wide: usesWideApplePortrait, usesProfilePortrait: usesWideIPadProfile)
    }

    var usesWideApplePortrait: Bool { horizontalSizeClass == .regular || verticalSizeClass == .compact }

    func resolveAppleArtistArtwork() async {
        guard let key = appleArtistLookupKey, let container else { return }
        let width: CGFloat = key.usesProfilePortrait ? ArtistIPadLayout.portraitSide : (key.wide ? 1024 : 430)
        let scale = container.serverState.usesCellularQuality ? min(displayScale, 1.5) : displayScale
        let provider = AppleMusicArtworkProvider.shared
        let resolver = container.externalArtistImageResolver
        let evidence: @Sendable (UUID) async -> AppleArtistMatch.MusicBrainzEvidence? = {
            await resolver.appleMusicEvidence(forArtistMBID: $0)
        }
        let catalog = await provider.artistArtwork(match: key.match, allowNetwork: key.allowNetwork,
                                                  musicBrainz: evidence)
        guard !Task.isCancelled, appleArtistLookupKey == key, let catalog else { return }

        let previousImage = applePortrait?.catalog == catalog.motionCatalog ? applePortrait?.image : nil
        func publish(image: LoadedAppleArtwork?) {
            loadedApplePortrait = .init(account: key.account, artistID: key.match.localIdentity,
                                        musicBrainzID: key.match.musicBrainzID, image: image,
                                        catalog: catalog.motionCatalog, chart: catalog.chartTracks ?? [],
                                        shelves: catalog.artistShelves ?? [:], latestRelease: catalog.artistLatestRelease)
        }
        // Start the hero's motion lookup as soon as the catalog identity is known.
        publish(image: previousImage)
        let result = await AppleImmersiveImageLoader.shared.firstImage(
            in: catalog, order: AppleArtworkKind.artistBackdropOrder,
            displayWidth: width, scale: scale, allowNetwork: key.allowNetwork
        ) {
            await provider.artistArtwork(match: key.match, allowNetwork: key.allowNetwork, forceRefresh: true,
                                         musicBrainz: evidence)
        }
        guard !Task.isCancelled, appleArtistLookupKey == key, let result else { return }
        publish(image: result)
    }
}
