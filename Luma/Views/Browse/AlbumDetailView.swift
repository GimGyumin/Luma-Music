// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import AppIntents
import OSLog
#if canImport(Translation)
@preconcurrency import Translation
#endif
import UIKit

// MARK: - Mode

enum AlbumDetailMode: Sendable {
    case full           // show all album songs (default — online catalog browsing)
    case downloadedOnly // show only downloaded tracks (Downloads/Offline contexts for purely-partial albums)
}

/// Resolves an already-visible album cover into a page theme before the detail view's
/// first frame is built. Album grids/lists normally have the thumbnail in RAM by the
/// time navigation starts; using it here keeps the toolbar and root mini-player from
/// briefly retaining the previous page's light/dark appearance.
struct AlbumDetailView: View {
    @Environment(\.appContainer) private var container

    /// What the caller handed over: a full payload from a list, or just the ids a
    /// deep link or shortcut knows about.
    private enum Source {
        case payload(AlbumID3)
        case identifier(id: String, name: String)

        var albumID: String {
            switch self {
            case let .payload(album): album.id
            case let .identifier(id, _): id
            }
        }

        var albumName: String {
            switch self {
            case let .payload(album): album.name
            case let .identifier(_, name): name
            }
        }
    }

    private let source: Source
    private let preferredCoverArtID: String?
    private let suppliedDominantColor: Color
    private let suppliedCoverImage: PlatformImage?
    private let detailMode: AlbumDetailMode

    @Environment(DominantColorExtractor.self) private var colorExtractor
    @Environment(ArtworkImageCache.self) private var artworkImageCache

    init(
        album: AlbumID3,
        coverArtId: String? = nil,
        initialDominantColor: Color = .clear,
        initialCoverImage: PlatformImage? = nil,
        mode: AlbumDetailMode = .full
    ) {
        source = .payload(album)
        preferredCoverArtID = coverArtId ?? album.coverArt
        suppliedDominantColor = initialDominantColor
        suppliedCoverImage = initialCoverImage
        detailMode = mode
    }

    init(
        albumId: String,
        albumName: String,
        coverArtId: String? = nil,
        initialDominantColor: Color = .clear,
        initialCoverImage: PlatformImage? = nil,
        mode: AlbumDetailMode = .full
    ) {
        source = .identifier(id: albumId, name: albumName)
        preferredCoverArtID = coverArtId
        suppliedDominantColor = initialDominantColor
        suppliedCoverImage = initialCoverImage
        detailMode = mode
    }

    var body: some View {
        let themeKey = preferredCoverArtID ?? resolvedAlbumID
        // Prefer the exact image supplied by the source card, then the thumbnail that
        // was just painted in the list. No network or disk work is started from body.
        let preparedImage = suppliedCoverImage
            ?? artworkImageCache.cachedImage(for: themeKey, tier: .thumb)
            ?? artworkImageCache.cachedImage(for: themeKey, tier: .hero)
        let preparedColor = immediateThemeColor(key: themeKey)
        let preparedAnalysis = artworkImageCache.preparedPalette(for: themeKey)?.edgeAnalysis
        let preparedPreference = artworkImageCache.artworkPreference(for: resolvedAlbumID)

        Group {
            if let payload = resolvedAlbum {
                AlbumDetailContentView(
                    album: payload,
                    coverArtId: preferredCoverArtID,
                    initialDominantColor: preparedColor,
                    initialCoverImage: preparedImage,
                    initialArtworkAnalysis: preparedAnalysis,
                    initialArtworkPreference: preparedPreference,
                    mode: detailMode
                )
            } else {
                AlbumDetailContentView(
                    albumId: resolvedAlbumID,
                    albumName: resolvedAlbumName,
                    coverArtId: preferredCoverArtID,
                    initialDominantColor: preparedColor,
                    initialCoverImage: preparedImage,
                    initialArtworkAnalysis: preparedAnalysis,
                    initialArtworkPreference: preparedPreference,
                    mode: detailMode
                )
            }
        }
        .appEntityIdentifier(onscreenEntityIdentifier)
    }

    /// Lets Siri AI resolve “this album” while the album page is on screen.
    private var onscreenEntityIdentifier: EntityIdentifier? {
        guard #available(iOS 27.0, macOS 27.0, *) else { return nil }
        return OnscreenEntityAnnotation.albumIdentifier(
            id: resolvedAlbumID,
            title: resolvedAlbumName,
            artist: resolvedAlbum?.artist,
            serverId: container?.serverState.activeServer?.id
        )
    }

