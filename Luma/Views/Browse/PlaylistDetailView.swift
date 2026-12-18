// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import AppIntents
import ImageIO
import OSLog
import UniformTypeIdentifiers

struct PlaylistDetailView: View {
    let playlistId: String
    let initialName: String
    let coverArtId: String?
    let generatedSource: GeneratedPlaylistSource?
    private let openingTint: Color
    let initialCoverImage: PlatformImage?
    private let zoomSourceKey: String?
    private let zoomScope: Namespace.ID?

    init(playlist: Playlist, coverArtId: String? = nil, initialDominantColor: Color = .clear, initialCoverImage: PlatformImage? = nil, zoomSourceId: String? = nil, zoomNamespace: Namespace.ID? = nil) {
        // A server playlist row: the generated source, if any, comes from its id.
        self.init(
            playlistId: playlist.id,
            name: playlist.name,
            coverArtId: coverArtId,
            initialDominantColor: initialDominantColor,
            initialCoverImage: initialCoverImage,
            zoomSourceId: zoomSourceId,
            zoomNamespace: zoomNamespace,
            generatedSource: nil
        )
    }

    init(playlistId: String, name: String, coverArtId: String? = nil, initialDominantColor: Color = .clear, initialCoverImage: PlatformImage? = nil, zoomSourceId: String? = nil, zoomNamespace: Namespace.ID? = nil, generatedSource: GeneratedPlaylistSource? = nil) {
        self.playlistId = playlistId
        initialName = name
        self.coverArtId = coverArtId
        if let generatedSource {
            self.generatedSource = generatedSource
        } else {
            self.generatedSource = GeneratedPlaylistSource.fromLocalPlaylistID(playlistId)
        }
        openingTint = initialDominantColor
        self.initialCoverImage = initialCoverImage
        zoomSourceKey = zoomSourceId
        zoomScope = zoomNamespace
        _downloadRecords = Self.downloadRecordQuery(playlistID: playlistId)
        _dominantColor = State(initialValue: initialDominantColor)
    }

    init(generatedSource: GeneratedPlaylistSource) {
        self.init(playlistId: generatedSource.id, name: generatedSource.title,
                  initialDominantColor: Self.generatedPageTint, generatedSource: generatedSource)
    }

    /// Page tint used for generated collections, whose covers are drawn locally.
    private static var generatedPageTint: Color { Color(hex: "#24283E") }

