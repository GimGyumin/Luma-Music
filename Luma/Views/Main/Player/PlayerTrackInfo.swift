// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import SwiftUI
import SwiftData
import SwiftSonic
import OSLog

import AVKit
import AVFoundation

// MARK: - Top-bar favorite

/// Identity aliases are needed to recognize legacy/current favorite IDs, but the lookup
/// reads SwiftData and can repair aliases. Keep it out of `body`: resolve once in a
/// `.task(id:)`, then compare against the already-observed favorite rows.
@MainActor
private func favoriteLookupKey(
    for state: PlayerState,
    container: AppContainer?,
    records: [FavoriteRecord]
) -> String {
    let server = container?.serverState.activeServer?.id.uuidString ?? "none"
    let account = container?.serverState.accountRevision ?? 0
    let song = state.currentTrack?.id ?? "none"
    let identity = container?.mediaIdentityService.identityRevision ?? 0
    return "\(server)|\(account)|\(song)|\(identity)|\(records.count)"
}

@MainActor
private func loadFavoriteCandidateIDs(
    for state: PlayerState,
    container: AppContainer?
) async -> Set<String> {
    guard !Task.isCancelled,
          let container,
          let serverId = container.serverState.activeServer?.id,
          let songId = state.currentTrack?.id else { return [] }
    let ids = await container.mediaIdentityService.candidateRemoteIDsInBackground(
        for: songId, serverId: serverId, entityType: .song
    )
    guard !Task.isCancelled,
          state.currentTrack?.id == songId,
          container.serverState.activeServer?.id == serverId else { return [] }
    return Set(ids)
}

@MainActor
private func containsFavorite(candidateIDs: Set<String>, in records: [FavoriteRecord]) -> Bool {
    records.contains { candidateIDs.contains($0.itemId) }
}

// MARK: - Lyrics translate control

struct LyricsTranslateButton: View {
    @Bindable var lyricsViewModel: LyricsViewModel
    let contentColor: Color
    let glassTint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var translationToggleAnimation: Animation {
        reduceMotion
            ? .easeInOut(duration: 0.01)
            : .easeInOut(duration: 0.38)
    }

    /// The glyph turns accent-coloured while the translation is on screen.
    private var glyphInk: Color {
        lyricsViewModel.isShowingTranslation ? LumaColors.accent : contentColor
    }

    var body: some View {
        if lyricsViewModel.isTranslating {
            ProgressView()
                .tint(contentColor)
                .controlSize(ControlSize.small)
                .frame(width: 44, height: 44)
                .contentShape(.circle)
                .padding(.all, LumaSpacing.s)
        } else {
            Button(action: cycleTranslation) {
                Image(systemName: "translate")
                    .font(.system(size: 15, weight: .semibold, design: .default))
                    .foregroundStyle(glyphInk)
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .padding(.all, LumaSpacing.s)
            .buttonStyle(.plain)
            .accessibilityLabel(
                lyricsViewModel.isShowingTranslation
                    ? "Hide translation"
                    : "Translate lyrics"
            )
        }
    }

    /// Hides a visible translation, re-shows a stored one, or requests a new one.
    private func cycleTranslation() {
        HapticFeedback.light.trigger()
        guard !lyricsViewModel.isShowingTranslation else {
            withAnimation(translationToggleAnimation) {
                lyricsViewModel.clearTranslation()
            }
            return
        }
        guard !lyricsViewModel.hasStoredTranslation else {
            withAnimation(translationToggleAnimation) {
                lyricsViewModel.revealTranslation()
            }
            return
        }
        Task { await lyricsViewModel.translateCurrentLyrics() }
    }
}

// MARK: - Track info section

enum TrackInfoLayout {
    case standard
    /// Wide iPad / desktop player column: larger Apple Music–style title block.
    case widePlayer
    case iPadPlayer
    case miniPlayer
    case lyricsHeader
    case phoneLandscape
    case immersivePortrait
}

struct TrackInfoSection: View {
    let playerState: PlayerState
    let container: AppContainer?
    let contentColor: Color
    let secondaryContentColor: Color
    let glassTint: Color
    var layout: TrackInfoLayout = .standard
    var showLyrics: Bool = false
    var showsTranslateBelowMenu: Bool = false
    var showsCoverThumbnail: Bool = true
    var showsFavoriteStar: Bool = true
    var refinedLandscape: Bool = false
    var refinedLandscapeTitleOffset: CGFloat = 0
    var lyricsViewModel: LyricsViewModel?
    /// Active favorite ink from the player's semantic palette (artwork accent);
    /// nil keeps the app accent.
    var favoriteActiveColor: Color?