    private var resolvedAlbum: AlbumID3? {
        if case let .payload(album) = source { return album }
        return nil
    }

    private var resolvedAlbumID: String { source.albumID }

    private var resolvedAlbumName: String { source.albumName }

    private func immediateThemeColor(key: String) -> Color {
        if let override = colorExtractor.colorOverride(for: key) { return override }
        if let cached = artworkImageCache.preparedPalette(for: key)?.background { return cached }
        if suppliedDominantColor != .clear { return suppliedDominantColor }
        // Library preparation owns decoding, color clustering and edge analysis.
        // Both the first frame and the page task remain cache-only lookups.
        return .clear
    }
}

/// Presentation timing starts when the payload arrives; only the fades overlap.
enum AlbumDetailRevealStage {
    case header, artwork, tracks

    var animation: Animation {
        switch self {
        case .header: .easeOut(duration: 0.24)
        case .artwork: .easeInOut(duration: 0.15)
        case .tracks: .easeInOut(duration: 0.24).delay(0.06)
        }
    }
}

struct AlbumDetailContentView: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    @ScaledMetric(relativeTo: .title2) var immersiveArtistSize: CGFloat = 20

    let albumId: String

    let initialName: String

    let initialArtist: String?

    let coverArtId: String?

    let seedDominantColor: Color

    let seedCoverImage: PlatformImage?

    let mode: AlbumDetailMode

    init(album: AlbumID3, coverArtId: String? = nil, initialDominantColor: Color = .clear, initialCoverImage: PlatformImage? = nil, initialArtworkAnalysis: ArtworkEdgeAnalysis? = nil, initialArtworkPreference: AlbumArtworkPreference = .automatic, mode: AlbumDetailMode = .full) {
        self.init(
            seedID: album.id,
            seedName: album.name,
            seedArtist: album.artist,
            seedCoverArtID: coverArtId ?? album.coverArt,
            seedColor: initialDominantColor,
            seedImage: initialCoverImage,
            seedAnalysis: initialArtworkAnalysis,
            seedPreference: initialArtworkPreference,
            presentation: mode
        )
    }

    init(albumId: String, albumName: String, coverArtId: String? = nil, initialDominantColor: Color = .clear, initialCoverImage: PlatformImage? = nil, initialArtworkAnalysis: ArtworkEdgeAnalysis? = nil, initialArtworkPreference: AlbumArtworkPreference = .automatic, mode: AlbumDetailMode = .full) {
        self.init(
            seedID: albumId,
            seedName: albumName,
            seedArtist: nil,
            seedCoverArtID: coverArtId,
            seedColor: initialDominantColor,
            seedImage: initialCoverImage,
            seedAnalysis: initialArtworkAnalysis,
            seedPreference: initialArtworkPreference,
            presentation: mode
        )
    }

    init(
        seedID: String,
        seedName: String,
        seedArtist: String?,
        seedCoverArtID: String?,
        seedColor: Color,
        seedImage: PlatformImage?,
        seedAnalysis: ArtworkEdgeAnalysis?,
        seedPreference: AlbumArtworkPreference,
        presentation: AlbumDetailMode
    ) {
        albumId = seedID
        initialName = seedName
        initialArtist = seedArtist
        coverArtId = seedCoverArtID
        seedDominantColor = seedColor
        seedCoverImage = seedImage
        mode = presentation
        let albumKind = FavoriteType.album.rawValue
        _favoriteRecordsForAlbum = Query(filter: #Predicate<FavoriteRecord> { record in
            record.itemId == seedID && record.itemType == albumKind
        })
        _downloadedAlbumTracks = Query(filter: #Predicate<DownloadedTrack> { track in
            track.albumId == seedID
        })
        _dominantColor = State(initialValue: seedColor)
        _artworkAnalysis = State(initialValue: seedAnalysis)
        _artworkPreference = State(initialValue: seedPreference)
    }

    @Environment(\.appContainer) var container

    @Environment(\.dismiss) var dismiss

    @Environment(\.albumNavigationAttempt) var albumNavigationAttempt

    @Environment(DominantColorExtractor.self) var colorExtractor

    @Environment(ArtworkImageCache.self) var artworkImageCache

    @Environment(\.locale) var appLocale

    @Environment(\.colorScheme) var colorScheme

    @Environment(\.colorSchemeContrast) var colorSchemeContrast

    @Environment(\.accessibilityReduceTransparency) var reduceAlbumTransparency

    @Environment(\.horizontalSizeClass) var horizontalSizeClass

    @Environment(\.verticalSizeClass) var verticalSizeClass

    @Environment(\.displayScale) var displayScale

    @State var viewModel: AlbumDetailViewModel?

    @State var downloadIndicators = AlbumDownloadIndicators()

    @State var didRevealAlbumContent = false

    @State var appleArtworkWaitExpired = false

    @State var openTrace: PerformanceTrace?

    @State var dominantColor: Color = .clear

    @State var pageWidth: CGFloat = 310

    @State var artworkAnalysis: ArtworkEdgeAnalysis?

    @State var artworkPreference: AlbumArtworkPreference = .automatic

    @AppStorage("coverArtUploadVersion") var coverArtUploadVersion = 0

    @State var artworkRevision = 0

    @State var paletteCoverScope: String?

    var paletteIdentity: String { "\(albumCoverId):\(coverArtUploadVersion):\(artworkRevision):\(container?.serverState.accountRevision ?? 0):\(container?.serverState.artworkNetworkRevision ?? 0)" }

    @AppStorage("luma.visuals.albumFollowsAppearance") var albumFollowsAppearance = false

    @AppStorage(ImmersiveArtworkSettings.forceKey) var forceImmersiveAlbums = false

    @State var appleArtworkResolution: AppleAlbumArtworkResolution?

    @State var preparedAppleTheme: PreparedAppleAlbumTheme?

    @State var preparedFallbackInk: (request: AlbumContentColorRequest, content: AlbumTheme.Content)?

    @State var pendingAppleArtwork: AppleAlbumArtworkResolution?

    @State var appleArtworkAppearance: AppleAlbumArtworkAppearance = .entering

    var appleImmersiveImage: PlatformImage? { appleImmersiveArtwork?.image }

    @State var showDeleteAlert = false

    @State var songToAddToPlaylist: DisplayableSong?

    @State var showDescriptionSheet = false

    @State var showPinLimitAlert = false

    @State var navChromeProgress: CGFloat = 0

    @State var artistRouteToken = UUID()

    @Namespace var relatedAlbumZoomNamespace

    @State var pageInstanceID = UUID()

    @Query var favoriteRecordsForAlbum: [FavoriteRecord]

    @Query var downloadedAlbumTracks: [DownloadedTrack]

    var isOnline: Bool { container?.serverState.canUseServer == true }

    var albumCoverId: String { viewModel?.coverArtId ?? coverArtId ?? albumId }

    var headerTextColor: Color { albumBodyColors.map { Color(albumRGB: $0.ink.primary) } ?? atmosphere.contentColor }

    var headerSecondaryColor: Color { albumBodyColors.map { Color(albumRGB: $0.ink.secondary) } ?? atmosphere.text2 }

    var albumArtistFont: Font { usesFullBleedArtwork ? .system(size: immersiveArtistSize) : .lumaAlbumArtist }

    var albumMetadataInk: Color { albumBodyColors.map { Color(albumRGB: $0.ink.tertiary) } ?? headerSecondaryColor }

    var albumHeaderMetadataInk: Color { immersiveHeaderColors.map { Color(albumRGB: $0.metadata) } ?? albumMetadataInk }

    var theme: PlaylistTheme { atmosphere.heroTheme }

    var albumDividerColor: Color? { albumBodyColors.map { Color(albumRGB: $0.ink.divider) } }

    var relatedShelfColor: Color? { nativeAlbumTheme.map { Color(albumRGB: $0.shelfBackgroundColor) } }

    var relatedShelfPrimaryInk: Color { albumBodyColors.map { Color(albumRGB: $0.shelfInk.primary) } ?? headerTextColor }

    var relatedShelfSecondaryInk: Color { albumBodyColors.map { Color(albumRGB: $0.shelfInk.secondary) } ?? headerSecondaryColor }

    var relatedShelfBaseColor: Color { atmosphere.isThemed ? atmosphere.pageColor : plainPageBackground }

    /// Set when the album could not load and no downloaded copy stands in for it.
    var albumLoadFailure: UserFacingError? {
        guard mode != .downloadedOnly, let failure = viewModel?.loadFailure, displaySongs().isEmpty else { return nil }
        return failure
    }

    var albumPage: some View {
        // Keep the themed background and scroll layout mounted throughout the reveal
        // so the native navigation transition and its return snapshot use the same page.
        ZStack {
            pageCoverColor
                .overlay {
                    let headerVisible = albumContentVisible
                    Color.black.opacity(atmosphere.isThemed && !atmosphere.isLight && !headerVisible ? 0.16 : 0)
                        .animation(reduceMotion ? nil : AlbumDetailRevealStage.header.animation, value: headerVisible)
                }
                .ignoresSafeArea()

            Group {
                if usesWideIPadAlbum {
                    wideIPadAlbumBody
                } else if usesExpandedPhoneAlbum {
                    expandedPhoneAlbumBody
                } else if usesDesktopDetail {
                    desktopAlbumBody
                } else {
                    compactAlbumBody
                }
            }
            // The related shelf's tone has to continue through the strip the system
            // reserves for the mini player, the tab bar and the home indicator.
            // This used to be a background of `albumPage`, i.e. *behind* the opaque
            // `pageCoverColor` layer above, so it never reached the screen: the strip
            // fell back to the (4% lighter) page tone and read as a separate band.
            // Keeping it here puts it above the page color and below the scrolling
            // content, which is transparent, so only the reserved strip shows it.
            .backgroundPreferenceValue(AlbumRelatedShelfBoundsKey.self) { anchor in
                AlbumRelatedShelfContinuation(
                    anchor: anchor,
                    baseColor: relatedShelfBaseColor,
                    isLight: relatedShelfIsLight, themeColor: relatedShelfColor
                )
                .animation(reduceMotion ? nil : LumaAnimation.theme, value: nativeAlbumTheme?.adjustedBackgroundColor)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(AlbumTopBleedModifier(bleed: !usesDesktopDetail && appleTallHeightRatio != nil))
        .overlay {
            if !albumContentVisible {
                AlbumDetailLoadingIndicator(tint: headerSecondaryColor)
            }
        }
        .overlay {
            // A page that could not load says so on its own, like the artist page,
            // instead of showing an empty header with a notice under it.
            if let model = viewModel, let loadError = albumLoadFailure {
                ZStack {
                    pageCoverColor.ignoresSafeArea()
                    LoadFailureView(
                        title: String(localized: "Unable to Load Album", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                        error: loadError) { await model.load() }
                }
            }
        }
        .refreshable { await viewModel?.load() }
        .lumaSoftTopScrollEdge(isVisible: usesWideIPadAlbum || !usesFullBleedArtwork || navChromeProgress > 0)
        .lumaStatusBarScrim(isLightPage: albumStatusBarColorScheme == .light,
                               isEnabled: !usesFullBleedArtwork || navChromeProgress > 0)
        .lumaDestructiveAlert(
            "Remove downloaded album?",
            isPresented: $showDeleteAlert,
            message: "The audio files will be deleted from this device."
        ) {
            Task { await viewModel?.deleteDownload() }
        }
        .sheet(item: $songToAddToPlaylist) { song in
            AddToPlaylistSheet(song: song)
        }
        .sheet(isPresented: $showDescriptionSheet) {
            let description = viewModel?.albumDescription ?? ""
            NavigationStack {
                ScrollView {
                    Text(description)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .textSelection(.enabled)
                }
                .navigationTitle(String(localized: "About", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                .navigationBarTitleDisplayModeInline()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        LumaToolbarCloseButton { showDescriptionSheet = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.hidden)
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { adoptPageWidth(geometry.size.width) }
                    .onChange(of: geometry.size.width) { _, newWidth in
                        adoptPageWidth(newWidth)
                    }
            }
        }
        .lumaContentWidth()
        .environment(\.lumaPlayingAccent, nowPlayingRowAccent)
        .environment(\.colorScheme, albumChromeColorScheme ?? colorScheme)
        .chromeAppearance(albumChromeColorScheme)
        .navigationTitle("")
        .navigationBarTitleDisplayModeInline()
    }

    var albumChrome: some View {
        albumPage
        .navigationBarBackButtonHidden(false)
        .toolbarColorScheme(albumNavigationBarColorScheme, for: .navigationBar)
        .toolbar {
            if albumContentVisible, albumLoadFailure == nil {
                // Two standard toolbar items in one group: on iOS 26 they share
                // a single system glass capsule (no hand-built HStack/frames).
                ToolbarItemGroup(placement: .primaryAction) {
                    LumaShareButton(itemID: albumId, style: .circle(foreground: navigationInk, size: 44)) {
                        ShareSettings.shared.makeAlbumOptions(albumName: albumDisplayName)
                    }
                    .lumaLegacyArtworkToolbarButtonStyle()
                    .environment(\.colorScheme, albumNavigationBarColorScheme ?? colorScheme)

                    albumMoreMenu
                        .environment(\.colorScheme, albumNavigationBarColorScheme ?? colorScheme)
                }
            }
        }
        .homePinLimitAlert(isPresented: $showPinLimitAlert)
        .background {
            if !usesSwiftUIAlbumLifecycle {
                AlbumPresentationLifecycle(
                    pageID: "\(albumId)#\(albumNavigationAttempt)",
                    onDeparture: suspendAlbumPresentation,
                    onReturn: {
                        revealPreparedArtwork()
                        await viewModel?.resumePendingLoadIfNeeded()
                    }
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .lumaImmersiveStatusBar(
            colorScheme: albumChromeColorScheme,
            scrolledChromeProgress: navChromeProgress,
            floatingOverArtwork: usesFullBleedArtwork,
            statusBarColorScheme: albumStatusBarColorScheme,
            navigationBarColorScheme: albumNavigationBarColorScheme
        )
    }

    var body: some View {
        albumChrome
        .background { albumEditorialTranslationTask }
        .task(id: appleArtworkRequest != nil) {
            // Cached art resolves well inside this. A network lookup must not keep
            // the title and buttons hidden; late art still replaces the seed cover.
            guard appleArtworkRequest != nil, !didRevealAlbumContent else { return }
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            appleArtworkWaitExpired = true
        }
        .task(id: albumContentReady) {
            guard albumContentReady, !didRevealAlbumContent else { return }
            // Commit the hidden layout before revealing after the native push or a warm fetch.
            await Task.yield()
            guard !Task.isCancelled, albumContentReady else { return }
            didRevealAlbumContent = true
        }
        .task(id: activeServerID) {
            downloadIndicators.update(.init())
            guard let container, let serverID = activeServerID else { return }
            for await snapshot in container.downloadService.downloadActivity(serverId: serverID) {
                guard !Task.isCancelled, container.serverState.activeServer?.id == serverID else { break }
                downloadIndicators.update(snapshot)
            }
        }
        .task(id: albumId) { await LocalizedTitles.shared.prioritize(albumID: albumId) }
        .task(id: albumLoadKey) {
            guard let services = container else { return }
            let model = viewModel ?? makeViewModel(using: services)
            if viewModel == nil { viewModel = model }
            if usesSwiftUIAlbumLifecycle {
                await model.resumePendingLoadIfNeeded()
            } else {
                await model.loadIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: OriginalArtwork.didInstall)) { note in
            if viewModel?.acceptsPresentationUpdates != false, note.object as? String == albumCoverId {
                artworkRevision &+= 1
            }
        }
        .task(id: localPaletteRequest) {
            guard localPaletteRequest != nil else { return }
            await resolveDominantColor(coverArtId: albumCoverId)
        }
        .task(id: activeAppleArtworkRequest) {
            guard let request = activeAppleArtworkRequest else { return }
            await resolveAppleImmersiveArtwork(request)
        }
        .task(id: activeAppleThemeKey) {
            guard let key = activeAppleThemeKey, preparedAppleTheme?.key != key else { return }
            let theme = await AlbumThemeCache.shared.theme(for: key)
            guard !Task.isCancelled, activeAppleThemeKey == key else { return }
            preparedAppleTheme = .init(key: key, theme: theme)
        }
        .onChange(of: fallbackInkRequest, initial: true) { _, request in
            preparedFallbackInk = request.map { ($0, $0.makeContent()) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            Task { await AppleImmersiveImageLoader.shared.clearMemory() }
        }
        .onChange(of: albumContentVisible) { _, visible in
            if visible { finishOpenTrace() }
        }
        .onChange(of: downloadIndicators.activeAlbumIDs.contains(viewModel?.displayAlbumID ?? albumId)) { _, active in
            viewModel?.syncAlbumDownloadActivity(active)
        }
        .onChange(of: usesDesktopDetail) { _, desktop in
            Logger.ui.debug("[ALBUM-STATE] root=\(desktop ? "desktop" : "compact", privacy: .public) attempt=\(albumNavigationAttempt, privacy: .public) album=\(albumId, privacy: .public)")
        }
        .onChange(of: artworkRevision) { _, revision in
            Logger.ui.debug("[ALBUM-ART] revision=\(revision, privacy: .public) attempt=\(albumNavigationAttempt, privacy: .public) album=\(albumId, privacy: .public) cover=\(albumCoverId, privacy: .public)")
        }
        .onAppear {
            if usesSwiftUIAlbumLifecycle { revealPreparedArtwork() }
            handleAppear()
        }
        .onDisappear { handleDisappear() }
    }

    var activeServerID: UUID? { container?.serverState.activeServer?.id }
}