    /// Download records for one playlist id, across servers; the active server is
    /// picked at read time because it isn't known yet at init.
    private static func downloadRecordQuery(playlistID: String) -> Query<DownloadedPlaylist, [DownloadedPlaylist]> {
        Query(filter: #Predicate<DownloadedPlaylist> { record in record.playlistId == playlistID })
    }

    @Environment(\.appContainer) var container

    /// Lets Siri AI resolve “this playlist” while the playlist page is on screen.
    private var onscreenEntityIdentifier: EntityIdentifier? {
        guard #available(iOS 27.0, macOS 27.0, *) else { return nil }
        let activeServerID = container?.serverState.activeServer?.id
        return OnscreenEntityAnnotation.playlistIdentifier(id: playlistId, title: initialName, trackCount: 0, serverId: activeServerID)
    }
    @Environment(\.dismiss) var dismiss
    @Environment(DominantColorExtractor.self) var colorExtractor
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var usesDesktopDetail: Bool {
        LumaWideLayout.usesDesktopDetail(horizontalSizeClass: horizontalSizeClass)
    }

    /// iPhone Duo inner display: cover and actions on one side of the fold, the
    /// song list on the other (see `LumaExpandedDetailSplit`).
    private var usesExpandedPhonePlaylist: Bool {
        LumaDashboardLayout.isExpandedPhoneCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }
    @State var viewModel: PlaylistDetailViewModel?
    @State private var viewModelAccountID: UUID?
    @State private var foregroundRefresh: Task<Void, Never>?
    /// Set from the UIKit transition lifecycle at departure. Async palette, gradient
    /// and foreground work must not publish into a page that is already shrinking
    /// into its zoom source.
    @State var presentationSuspended = false
    @ScaledMetric(relativeTo: .largeTitle) var heroTitleSize: CGFloat = 44
    @State var dominantColor: Color = .clear
    /// A user-picked gradient spec (if any) -> the hero renders CRISP from it instead of the JPEG. Resolved
    /// from PlaylistCoverStore on appear + after an edit (coverRefreshID). Nil for photo / server cover.
    @State var gradientSpec: PlaylistGradientSpec?
    @State var showDeleteAlert = false
    @State var showAddMusic = false
    @State var songToAddToPlaylist: DisplayableSong?
    /// More → Add to Playlist: every song in this playlist.
    @State var showAddPlaylistToPlaylist = false
    /// Pull-down search (see PlaylistDetailView+Search).
    @State var search = PlaylistSearchModel()
    /// Song order shown on this page (see PlaylistSongSort).
    @State var songSort = PlaylistSongSort()
    @State var sortCache = PlaylistSortCache()

    @State var coverRefreshID = UUID()

    // MARK: Edit sheet. Like Music, editing opens a sheet (cover carousel, title, description,
    // visibility, reorder + multi-select) over the playlist; nothing is written until ✓.
    @State var isEditing = false
    @State var editName: String = ""
    @State var editComment: String = ""
    @State var editIsPublic = false
    /// Local mutable working copy of the track list — reorder (drag) + multi-select remove both mutate this;
    /// the commit does ONE atomic full-list replace (Gate 3) if it differs from the loaded songs.
    @State var editSongs: [DisplayableSong] = []
    @State var selectedSongIds: Set<String> = []
    @State var selectedGradient: PlaylistGradientSpec?
    /// Generated covers offered in the editor; recoloured from the playlist's artwork.
    @State var editGradientOptions: [PlaylistGradientSpec] = PlaylistCoverSuggestions.fallback
    /// The user-picked generated cover in effect when editing began, if any.
    @State var editStoredSpec: PlaylistGradientSpec?
    /// The existing photo/server cover is the selected card.
    @State var currentCoverSelected = false
    @State var showEditorAddMusic = false
    @State var photoIsCover = false
    @State var coverDirty = false
    @State var showDeletePlaylistConfirm = false
    @State var showRemoveSongsConfirm = false
    @State var showPinLimitAlert = false
    @State var isSaving = false
    @State var pendingImage: UIImage?
    @State var showImageOptions = false
    @State var imageToCrop: CroppableImage?
    @State var showImagePicker = false
    @State var showCamera = false
    @State var showFilePicker = false

    // Immersive hero geometry (captured from the view; tunable). `heroHeight` = the cover region height; the
    // cover lives in the first SCROLLING row and bleeds under the nav bar via ignoresSafeArea.
    @State var heroHeight: CGFloat = 680

    // Offline backstop owned by the view: when the view model has nothing to show
    // (an empty success or an error), the rows come straight from SwiftData, like
    // AlbumDetailView's downloaded fallback. A downloaded playlist then stays
    // readable whatever the network, the view model or connectivity detection say.
    // Filtered by playlist id here; the server is matched when the rows are read.
    @Query private var downloadRecords: [DownloadedPlaylist]
    /// Offline backstop rows, fetched for this playlist's downloaded song IDs only when
    /// the view model has nothing to show. An unscoped `@Query` loaded every server's
    /// downloads and re-rendered the page on each download save.
    @State private var downloadedFallback: [DisplayableSong] = []

    /// The cover id actually displayed: the server cover, else the playlist id — under which a generated
    /// gradient cover is cached (`{playlistId}@{tier}`). Drives BOTH the cover and the theme derivation, so a
    /// gradient playlist (which has no server `coverArt`) is themed from its gradient, not left unthemed.
    var effectiveCoverArtId: String { viewModel?.coverArtId ?? coverArtId ?? playlistId }

    /// Re-runs the theme derivation when the cover id changes *or* the same id gets new
    /// pixels (a replaced photo cover). Without the refresh component the old dominant
    /// colour stayed on screen even after the extractor cache was dropped.
    var themeTaskKey: String { effectiveCoverArtId + "#" + coverRefreshID.uuidString }

    /// Cover extract → refined Apple Music atmosphere (gradient page + adaptive chrome).
    var atmosphere: AlbumAtmosphere {
        AlbumAtmosphere.from(
            dominantColor: dominantColor,
            appearance: AlbumAtmosphere.appearance(
                colorScheme: colorScheme,
                increaseContrast: colorSchemeContrast == .increased
            )
        )
    }
    var theme: PlaylistTheme { atmosphere.heroTheme }
    var headerTextColor: Color { atmosphere.contentColor }
    var headerSecondaryColor: Color { atmosphere.secondaryContentColor }

    /// Opaque row fill, so the list hides the gradient behind it; follows the page tone.
    var bodyColor: Color {
        atmosphere.isThemed ? atmosphere.pageColor : Color(uiColor: .systemBackground)
    }

    /// Header metadata line, Apple-Music style: "N songs · Updated <relative date>".
    func metadataLine(count: Int, updated: Date?) -> String {
        let songCount = LumaCountLabel.songs(count)
        guard let updated else { return songCount }
        let relativeDate = updated.formatted(.relative(presentation: .named))
        return "\(songCount) · Updated \(relativeDate)"
    }
    private var heroIconColor: Color {
        let backdrop = dominantColor == .clear ? bodyColor : dominantColor
        return LumaColors.accentForeground(on: backdrop)
    }
    /// Unified (background, glyph/label) for every hero over-cover button — B/W fill with cover-tinted label.
    var heroButtonVariant: (background: Color, foreground: Color) {
        // Foreground is contrast-driven black/white only — never the page/cover tint.
        LumaColors.heroButtonVariant(on: dominantColor, labelTint: nil)
    }
    var isLoadingSkeleton: Bool {
        guard let viewModel else { return true }
        return viewModel.isLoading && viewModel.songs.isEmpty
    }

    // MARK: - Downloaded fallback

    private struct DownloadFallbackKey: Equatable {
        let serverID: UUID?
        let orderedSongIDs: [String]
        let isNeeded: Bool
    }

    private var fallbackKey: DownloadFallbackKey {
        let activeServerID = container?.serverState.activeServer?.id
        let record = downloadRecords.first(where: { $0.serverId == activeServerID })
        return DownloadFallbackKey(
            serverID: activeServerID,
            orderedSongIDs: record?.songIds ?? [],
            isNeeded: viewModel?.songs.isEmpty ?? true
        )
    }

    private func loadDownloadedFallback(_ key: DownloadFallbackKey) {
        downloadedFallback = downloadedRows(for: key)
    }

    /// The downloaded tracks of the record, in playlist order, read straight from
    /// SwiftData without involving the view model.
    private func downloadedRows(for key: DownloadFallbackKey) -> [DisplayableSong] {
        guard key.isNeeded, let serverID = key.serverID, !key.orderedSongIDs.isEmpty,
              let context = container?.modelContainer.mainContext else { return [] }
        let wantedIDs = key.orderedSongIDs
        let descriptor = FetchDescriptor<DownloadedTrack>(
            predicate: #Predicate<DownloadedTrack> { track in
                track.serverId == serverID && wantedIDs.contains(track.songId)
            }
        )
        let tracks = (try? context.fetch(descriptor)) ?? []
        var trackBySongID: [String: DownloadedTrack] = [:]
        for track in tracks where trackBySongID[track.songId] == nil {
            trackBySongID[track.songId] = track
        }
        return wantedIDs.compactMap { songID in
            trackBySongID[songID].map { DisplayableSong(from: $0) }
        }
    }