    @Query private var favoriteRows: [FavoriteRecord]
    @Query private var downloadedMatches: [DownloadedTrack]
    @State private var favoriteCandidateIDs: Set<String> = []
    private let downloadTargetID: String
    private let downloadRequiresOriginal: Bool
    @Environment(ArtworkImageCache.self) private var artworkCache
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var playlistCandidate: DisplayableSong?
    @State private var showSongInfo = false
    @State private var isDownloading = false

    init(
        playerState: PlayerState,
        container: AppContainer?,
        contentColor: Color,
        secondaryContentColor: Color,
        glassTint: Color,
        layout: TrackInfoLayout = .standard,
        showLyrics: Bool = false,
        showsTranslateBelowMenu: Bool = false,
        showsCoverThumbnail: Bool = true,
        showsFavoriteStar: Bool = true,
        refinedLandscape: Bool = false,
        refinedLandscapeTitleOffset: CGFloat = 0,
        lyricsViewModel: LyricsViewModel? = nil,
        favoriteActiveColor: Color? = nil
    ) {
        self.playerState = playerState
        self.container = container
        self.contentColor = contentColor
        self.secondaryContentColor = secondaryContentColor
        self.glassTint = glassTint
        self.layout = layout
        self.showLyrics = showLyrics
        self.showsTranslateBelowMenu = showsTranslateBelowMenu
        self.showsCoverThumbnail = showsCoverThumbnail
        self.showsFavoriteStar = showsFavoriteStar
        self.refinedLandscape = refinedLandscape
        self.refinedLandscapeTitleOffset = refinedLandscapeTitleOffset
        self.lyricsViewModel = lyricsViewModel
        self.favoriteActiveColor = favoriteActiveColor
        let currentSongID = playerState.currentTrack?.id ?? ""
        let sid = container?.serverState.activeServer?.id ?? UUID()
        let type = FavoriteType.song.rawValue
        _favoriteRows = Query(filter: #Predicate<FavoriteRecord> {
            $0.serverId == sid && $0.itemType == type
        })
        let preferredDownload: DisplayableSong? = {
            guard container?.streamingSettings.preferDolbyAtmosDownload == true,
                  let track = playerState.currentTrack else { return nil }
            return AtmosVariantCatalogue.isAtmos(track) ? track
                : container?.libraryIndexService.preferredAtmosSong(for: track, serverId: sid)
        }()
        let targetID = preferredDownload?.id ?? currentSongID
        downloadTargetID = targetID
        downloadRequiresOriginal = preferredDownload != nil
        _downloadedMatches = Query(filter: #Predicate<DownloadedTrack> {
            $0.serverId == sid && $0.songId == targetID
        })
    }

    /// Matches the current song's known IDs, or just its own ID until the aliases resolve.
    private var isCurrentFavorite: Bool {
        let candidates = favoriteCandidateIDs.isEmpty
            ? Set([playerState.currentTrack?.id].compactMap { $0 })
            : favoriteCandidateIDs
        return containsFavorite(candidateIDs: candidates, in: favoriteRows)
    }
    private var isDownloaded: Bool {
        downloadedMatches.contains { !downloadRequiresOriginal || $0.isOriginalAudio == true }
    }
    private var isOnline: Bool { container?.serverState.isOnline == true }
    private var isLyricsHeader: Bool { layout == .lyricsHeader }
    @ScaledMetric(relativeTo: .title3) private var landscapeTitleSize = 18.0
    @ScaledMetric(relativeTo: .headline) private var landscapeArtistSize = 18.0

    private var artistFont: Font {
        if refinedLandscape { return .system(size: landscapeArtistSize) }
        if layout == .immersivePortrait { return .lumaImmersivePlayerArtist }
        if layout == .phoneLandscape { return .title3 }
        return .callout
    }

    private var titleFont: Font {
        if refinedLandscape { return .system(size: landscapeTitleSize, weight: .semibold) }
        if layout == .immersivePortrait { return .lumaImmersivePlayerTitle }
        if layout == .phoneLandscape { return .title2.bold() }
        if layout == .iPadPlayer { return .headline }
        if layout == .widePlayer { return .title.weight(.semibold) }
        return isLyricsHeader ? .headline : .title2.weight(.semibold)
    }

    /// Title text in the layout's font and ink, before any line handling.
    private var styledTitle: some View {
        Text(titleText)
            .font(titleFont)
            .foregroundStyle(contentColor)
    }

    @ViewBuilder
    private var titleView: some View {
        if typeSize.isAccessibilitySize {
            styledTitle
                .fixedSize(horizontal: false, vertical: true)
        } else if refinedLandscape {
            ViewThatFits(in: .horizontal) {
                styledTitle
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                MarqueeText(text: titleText, font: titleFont, color: contentColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .offset(y: refinedLandscapeTitleOffset)
        } else {
            // iPad and wide players scroll an overflowing title too, as Music does on
            // iPadOS, instead of cutting it to "…" before the star/ellipsis row.
            MarqueeText(text: titleText, font: titleFont, color: contentColor)
        }
    }
    private static let collapsedCoverSize: CGFloat = 64
    private var actionButtonSize: CGFloat { 44 }
    private var titleText: String {
        let title = playerState.isLiveStream ? playerState.currentRadio?.name : playerState.currentTrack?.shownTitle
        return title ?? String(localized: "Not Playing", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    private var coverArtId: String? {
        if playerState.isLiveStream {
            return playerState.currentRadio?.id
        }
        return container?.playbackCoverId(for: playerState.currentTrack)
            ?? playerState.currentTrack?.effectiveCoverArtId
    }

    var body: some View {
        Group {
            if layout == .miniPlayer {
                trackActions
            } else {
                trackContent
            }
        }
        .sheet(item: $playlistCandidate) { song in
            AddToPlaylistSheet(song: song)
                .environment(artworkCache)
        }
        .sheet(isPresented: $showSongInfo) {
            if let track = playerState.currentTrack {
                SongInfoSheet(song: track, lyricsLines: songInfoLyricsLines)
            }
        }
        // This section now keeps its identity across track changes so the title
        // can animate; reset the per-track sheet state explicitly.
        .onChange(of: playerState.currentTrack?.id) { _, _ in
            showSongInfo = false
            playlistCandidate = nil
            isDownloading = false
        }
        .task(id: playerState.currentTrack?.id) { await refreshDownloadState() }
        .task(id: favoriteLookupKey(for: playerState, container: container, records: favoriteRows)) {
            let candidates = await loadFavoriteCandidateIDs(for: playerState, container: container)
            guard !Task.isCancelled else { return }
            favoriteCandidateIDs = candidates
        }
    }

    /// Clears the spinner, then asks the download service whether this song is mid-download.
    private func refreshDownloadState() async {
        isDownloading = false
        guard let track = playerState.currentTrack,
              let activeServerID = container?.serverState.activeServer?.id,
              let downloader = container?.downloadService else { return }
        isDownloading = await downloader.isDownloading(songId: track.id, serverId: activeServerID)
    }

    private var trackContent: some View {
        let spacing = refinedLandscape ? LumaSpacing.s : LumaSpacing.m
        let trackLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: .center, spacing: spacing))
        return trackLayout {
            if isLyricsHeader, showsCoverThumbnail, !typeSize.isAccessibilitySize {
                lyricsCoverThumbnail
            }

            VStack(alignment: .leading, spacing: layout == .immersivePortrait ? 0
                    : (isLyricsHeader ? 2 : (layout == .widePlayer ? 3 : (layout == .phoneLandscape ? 2 : LumaSpacing.xs)))) {
                titleView

                if playerState.currentTrack != nil || playerState.isLiveStream {
                    if playerState.isPlaybackAvailable {
                        if playerState.isLiveStream {
                            subtitleStyle(Text("Live Radio"), font: artistFont)
                        } else if let artist = playerState.currentTrack?.shownArtist {
                            artistNavigationMenu(artist)
                        }
                    } else {
                        subtitleStyle(Label("Reconnect to resume", systemImage: "wifi.slash"), font: .callout)
                    }

                    if let classical = playerState.currentTrack?.classicalSubtitle {
                        Text(classical)
                            .font(isLyricsHeader ? .caption : .footnote)
                            .foregroundStyle(secondaryContentColor.opacity(0.9))
                            .lineLimit(2)
                    }
                }
            }
            .frame(minWidth: .zero, maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .modifier(
                TrackTextSwipeTransition(
                    playerState: playerState,
                    enabled: !playerState.isLiveStream
                        && playerState.currentTrack != nil
                        && playerState.isPlaybackAvailable,
                    onNext: { skipTrack(forward: true) },
                    onPrevious: { skipTrack(forward: false) }
                )
            )

            if playerState.currentTrack != nil || playerState.isLiveStream {
                trackActions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Secondary line styling shared by the artist, radio and offline labels.
    private func subtitleStyle<Content: View>(_ content: Content, font: Font) -> some View {
        content
            .font(font)
            .foregroundStyle(secondaryContentColor)
            .lineLimit(1)
    }

    /// Swiping the title block moves through the queue like the transport buttons.
    private func skipTrack(forward: Bool) {
        Task {
            guard let player = container?.playerService else { return }
            if forward {
                try? await player.skipToNext()
            } else {
                try? await player.skipToPrevious()
            }
        }
    }

    private var trackActions: some View {
        HStack(spacing: refinedLandscape || layout == .standard || layout == .immersivePortrait || layout == .iPadPlayer || isLyricsHeader ? LumaSpacing.xs : LumaSpacing.m) {
            if !playerState.isLiveStream, showsFavoriteStar, layout != .miniPlayer {
                favoriteStarButton
            }

            if layout != .miniPlayer, showsTranslateBelowMenu,
               let lyricsVM = lyricsViewModel,
               Self.shouldShowLyricsTranslate(lyricsVM) {
                LyricsTranslateButton(
                    lyricsViewModel: lyricsVM,
                    contentColor: contentColor,
                    glassTint: glassTint
                )
            }

            StablePlayerMenu(key: trackMenuKey) {
                trackMenuItems
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: menuGlyphSize, weight: layout == .immersivePortrait ? .regular
                          : (layout == .miniPlayer ? .semibold : .bold)))
                    .foregroundStyle(contentColor)
                    .frame(width: actionButtonSize, height: actionButtonSize)
                    .contentShape(Rectangle())
            }
            .equatable()
            .tint(contentColor)
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .disabled(layout == .miniPlayer && playerState.currentTrack == nil && !playerState.isLiveStream)
            .accessibilityLabel(Text("More options"))
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.trailing, layout == .standard ? 10 : 0)
    }

    private var menuGlyphSize: CGFloat {
        if layout == .immersivePortrait || isLyricsHeader { return ImmersivePlayerMetrics.menuGlyph }
        if layout == .widePlayer { return 18 }
        return 17
    }

    private enum TrackMenuItem: CaseIterable, Hashable {
        case quickActions, addToPlaylist, beforeStation, station, afterStation
        case goToAlbum, goToArtist, credits, shareLyrics
    }

    /// Everything the "More" menu shows. The menu is rebuilt only when one of these
    /// changes, so playback and background colour updates leave an open menu alone.
    private var trackMenuKey: [String] {
        let track = playerState.currentTrack
        return [
            track?.id ?? "", track?.title ?? "", track?.artist ?? "", track?.albumId ?? "",
            "\(playerState.isLiveStream)", "\(isCurrentFavorite)", "\(isDownloaded)", "\(isDownloading)", "\(isOnline)",
            "\(container?.serverState.activeServer != nil)", "\(showLyrics && lyricsShareText != nil)",
            "\(layout)", "\(contentColor)",
        ]
    }

    @ViewBuilder
    private var trackMenuItems: some View {
        Group {
            if playerState.isLiveStream {
                Button {
                    Task { await triggerSmartShuffle() }
                } label: {
                    Label(String(localized: "Smart Shuffle", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "dot.radiowaves.left.and.right")
                }
            } else {
                let order = TrackMenuItem.allCases
                ForEach(layout == .miniPlayer ? Array(order.reversed()) : order, id: \.self) { item in
                    trackMenuItem(item)
                }
            }
        }
        .tint(.primary)
    }

    @ViewBuilder
    private func trackMenuItem(_ item: TrackMenuItem) -> some View {
        switch item {
        case .quickActions:
            ControlGroup {
                if layout == .miniPlayer {
                    shareTrackAction
                    favoriteAction
                    downloadAction
                } else {
                    downloadAction
                    favoriteAction
                    shareTrackAction
                }
            }
        case .addToPlaylist:
            Button {
                playlistCandidate = playerState.currentTrack
            } label: {
                DestinationMenuLabel.addToPlaylist(systemImage: "text.badge.plus")
            }
            .disabled(container?.serverState.activeServer == nil || playerState.currentTrack == nil)
        case .beforeStation, .afterStation:
            Divider()
        case .station:
            Button {
                Task { await triggerSmartShuffle() }
            } label: {
                Label(String(localized: "Create Station", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "dot.radiowaves.left.and.right")
            }
        case .goToAlbum:
            goToAlbumAction
        case .goToArtist:
            goToArtistAction
        case .credits:
            Button {
                showSongInfo = true
            } label: {
                DestinationMenuLabel(
                    title: String(localized: "View Credits", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    subtitle: playerState.currentTrack?.shownTitle,
                    systemImage: "info.circle"
                )
            }
            .disabled(playerState.currentTrack == nil)
        case .shareLyrics:
            if showLyrics, let lyricsShareText {
                ShareLink(item: lyricsShareText) {
                    Label(String(localized: "Share Lyrics", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "quote.bubble")
                }
            }
        }
    }

    @ViewBuilder
    private var downloadAction: some View {
        if isDownloading {
            Button {} label: {
                Label(String(localized: "Downloading…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "arrow.down.circle")
            }
            .disabled(isDownloading)
        } else if isDownloaded {
            Button(role: .destructive, action: removeDownload) {
                Label(String(localized: "Remove Download", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "arrow.down.circle.fill")
            }
        } else {
            Button(action: downloadCurrentTrack) {
                Label(String(localized: "Download", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "arrow.down.circle")
            }
            .disabled(!canStartDownload)
        }
    }

    private var canStartDownload: Bool {
        isOnline && playerState.currentTrack != nil
    }

    private var favoriteAction: some View {
        Button(action: toggleFavorite) {
            Label(
                isCurrentFavorite
                    ? String(localized: "Remove from Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                    : String(localized: "Add to Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                systemImage: isCurrentFavorite ? "star.slash" : "star"
            )
        }
        .disabled(container?.serverState.activeServer == nil || playerState.currentTrack == nil)
    }

    @ViewBuilder
    private var shareTrackAction: some View {
        if let track = playerState.currentTrack {
            LumaShareButton(itemID: track.id) { ShareSettings.shared.makeOptions(trackTitle: track.title) }
        }
    }

    @ViewBuilder
    private var lyricsCoverThumbnail: some View {
        let size = Self.collapsedCoverSize
        Group {
            if let artworkID = coverArtId {
                CoverArtView(
                    id: artworkID,
                    size: 160,
                    contentMode: .fill,
                    isPlaybackCover: true
                )
            } else {
                MusicPlaceholderArtwork()
            }
        }
        .frame(width: size, height: size)
        .lumaCoverStyle(cornerRadius: LumaCornerRadius.standard)
        .accessibilityHidden(true)
    }

    private var songInfoLyricsLines: [String] {
        guard let lyricsViewModel else { return [] }
        switch lyricsViewModel.state {
        case .loaded(let lyrics):
            return lyrics.line.map(\.value).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        default:
            return []
        }
    }

    private static func shouldShowLyricsTranslate(_ lyricsVM: LyricsViewModel) -> Bool {
        lyricsVM.canShowLyricLayers(translationEnabled: LyricsTranslationSettings.shared.isTranslationEnabled)
    }

    private var trackShareText: String {
        let title = playerState.currentTrack?.title ?? ""
        let artist = playerState.currentTrack?.artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if artist.isEmpty { return title }
        return "\(title) — \(artist)"
    }

    private var lyricsShareText: String? {
        let lines = songInfoLyricsLines
        guard !lines.isEmpty else { return nil }
        return trackShareText + "\n\n" + lines.joined(separator: "\n")
    }

    private func toggleFavorite() {
        HapticFeedback.light.trigger()
        let wasFavorite = isCurrentFavorite
        let targetSongID = playerState.currentTrack?.id ?? ""
        guard !targetSongID.isEmpty else { return }
        Task {
            guard let container else { return }
            do {
                if wasFavorite {
                    try await container.favoritesService.unstar(itemType: .song, itemId: targetSongID)
                } else {
                    try await container.favoritesService.star(itemType: .song, itemId: targetSongID)
                }
            } catch {
                container.toastService.showError(error.localizedDescription)
            }
        }
    }

    private var favoriteStarButton: some View {
        Button {
            toggleFavorite()
        } label: {
            Image(systemName: isCurrentFavorite ? "star.fill" : "star")
                .font(.system(size: layout == .immersivePortrait || isLyricsHeader
                      ? ImmersivePlayerMetrics.favoriteGlyph
                      : (layout == .widePlayer || layout == .iPadPlayer || refinedLandscape ? 22 : 17), weight: isLyricsHeader ? .regular : .semibold))
                .foregroundStyle(isCurrentFavorite ? (favoriteActiveColor ?? LumaColors.accent) : contentColor)
                .frame(width: actionButtonSize, height: actionButtonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(container?.serverState.activeServer == nil || playerState.currentTrack == nil)
        .accessibilityLabel(
            isCurrentFavorite
                ? String(localized: "Remove from Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                : String(localized: "Add to Favorites", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        )
        .accessibilityAddTraits(isCurrentFavorite ? .isSelected : [])
    }

    private func downloadCurrentTrack() {
        guard let track = playerState.currentTrack,
              let serverId = container?.serverState.activeServer?.id else { return }
        guard let downloadService = container?.downloadService else { return }
        isDownloading = true
        HapticFeedback.light.trigger()
        Task {
            defer { isDownloading = false }
            do {
                if let variant = await container?.mediaResolver.preferredAtmosDownloadSong(for: track, serverId: serverId) {
                    try await downloadService.downloadOriginal(song: variant.asSong(), serverId: serverId)
                    container?.toastService.showSuccess(String(localized: "Downloaded in Dolby Atmos", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                } else {
                    try await downloadService.download(song: track.asSong(), serverId: serverId)
                }
            } catch {
                container?.toastService.showError(error.localizedDescription)
            }
        }
    }

    private func removeDownload() {
        guard let activeServerID = container?.serverState.activeServer?.id,
              let downloader = container?.downloadService else { return }
        let songID = downloadTargetID
        HapticFeedback.light.trigger()
        Task {
            do {
                try await downloader.remove(songId: songID, serverId: activeServerID)
            } catch {
                container?.toastService.showError(error.localizedDescription)
            }
        }
    }

    private func artistNavigationMenu(_ artist: String) -> some View {
        Menu {
            destinationMenuItems
        } label: {
            subtitleStyle(Text(artist), font: artistFont)
                .truncationMode(.tail)
        }
        .tint(.primary)
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel(artist)
        .accessibilityHint(String(localized: "Go to album or artist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }

    @ViewBuilder
    private var destinationMenuItems: some View {
        goToAlbumAction
        goToArtistAction
    }

    private var goToAlbumAction: some View {
        Button(action: goToAlbum) {
            DestinationMenuLabel(
                title: String(localized: "Go to Album", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                subtitle: playerState.currentTrack?.shownAlbumName,
                systemImage: "square.stack"
            )
        }
        .disabled(playerState.currentTrack?.albumId == nil)
    }

    private var goToArtistAction: some View {
        Button(action: showArtist) {
            DestinationMenuLabel(
                title: String(localized: "Go to Artist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                subtitle: playerState.currentTrack?.shownArtist,
                systemImage: "music.mic"
            )
        }
        .disabled(playerState.currentTrack?.artist == nil)
    }

    private func goToAlbum() {
        guard let track = playerState.currentTrack, track.albumId != nil else { return }
        postNavigateToAlbum(track: track)
    }

    /// Opens the artist directly when the track carries an artist ID; otherwise looks the
    /// artist up by name and opens the first match.
    private func showArtist() {
        guard let track = playerState.currentTrack else { return }
        guard track.artistId == nil else {
            postNavigateToArtist(track: track)
            return
        }
        guard let artistName = track.artist else { return }
        Task { await openArtist(named: artistName) }
    }

    private func openArtist(named artistName: String) async {
        guard let library = container?.libraryService,
              let searchResult = try? await library.search(artistName),
              let firstArtist = searchResult.artist?.first else { return }
        postNavigateToArtist(artistId: firstArtist.id, artistName: firstArtist.name, coverArtId: firstArtist.coverArt)
    }

    private func triggerSmartShuffle() async {
        guard let container else { return }
        do {
            try await container.playerService.playSmartShuffle()
        } catch {
            container.toastService.showError(smartShuffleErrorMessage(from: error))
        }
    }

    private func smartShuffleErrorMessage(from error: Error) -> String {
        guard case LumaError.smartShuffleEmpty = error else {
            return String(localized: "Couldn’t start Smart Shuffle. Try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        return String(localized: "Smart Shuffle needs more music. Play or download more songs first.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }
}

/// A menu that redraws only when its key changes.
private struct StablePlayerMenu<Items: View, MenuLabel: View>: View, Equatable {
    let key: [String]
    @ViewBuilder let items: () -> Items
    @ViewBuilder let label: () -> MenuLabel

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.key == rhs.key
    }

    var body: some View {
        Menu { items() } label: { label() }
    }
}
