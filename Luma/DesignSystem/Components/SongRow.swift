// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import OSLog
import AppIntents

/// Standard track cell for album and playlist detail screens.
///
/// - `showCoverArt`: show a 44pt thumbnail (useful in playlist context where tracks
///   may come from different albums). Default `false` for album tracks.
struct SongRow: View {
    let song: DisplayableSong
    let index: Int
    var showCoverArt = false
    /// Show the artist as the subtitle. Default true; pass false where the artist is implied (e.g. the artist
    /// detail page) so the row isn't redundant.
    var showArtist = true
    var reservesArtistSpace = false
    var isFavorite = false
    var titleColor = Color.primary
    var secondaryColor = Color.secondary
    let onDownload, onRemoveDownload: (() -> Void)?
    var isDownloading = false
    var onRemoveFromPlaylist: (() -> Void)?
    var onAddToPlaylist: ((DisplayableSong) -> Void)?
    /// Show an ellipsis in place of the track duration (album detail keeps durations in its
    /// footer instead of per-row).
    var showsEllipsisInsteadOfDuration: Bool = false
    private var showsWideAlbumControls = false
    var coverPlaceholderTint: Color?
    var accessoryColor: Color?
    var albumDownloadActivity: AlbumTrackDownloadActivity?

    @Environment(\.appContainer) private var container
    var onPlay: (() -> Void)? = nil
    @State private var isPinLimitAlertShown = false
    @State private var creditsSong: DisplayableSong?
    /// The server cannot be used and the device holds no copy: the row stays, dimmed.
    @State private var isUnplayable = false

    /// Below full strength enough to read as unavailable, as in Music.
    private static let unplayableOpacity = 0.35

    /// Looked up only for rows that would need the server while it cannot be used.
    private var needsMissingServer: Bool {
        !song.isDownloaded && container?.serverState.canUseServer == false
    }

    init(song: DisplayableSong, index: Int, showCoverArt: Bool = false, showArtist: Bool = true, isFavorite: Bool = false, titleColor: Color = .primary, secondaryColor: Color = .secondary, onDownload: (() -> Void)? = nil, onRemoveDownload: (() -> Void)? = nil, isDownloading: Bool = false, onRemoveFromPlaylist: (() -> Void)? = nil, onAddToPlaylist: ((DisplayableSong) -> Void)? = nil, showsEllipsisInsteadOfDuration: Bool = false, coverPlaceholderTint: Color? = nil, accessoryColor: Color? = nil, onPlay: (() -> Void)? = nil) {
        self.onPlay = onPlay
        self.coverPlaceholderTint = coverPlaceholderTint
        self.accessoryColor = accessoryColor
        self.song = song
        self.index = index
        self.showCoverArt = showCoverArt
        self.showArtist = showArtist
        self.isFavorite = isFavorite
        self.titleColor = titleColor
        self.secondaryColor = secondaryColor
        self.onDownload = onDownload
        self.onRemoveDownload = onRemoveDownload
        self.isDownloading = isDownloading
        self.onRemoveFromPlaylist = onRemoveFromPlaylist
        self.onAddToPlaylist = onAddToPlaylist
        self.showsEllipsisInsteadOfDuration = showsEllipsisInsteadOfDuration
    }

    func reservingArtistSpace(showingDuration: Bool = false) -> Self {
        var row = self
        row.reservesArtistSpace = true
        row.showsEllipsisInsteadOfDuration = true
        row.showsWideAlbumControls = showingDuration
        return row
    }

    func withAlbumDownloadActivity(_ activity: AlbumTrackDownloadActivity?) -> Self {
        var row = self
        row.albumDownloadActivity = activity
        return row
    }

    private var contentOpacity: Double { isUnplayable ? Self.unplayableOpacity : 1 }

    private var showsMoreMenu: Bool {
        showsEllipsisInsteadOfDuration
    }