    /// Prefer the view model's list; fall back to the downloaded copy when it is empty.
    func resolvedSongs(_ vm: PlaylistDetailViewModel?) -> [DisplayableSong] {
        let loaded = vm?.songs ?? []
        return loaded.isEmpty ? downloadedFallback : loaded
    }

    /// The songs in the order shown on the page; playback follows this order.
    /// Editing keeps using `resolvedSongs`, the playlist's own order.
    func orderedSongs(_ vm: PlaylistDetailViewModel?) -> [DisplayableSong] {
        sortCache.songs(resolvedSongs(vm), sortedBy: songSort)
    }

    /// Set when the playlist could not load and no downloaded copy stands in for it.
    var playlistLoadFailure: UserFacingError? {
        guard let failure = viewModel?.loadFailure, resolvedSongs(viewModel).isEmpty else { return nil }
        return failure
    }

    /// Any copy of this playlist on the device, as rows or as a download record.
    private var hasAnyDownloads: Bool {
        if !downloadRecords.isEmpty { return true }
        return viewModel?.songs.contains(where: { $0.isDownloaded }) ?? false
    }

    // MARK: - Presentation

    private var playlistPresentation: some View {
        decoratedChrome(attachingDialogs(to: lifecycleAwareContent))
    }

    /// The page body with its scrolling behaviour, refresh and transition lifecycle.
    private var lifecycleAwareContent: some View {
        Group {
            if usesExpandedPhonePlaylist {
                expandedPhonePlaylistBody
            } else if usesDesktopDetail {
                desktopPlaylistBody
            } else {
                compactPlaylistBody
            }
        }
        .lumaContentReveal(isReady: !isLoadingSkeleton)
        .overlay { playlistFailurePage }
        .onAppear { songSort = PlaylistSongSort.load(playlistID: playlistId) }
        .lumaSoftTopScrollEdge()
        .lumaStatusBarScrim(isLightPage: atmosphere.isLight)
        .miniPlayerBottomMargin()
        .refreshable { await viewModel?.load(forceRefresh: true) }
        .onChange(of: AppForeground.shared.isVisible) { _, visible in
            refreshGeneratedOnForeground(visible: visible)
        }
        .onDisappear { foregroundRefresh?.cancel() }
        .background {
            AlbumPresentationLifecycle(
                pageID: playlistId,
                onDeparture: { suspendPresentation() },
                onReturn: { await resumePresentation() }
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Generated collections rebuild when the app returns to the foreground.
    private func refreshGeneratedOnForeground(visible: Bool) {
        guard visible, generatedSource != nil, !presentationSuspended else { return }
        foregroundRefresh?.cancel()
        foregroundRefresh = Task { await viewModel?.load(forceRefresh: true) }
    }

    /// Alerts, confirmations and sheets presented from the page itself.
    private func attachingDialogs(to content: some View) -> some View {
        content
            .lumaDestructiveAlert(
                "Remove downloaded playlist?",
                isPresented: $showDeleteAlert,
                message: "The audio files will be deleted from this device."
            ) {
                Task { await viewModel?.deleteDownload() }
            }
            .sheet(item: $songToAddToPlaylist) { picked in
                AddToPlaylistSheet(song: picked)
                    .environment(\.colorScheme, colorScheme)
            }
            .sheet(isPresented: $showAddPlaylistToPlaylist) {
                AddToPlaylistSheet(songs: resolvedSongs(viewModel))
                    .environment(\.colorScheme, colorScheme)
            }
            .sheet(isPresented: $isEditing) {
                playlistEditorSheet
            }
            .deletePlaylistConfirmation(
                playlistName: viewModel?.name ?? initialName,
                isPresented: $showDeletePlaylistConfirm,
                hasDownloads: hasAnyDownloads
            ) { alsoRemoveDownloads in
                Task { await deletePlaylistInPlace(purgeDownloads: alsoRemoveDownloads) }
            }
            .homePinLimitAlert(isPresented: $showPinLimitAlert)
            .sheet(isPresented: $showAddMusic) {
                addMusicSheet
            }
    }

    @ViewBuilder
    private var addMusicSheet: some View {
        if let vm = viewModel, let app = container, let activeServerID = app.serverState.activeServer?.id {
            AddMusicSheet(
                playlistName: vm.name,
                existingTrackIds: resolvedSongs(vm).map(\.id)
            ) { added in
                await AddMusicCommitter.commit(
                    addedSongs: added,
                    playlistId: playlistId,
                    serverId: activeServerID,
                    existingTrackIds: resolvedSongs(vm).map(\.id),
                    currentComment: vm.playlistDetail?.comment ?? "",
                    playlistName: vm.name,
                    container: app,
                    colorExtractor: colorExtractor
                )
                await vm.load()
                coverRefreshID = UUID()
            }
            .environment(colorExtractor)
            .environment(app.artworkImageCache)
            .environment(\.appContainer, app)
            // The page forces its cover's colour scheme; a sheet keeps the system's own.
            .environment(\.colorScheme, colorScheme)
        }
    }

    /// Phone layouts size the hero from the page width; the desktop detail doesn't.
    private func fitHeroHeight(toWidth width: CGFloat) {
        guard !usesDesktopDetail else { return }
        heroHeight = max(520, width * 1.45)
    }

    /// Atmosphere background, hero sizing, colour scheme and navigation chrome.
    private func decoratedChrome(_ content: some View) -> some View {
        content
            .background {
                CoverAtmosphereBackground(
                    top: atmosphere.gradientTop,
                    mid: atmosphere.gradientMid,
                    bottom: atmosphere.gradientBottom,
                    isThemed: atmosphere.isThemed,
                    isLight: atmosphere.isLight
                )
            }
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { fitHeroHeight(toWidth: geometry.size.width) }
                        .onChange(of: geometry.size.width) { _, newWidth in
                            fitHeroHeight(toWidth: newWidth)
                        }
                }
            }
            .lumaContentWidth()
            .environment(\.lumaPlayingAccent, heroIconColor)
            .environment(\.colorScheme, atmosphere.preferredColorScheme ?? colorScheme)
            .chromeAppearance(atmosphere.preferredColorScheme)
            .navigationTitle("")
            .navigationBarTitleDisplayModeInline()
            .toolbarRole(.editor)
            .toolbar { toolbarContent }
            // Transparent nav bar so the cover floats under it; adapt status-bar style to cover
            // lightness (black icons on a light cover — toolbarColorScheme alone is ignored when hidden).
            .lumaImmersiveStatusBar(colorScheme: atmosphere.preferredColorScheme)
    }

    /// Changes with the active account and with connectivity, so the list reloads
    /// from the right source when NWPathMonitor flips isOnline.
    private var connectivityTaskID: String {
        let accountKey = container?.serverState.activeServer?.id.uuidString ?? ""
        let reachable = container?.serverState.canUseServer == true
        return "\(accountKey):\(reachable)"
    }

    var body: some View {
        playlistPresentation
        .appEntityIdentifier(onscreenEntityIdentifier)
        // Same pattern as PlaylistDetailMacOS: reload whenever account or connectivity changes.
        .task(id: connectivityTaskID) { await prepareModelAndLoad() }
        .onChange(of: fallbackKey, initial: true) { _, key in loadDownloadedFallback(key) }
        .onReceive(NotificationCenter.default.publisher(for: .lumaDownloadCompleted)) { _ in
            loadDownloadedFallback(fallbackKey)
        }
        .task(id: themeTaskKey) { await sampleCoverTheme() }
        .task(id: coverRefreshID) { resolveCoverGradient() }
        .lumaZoomTransition(sourceID: zoomSourceKey, in: zoomScope)
    }

    /// Creates the view model for the active account (again after an account switch)
    /// and loads it, unless the page is already leaving.
    private func prepareModelAndLoad() async {
        guard let app = container, !presentationSuspended else { return }
        let accountID = app.serverState.activeServer?.id
        if viewModel == nil || viewModelAccountID != accountID {
            viewModel = PlaylistDetailViewModel(
                playlistId: playlistId,
                libraryService: app.libraryService,
                downloadService: app.downloadService,
                playlistService: app.playlistService,
                toastService: app.toastService,
                serverState: app.serverState,
                generatedSource: generatedSource,
                generatedLoader: { @MainActor @Sendable force in
                    await generatedSource?.snapshot(in: app, forceRefresh: force)
                }
            )
            viewModelAccountID = app.serverState.activeServer?.id
        }
        // A departure may arrive right as the first model is created. Pass the gate
        // on to that model rather than loading a page that is already leaving.
        if presentationSuspended {
            viewModel?.suspendPendingLoad()
            return
        }
        await viewModel?.load()
    }

    /// Photo and server covers theme the page from their dominant colour. Generated
    /// pages and user-picked gradients are themed from their spec instead (see
    /// `resolveCoverGradient`), so the gradient and the body stay coherent.
    private func sampleCoverTheme() async {
        guard generatedSource == nil, !presentationSuspended, gradientSpec == nil else { return }
        let sampledID = effectiveCoverArtId
        let known = colorExtractor.dominantColor(for: sampledID, image: nil)
        guard known == .clear else {
            dominantColor = known
            return
        }
        await loadDominantColor(coverArtId: sampledID)
    }

    /// Resolves the gradient the hero is drawn from. A user-picked gradient renders
    /// the hero crisp from its spec (the JPEG remains what cards and other devices
    /// show) and themes the body from the spec's boosted base colour, with no JPEG
    /// sampling. Runs again after an edit bumps `coverRefreshID`; with no picked
    /// gradient the photo path keeps using the extractor.
    private func resolveCoverGradient() {
        guard !presentationSuspended else { return }
        if let generatedSource {
            let mix = generatedSource.mixKind ?? .essentials
            dominantColor = Self.generatedPageTint
            gradientSpec = PlaylistGradientSpec(shape: .mesh, baseColor: Color(hex: mix.gradientHexes.top))
            return
        }
        guard let container, let activeServerID = container.serverState.activeServer?.id else {
            gradientSpec = nil
            return
        }
        let coverStore = PlaylistCoverStore(modelContainer: container.modelContainer)
        let stored = coverStore.choice(playlistId: playlistId, serverId: activeServerID)
        let pickedSpec = stored?.isUserPicked == true ? stored?.spec : nil
        gradientSpec = pickedSpec
        if let pickedSpec {
            withAnimation(LumaAnimation.theme) { dominantColor = pickedSpec.baseColor }
        }
    }

    /// Called by the UIKit transition lifecycle before the interactive pop snapshot
    /// is taken. Cancel view-owned work and invalidate any in-flight playlist load.
    private func suspendPresentation() {
        presentationSuspended = true
        foregroundRefresh?.cancel()
        viewModel?.suspendPendingLoad()
    }

    /// Called only after a real return (push-over or cancelled swipe) has settled.
    private func resumePresentation() async {
        presentationSuspended = false
        await viewModel?.resumePendingLoadIfNeeded()
    }
}