    private var artistText: String? {
        guard showArtist, let value = song.shownArtist?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private var hasAlbumSubtitle: Bool { reservesArtistSpace && artistText != nil }
    private var rowAlignment: VerticalAlignment { hasAlbumSubtitle && !showsWideAlbumControls ? .top : .center }

    private var isOnline: Bool { container?.serverState.isOnline == true }

    /// Whether `song` is the playing track. Album rows (`matchesAlbumVariants`) also light up for
    /// the Atmos variant of the same recording. Only the now-playing leaf views call this, so a
    /// track change or play/pause does not re-render every row's body.
    static func isCurrentTrack(_ song: DisplayableSong, current: DisplayableSong?, matchesAlbumVariants: Bool) -> Bool {
        guard let current else { return false }
        if current.id == song.id { return true }
        guard matchesAlbumVariants, let album = song.albumId, current.albumId == album,
              !AtmosVariantCatalogue.isAtmos(song) else { return false }
        return AtmosVariantCatalogue.compatible(song, current)
    }

    var body: some View {
        HStack(alignment: rowAlignment, spacing: LumaSpacing.s) {
            if let onPlay {
                leadingContent
                    .opacity(contentOpacity)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onPlay)
                    .accessibilityHidden(true)
                Button(action: onPlay) { trackContent.opacity(contentOpacity) }
                    .buttonStyle(.plain)
                    .modifier(SongRowNowPlayingAccessibilityValue(song: song, matchesAlbumVariants: reservesArtistSpace))
                    .accessibilityHint(isUnplayable
                        ? String(localized: "Not available offline", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                        : String(localized: "Play", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            } else {
                leadingContent.opacity(contentOpacity)
                trackContent.opacity(contentOpacity)
            }

            HStack(spacing: LumaSpacing.s) {
                downloadStatus
                if showsDuration {
                    Text(formattedDuration)
                        .font(showsWideAlbumControls ? .subheadline : .lumaCaption)
                        .foregroundStyle(secondaryColor)
                        .monospacedDigit()
                        .fixedSize(horizontal: showsWideAlbumControls, vertical: false)
                }
                if showsMoreMenu {
                    Menu { songMenu } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(accessoryColor ?? titleColor)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .tint(titleColor)
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel(String(localized: "More", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                }
            }
        }
        .padding(.vertical, showsWideAlbumControls ? LumaSpacing.xs : (hasAlbumSubtitle ? LumaSpacing.l : LumaSpacing.s))
        .contentShape(Rectangle())
        // Pin and favorite menu state come from the shared `LibraryMembershipStore` through leaf
        // views, so no per-row SwiftData lookup runs as rows scroll in.
        .musicShareDraggable(itemID: song.id, title: song.title)
        .contextMenu {
            // Keep the row menu neutral instead of inheriting the app's blue accent.
            // Album pages use the same control on a tinted background, where the
            // accent-tinted labels read as a blue menu.
            Group { songMenu }
                .tint(.primary)
                .foregroundStyle(.primary)
        } preview: {
            SongContextPreview(coverImage: container?.artworkImageCache.cachedImage(for: song.effectiveCoverArtId, tier: .thumb),
                               song: song)
                .lumaPreviewEnvironment(container)
        }
        .homePinLimitAlert(isPresented: $isPinLimitAlertShown)
        .songCreditsSheet($creditsSong)
        .appEntityIdentifier(songEntityIdentifier)
        .task(id: needsMissingServer) {
            isUnplayable = needsMissingServer && container?.isUnplayable(song) == true
        }
    }

    /// Keep the live indicator outside the playback button's label hierarchy.
    @ViewBuilder
    private var leadingContent: some View {
        if !showCoverArt {
            trackNumberColumn
        } else {
            coverThumbnail
        }
    }

    private var coverThumbnail: some View {
        CoverArtCard(id: song.effectiveCoverArtId, size: 44, placeholderTint: coverPlaceholderTint)
            .overlay {
                // Now-playing equalizer over the thumbnail (with a scrim) for the current track —
                // restores the playing cue lost when rows switched to album thumbnails (showCoverArt).
                SongRowNowPlayingOverlay(song: song, matchesAlbumVariants: reservesArtistSpace)
            }
            .overlay(alignment: .topLeading) { thumbnailFavoriteBadge }
    }

    /// Small white star in the thumbnail's top-left corner for favorited songs.
    @ViewBuilder
    private var thumbnailFavoriteBadge: some View {
        if isFavorite {
            Image(systemName: "star.fill")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white)
                .padding(3)
        }
    }

    private var trackNumberColumn: some View {
        SongRowTrackNumberIndicator(
            song: song,
            position: index,
            albumStyle: reservesArtistSpace,
            favorite: isFavorite,
            primaryTint: titleColor,
            secondaryTint: secondaryColor,
            accentTint: accessoryColor
        )
        .frame(width: 28, alignment: .center)
        .overlay(alignment: .leading) {
            albumFavoriteDot
        }
    }

    /// Album pages mark favorites with a dot just left of the track number.
    @ViewBuilder
    private var albumFavoriteDot: some View {
        if isFavorite, reservesArtistSpace {
            Circle()
                .fill(accessoryColor ?? secondaryColor)
                .frame(width: 5, height: 5)
                .offset(x: -8)
                .accessibilityLabel(String(localized: "Favorite", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
        }
    }

    /// Downloaded / queued state shown before the duration. Album pages supply a richer badge.
    @ViewBuilder
    private var downloadStatus: some View {
        if let albumDownloadActivity {
            AlbumTrackDownloadBadge(activity: albumDownloadActivity, downloaded: song.isDownloaded,
                                    queued: isDownloading, primary: titleColor, secondary: secondaryColor)
        } else if song.isDownloaded {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(secondaryColor)
                .font(.lumaCaption)
        } else if isDownloading {
            ProgressView()
                .scaleEffect(Self.queuedSpinnerScale)
                .frame(width: Self.queuedSpinnerSide, height: Self.queuedSpinnerSide)
        }
    }

    private static let queuedSpinnerScale: CGFloat = 0.7
    private static let queuedSpinnerSide: CGFloat = 16

    /// Wide album layouts always show the duration; elsewhere the ellipsis menu takes its place.
    private var showsDuration: Bool {
        guard song.duration > 0 else { return false }
        return showsWideAlbumControls || !showsEllipsisInsteadOfDuration
    }

    private var formattedDuration: String {
        Duration.seconds(song.duration).formatted(.time(pattern: .minuteSecond))
    }

    private var trackContent: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(song.shownTitle)
                    .font(reservesArtistSpace ? .system(size: 17, weight: .regular) : .lumaCellTitle)
                    .foregroundStyle(titleColor)
                    .lineLimit(reservesArtistSpace ? 2 : 1)
                    .lineSpacing(reservesArtistSpace ? 1 : 0)
                    .fixedSize(horizontal: false, vertical: true)

                if let advisory = song.contentAdvisoryLabel(locale: AppUILanguage.locale) {
                    ContentAdvisoryBadge(label: advisory, tint: secondaryColor)
                }
            }
            if let subtitle = subtitleText {
                Text(subtitle)
                    .font(reservesArtistSpace ? .subheadline : .lumaCaption)
                    .lineLimit(1)
                    .foregroundStyle(secondaryColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Classical work/movement outside album pages, otherwise the artist (when shown).
    private var subtitleText: String? {
        if !reservesArtistSpace, let classical = song.classicalSubtitle { return classical }
        return artistText
    }

    /// Onscreen-awareness identifier for this row. `nil` before iOS 27 or when
    /// no active server is known.
    @MainActor
    private var songEntityIdentifier: EntityIdentifier? {
        if #available(iOS 27.0, macOS 27.0, *) {
            return OnscreenEntityAnnotation.songIdentifier(
                for: song,
                serverId: container?.serverState.activeServer?.id
            )
        }
        return nil
    }

    @ViewBuilder
    private var songMenu: some View {
            ControlGroup {
                SongDownloadMenuAction(song: song, isDownloading: isDownloading, action: onDownload)

                Button {
                    toggleFavorite()
                } label: {
                    FavoriteMembershipReader(itemType: .song, itemId: song.id) { isFavorite in
                        Label(
                            isFavorite ? "Unfavorite" : "Favorite",
                            systemImage: isFavorite ? "star.fill" : "star"
                        )
                    }
                }
                .disabled(!isOnline)

                ContextMenuShareAction(itemID: song.id, text: songShareText)
            }

            Divider()

            Button(action: playSongAlone) {
                Label("Play", systemImage: "play.fill")
            }

            Button {
                enqueue(.next)
            } label: {
                PlayNextAfterCurrentLabel()
            }

            Button {
                enqueue(.last)
            } label: {
                DestinationMenuLabel.addToQueue()
            }

            Divider()

            HomePinMenuButton(
                pin: HomePin(kind: .song, id: song.id, title: song.title,
                             subtitle: song.artist ?? "", coverID: song.coverArtId),
                limitAlertShown: $isPinLimitAlertShown
            )

            Button(action: requestPlaylistAddition) {
                DestinationMenuLabel.addToPlaylist()
            }
            .disabled(!isOnline)

            ViewCreditsButton { creditsSong = song }

            Divider()

            SongGoToMenuItems(song: song, showsAlbum: showCoverArt)

            if let onRemoveFromPlaylist {
                Divider()
                Button(role: .destructive, action: onRemoveFromPlaylist) {
                    Label("Remove from Playlist", systemImage: "minus.circle")
                }
            }

            // Only a song that is actually on disk offers to remove its download.
            if song.isDownloaded, let onRemoveDownload {
                Button(role: .destructive, action: onRemoveDownload) {
                    Label("Remove Download", systemImage: "trash")
                }
            }
    }

    private enum QueuePlacement {
        case next, last
    }

    private func playSongAlone() {
        let track = song
        Task {
            do {
                try await container?.playerService.play(tracks: [track], startIndex: 0)
            } catch {
                Logger.player.error("[PLAYBACK] play failed: \(error.logSummary, privacy: .public)")
                return
            }
            donatePlayIfAvailable()
        }
    }

    private func enqueue(_ placement: QueuePlacement) {
        let track = song
        Task {
            switch placement {
            case .next: await container?.playerService.playNext(track)
            case .last: await container?.playerService.addToQueue(track)
            }
        }
    }

    private func requestPlaylistAddition() {
        guard let addToPlaylist = onAddToPlaylist else { return }
        addToPlaylist(song)
    }

    private var songShareText: String {
        [song.title, song.artist, song.albumName]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
    }

    private func toggleFavorite() {
        // Read at tap time. The service updates the shared store as soon as it writes and rolls it
        // back on failure, so the menu label follows without a per-row snapshot.
        let favorite = container?.libraryMembership.isFavorite(.song, itemId: song.id) == true
        Task {
            do {
                if favorite {
                    try await container?.favoritesService.unstar(itemType: .song, itemId: song.id)
                } else {
                    try await container?.favoritesService.star(itemType: .song, itemId: song.id)
                }
                donateAffinityIfAvailable(isLiked: !favorite)
            } catch {}
        }
    }

    @MainActor
    private func donatePlayIfAvailable() {
        guard #available(iOS 27.0, macOS 27.0, *),
              let serverId = container?.serverState.activeServer?.id else { return }
        SiriDonations.donatePlay(song: song, serverId: serverId)
    }

    @MainActor
    private func donateAffinityIfAvailable(isLiked: Bool) {
        guard #available(iOS 27.0, macOS 27.0, *),
              let serverId = container?.serverState.activeServer?.id else { return }
        SiriDonations.donateAffinity(song: song, serverId: serverId, isLiked: isLiked)
    }
}

private struct ContentAdvisoryBadge: View {
    let label: String
    let tint: Color

    /// The Korean `19` rating sits in a circle with a smaller glyph; `E` uses a rounded square.
    private var isAgeRating: Bool { label == "19" }

    var body: some View {
        Text(verbatim: label)
            .font(.system(size: isAgeRating ? 7.5 : 9, weight: .bold))
            .foregroundStyle(tint)
            .frame(width: 15, height: 15)
            .background {
                if isAgeRating {
                    Circle().fill(tint.opacity(0.16))
                } else {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(tint.opacity(0.16))
                }
            }
            .accessibilityLabel(String(localized: "Explicit", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }
}

// MARK: - Now-playing leaves

/// The only readers of `PlayerState` in a song row: a track change or play/pause re-renders these
/// small views instead of every row's body.
private struct SongRowNowPlayingOverlay: View {
    let song: DisplayableSong
    let matchesAlbumVariants: Bool

    @Environment(\.appContainer) private var container

    var body: some View {
        if let state = container?.playerState,
           SongRow.isCurrentTrack(song, current: state.currentTrack, matchesAlbumVariants: matchesAlbumVariants) {
            ZStack {
                Color.black.opacity(0.45)
                NowPlayingBarsIndicator(isPlaying: state.playbackState == .playing,
                                        isBuffering: state.playbackState == .buffering)
            }
            .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.standard))
        }
    }
}

/// Track number column for rows without artwork; swaps to the live bars for the playing track.
private struct SongRowTrackNumberIndicator: View {
    let song: DisplayableSong
    let position: Int
    let albumStyle: Bool
    let favorite: Bool
    let primaryTint: Color
    let secondaryTint: Color
    let accentTint: Color?

    @Environment(\.appContainer) private var container

    /// Outside album pages a favorite's star replaces its track number.
    private var showsFavoriteStar: Bool { favorite && !albumStyle }

    var body: some View {
        ZStack {
            if let state = container?.playerState,
               SongRow.isCurrentTrack(song, current: state.currentTrack, matchesAlbumVariants: albumStyle) {
                NowPlayingBarsIndicator(
                    isPlaying: state.playbackState == .playing,
                    isBuffering: state.playbackState == .buffering,
                    tint: primaryTint
                )
            } else {
                Text("\(song.trackNumber ?? position)")
                    .font(albumStyle ? .system(size: 17, weight: .regular) : .lumaCaption)
                    .foregroundStyle(secondaryTint)
                    .monospacedDigit()
                    .opacity(showsFavoriteStar ? 0 : 1)
                if showsFavoriteStar {
                    Image(systemName: "star.fill")
                        .foregroundStyle(accentTint ?? secondaryTint)
                        .font(.caption2)
                        .accessibilityLabel("Favorite")
                }
            }
        }
    }
}

private struct SongRowNowPlayingAccessibilityValue: ViewModifier {
    let song: DisplayableSong
    let matchesAlbumVariants: Bool

    @Environment(\.appContainer) private var container

    func body(content: Content) -> some View {
        let isCurrent = SongRow.isCurrentTrack(song, current: container?.playerState.currentTrack,
                                               matchesAlbumVariants: matchesAlbumVariants)
        content.accessibilityValue(isCurrent ? Text("Now Playing") : Text(""))
    }
}
