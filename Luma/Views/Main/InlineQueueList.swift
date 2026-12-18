// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import OSLog

struct QueueRow: View {
    let song: DisplayableSong
    let isCurrent: Bool
    let onRemove: (() -> Void)?
    let onPlay: () -> Void
    // Default to the system label colors (macOS popover, which has its own background); the inline iOS
    // queue passes the full player's luminance-adaptive content colors so text reads over the cover blur.
    var contentColor = Color.primary
    var secondaryContentColor = Color.secondary
    var loadArtwork = true
    var compactPhoneLayout = false

    @Environment(\.appContainer) private var container
    @Environment(ArtworkImageCache.self) private var artworkImageCache
    @ScaledMetric(relativeTo: .body) private var compactArtworkSide: CGFloat = 48
    @ScaledMetric(relativeTo: .body) private var compactTitleSize: CGFloat = 18
    @ScaledMetric(relativeTo: .subheadline) private var compactArtistSize: CGFloat = 15
    @State private var isAddToPlaylistPresented = false
    @State private var creditsSong: DisplayableSong?

    init(song: DisplayableSong, isCurrent: Bool, onRemove: (() -> Void)? = nil, contentColor: Color = .primary,
         secondaryContentColor: Color = .secondary, loadArtwork: Bool = true, compactPhoneLayout: Bool = false,
         onPlay: @escaping () -> Void) {
        self.song = song
        self.isCurrent = isCurrent
        self.onRemove = onRemove
        self.onPlay = onPlay
        self.contentColor = contentColor
        self.secondaryContentColor = secondaryContentColor
        self.loadArtwork = loadArtwork
        self.compactPhoneLayout = compactPhoneLayout
    }

    private var isOnline: Bool { container?.serverState.isOnline == true }

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            CoverArtView(id: song.effectiveCoverArtId, size: compactPhoneLayout ? 96 : 104, loadingEnabled: loadArtwork)
                .frame(width: compactPhoneLayout ? compactArtworkSide : 52, height: compactPhoneLayout ? compactArtworkSide : 52)
                .lumaCoverStyle(cornerRadius: LumaCornerRadius.xs)

            VStack(alignment: .leading, spacing: compactPhoneLayout ? 2 : LumaSpacing.xs) {
                Text(song.shownTitle)
                    .font(.system(size: compactPhoneLayout ? compactTitleSize : 18, weight: .regular))
                    .foregroundStyle(contentColor)
                    .lineLimit(1)
                if let artist = song.shownArtist {
                    Text(artist)
                        .font(.system(size: compactPhoneLayout ? compactArtistSize : 15, weight: .regular))
                        .foregroundStyle(secondaryContentColor)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if isCurrent {
                QueueRowPlaybackIndicator()
            }
        }
        .padding(.vertical, compactPhoneLayout ? 0 : LumaSpacing.xs)
        .contextMenu {
            Button(action: onPlay) {
                Label("Play", systemImage: "play.fill")
            }

            Button {
                enqueue(playingNext: true)
            } label: {
                PlayNextAfterCurrentLabel()
            }

            Button {
                enqueue(playingNext: false)
            } label: {
                DestinationMenuLabel.addToQueue()
            }

            Divider()

            Button {
                isAddToPlaylistPresented = true
            } label: {
                DestinationMenuLabel.addToPlaylist()
            }
            .disabled(!isOnline)

            ViewCreditsButton { creditsSong = song }

            Divider()

            Button(action: toggleFavorite) {
                FavoriteMembershipReader(itemType: .song, itemId: song.id) { favorite in
                    Label(
                        favorite ? "Remove from Favorites" : "Add to Favorites",
                        systemImage: favorite ? "heart.slash" : "heart"
                    )
                }
            }
            .disabled(container?.serverState.activeServer == nil)

            if let removeFromQueue = onRemove {
                Divider()
                Button(role: .destructive, action: removeFromQueue) {
                    Label("Remove from Queue", systemImage: "minus.circle")
                }
            }
        }
        .sheet(isPresented: $isAddToPlaylistPresented) {
            AddToPlaylistSheet(song: song)
                .environment(artworkImageCache)
        }
        .songCreditsSheet($creditsSong)
    }

    private func enqueue(playingNext: Bool) {
        let track = song
        Task {
            if playingNext {
                await container?.playerService.playNext(track)
            } else {
                await container?.playerService.addToQueue(track)
            }
        }
    }

    /// The favorite state is read at tap time rather than observed: a per-row `@Query`
    /// refetched every row on each favorite or play-history save while the queue was open.
    private func toggleFavorite() {
        guard let container else { return }
        let wasFavorite = container.libraryMembership.isFavorite(.song, itemId: song.id)
        let songID = song.id
        Task {
            do {
                if wasFavorite {
                    try await container.favoritesService.unstar(itemType: .song, itemId: songID)
                } else {
                    try await container.favoritesService.star(itemType: .song, itemId: songID)
                }
            } catch {
                container.toastService.showError(error.localizedDescription)
            }
        }
    }
}

/// A rendered row owns its song and position even while the live queue changes.
nonisolated struct QueueListSnapshot {
    struct Entry: Identifiable, Sendable {
        let id: Int
        let song: DisplayableSong
    }

    let tracks: [DisplayableSong]
    let currentIndex, intentionalEnd: Int
    private let entries: [Entry]

    init(tracks: [DisplayableSong], currentIndex: Int, intentionalEnd: Int? = nil) {
        self.tracks = tracks
        self.currentIndex = min(max(0, currentIndex), tracks.count)
        self.intentionalEnd = min(max(self.currentIndex + 1, intentionalEnd ?? tracks.count), tracks.count)
        entries = tracks.enumerated().map { Entry(id: $0.offset, song: $0.element) }
    }

    var history: ArraySlice<Entry> { entries[..<currentIndex] }
    var continuing: ArraySlice<Entry> { entries[min(currentIndex + 1, intentionalEnd)..<intentionalEnd] }
    var autoplay: ArraySlice<Entry> { entries[intentionalEnd...] }

    func selection(at index: Int, currentQueue: [DisplayableSong]) -> (tracks: [DisplayableSong], index: Int)? {
        guard tracks == currentQueue, tracks.indices.contains(index) else { return nil }
        return (tracks, index)
    }
}

@MainActor
private func playQueueEntry(at index: Int, snapshot: QueueListSnapshot, container: AppContainer?) {
    guard let container else { return }
    HapticFeedback.medium.trigger()
    Task {
        guard let selection = snapshot.selection(at: index, currentQueue: container.playerState.queue) else { return }
        do {
            try await container.playerService.play(tracks: selection.tracks, startIndex: selection.index)
        } catch {
            Logger.player.error("[PLAYBACK] queue selection failed: \(error.logSummary, privacy: .public)")
        }
    }
}

/// The iOS queue list: History (scroll up) · Continue Playing · Autoplay.
/// Native `List` + `.onMove` — offset-based / duplicate-safe. Removal via row context menu.
struct InlineQueueList: View {
    let playerState: PlayerState
    var contentColor = Color.primary
    var secondaryContentColor = Color.secondary
    /// Defer row artwork loads until the queue is actually visible (it is mounted at opacity 0 for the
    /// morph). The List stays mounted with stable identity — only the per-row artwork task is gated.
    var loadArtwork = true
    var compactPhoneLayout: Bool = false
    var iPadPanelLayout: Bool = false
    /// Artwork-tinted colours for the iPad panel's mode buttons.
    var controlPalette: ImmersiveSliderPalette? = nil
    @Environment(\.appContainer) private var container
    /// Durable play history: independent of the queue, survives relaunch and queue replacement.
    @State private var historyModel = QueueHistoryModel()
    @State private var blendUnavailable: QueueBlendUnavailable?
    @State private var confirmingClearHistory = false

    /// Only name a source when the intentional queue is actually one album.
    /// Mixed queues and autoplay must not inherit the current song's album label.
    private func continuationAlbum(in snapshot: QueueListSnapshot) -> String? {
        guard let current = playerState.currentTrack, let album = current.albumName, !album.isEmpty else { return nil }
        if iPadPanelLayout {
            guard !snapshot.continuing.isEmpty, snapshot.continuing.allSatisfy({ entry in
                let song = entry.song
                if let albumID = current.albumId, let songAlbumID = song.albumId {
                    return songAlbumID == albumID
                }
                return song.albumName == album && song.artist == current.artist
            }) else { return nil }
            return album
        }
        let intentional = snapshot.tracks.prefix(snapshot.intentionalEnd)
        guard !intentional.isEmpty, intentional.allSatisfy({ song in
            if let albumID = current.albumId { return song.albumId == albumID }
            return song.albumName == album && song.artist == current.artist
        }) else { return nil }
        return album
    }

    private var sectionFont: Font {
        compactPhoneLayout ? .system(size: 18, weight: .semibold) : .lumaSectionTitle
    }
    private var rowInsets: EdgeInsets? {
        if iPadPanelLayout { return EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0) }
        return compactPhoneLayout ? EdgeInsets(top: 6, leading: 32, bottom: 7, trailing: 32) : nil
    }

    private enum ScrollTarget: Hashable {
        case continuation, emptyContinuation, autoplay, track(Int)
    }

    private var historyServerID: UUID? { container?.serverState.activeServer?.id }

    var body: some View {
        queueSections
            .task(id: "\(historyServerID?.uuidString ?? "")|\(historyServerID.flatMap { container?.playHistoryFeed.revision[$0] } ?? 0)") {
                guard let store = container?.playHistoryStore else { return }
                await historyModel.reload(store: store, serverId: historyServerID)
            }
            .alert(String(localized: "Clear Queue History?", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                   isPresented: $confirmingClearHistory) {
                Button(String(localized: "Cancel", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), role: .cancel) {}
                Button(String(localized: "Clear Queue History", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), role: .destructive) {
                    HapticFeedback.light.trigger()
                    Task { await container?.playerService.clearQueueHistory() }
                }
            } message: {
                Text(String(localized: "Songs played on this account are removed from the queue history on this device. Listening statistics and the server’s play history are not affected.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            }
    }

    @ViewBuilder
    private var queueSections: some View {
        let snapshot = QueueListSnapshot(tracks: playerState.queue, currentIndex: playerState.currentIndex,
                                         intentionalEnd: playerState.originalQueueEndIndex)
        let historyItems = historyModel.visibleItems(currentTrackID: playerState.currentTrack?.id)
        let historyEmpty = historyItems.isEmpty
        let continueEmpty = snapshot.continuing.isEmpty
        let autoplayEmpty = snapshot.autoplay.isEmpty
        let showAutoplaySection = playerState.isAutoExtendEnabled && playerState.repeatMode == .off
        let showContinueSection = !continueEmpty || !showAutoplaySection || autoplayEmpty
        let firstSectionID = showContinueSection ? ScrollTarget.continuation : .autoplay
        let initialScrollTarget = iPadPanelLayout && showContinueSection
            ? snapshot.continuing.first.map { ScrollTarget.track($0.id) } ?? .emptyContinuation
            : firstSectionID

        if playerState.queue.isEmpty {
            VStack(alignment: .leading, spacing: LumaSpacing.s) {
                if iPadPanelLayout { iPadContinuationHeader(album: nil) }
                Text(String(localized: "There’s no music in the queue.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .font(.subheadline)
                    .foregroundStyle(secondaryContentColor)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, LumaSpacing.l)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("luma.player.queue.empty")
            }
        } else if historyEmpty, continueEmpty, autoplayEmpty, !showAutoplaySection, !iPadPanelLayout {
            EmptyStateView(
                systemImage: "list.bullet",
                title: String(localized: "Nothing up next", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                subtitle: String(localized: "Tracks you add to the queue appear here.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let rows = ScrollViewReader { proxy in
                List {
                    if !historyEmpty {
                        Section {
                            if historyModel.hasEarlier {
                                Button(String(localized: "Show Earlier", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                                    Task {
                                        guard let store = container?.playHistoryStore else { return }
                                        await historyModel.loadEarlier(store: store, serverId: historyServerID)
                                    }
                                }
                                .queueTextButtonStyle(tint: secondaryContentColor)
                                .listRowInsets(rowInsets)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                            }
                            ForEach(historyItems) { item in
                                historyRow(item)
                            }
                        } header: {
                            HStack {
                                Text(String(localized: "History", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                                    .queueHeaderText(font: sectionFont, tint: contentColor)
                                Spacer(minLength: 0)
                                Button(String(localized: "Clear", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                                    confirmingClearHistory = true
                                }
                                .queueTextButtonStyle(tint: secondaryContentColor)
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listSectionSeparator(.hidden)
                    }

                    // Avoid a native empty-section filler between Continue Playing and Autoplay.
                    if showContinueSection {
                        Section {
                            if continueEmpty {
                                Text(emptyContinuationMessage)
                                    .queuePlaceholderRow(tint: secondaryContentColor)
                                    .id(ScrollTarget.emptyContinuation)
                            } else {
                                ForEach(Array(snapshot.continuing)) { entry in
                                    queueTapRow(entry: entry, snapshot: snapshot, reorderable: true)
                                        .id(ScrollTarget.track(entry.id))
                                }
                                .onMove { offsets, target in
                                    moveRows(offsets, to: target, within: snapshot.continuing, of: snapshot)
                                }
                            }
                        } header: {
                            if !iPadPanelLayout {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(String(localized: "Continue Playing", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                                        .queueHeaderText(font: sectionFont, tint: contentColor)
                                    if compactPhoneLayout, let album = continuationAlbum(in: snapshot) {
                                        Text(String(localized: "Provided by: \(album)", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                                            .font(.system(size: 15, weight: .regular))
                                            .foregroundStyle(secondaryContentColor.opacity(0.78))
                                            .lineLimit(1)
                                            .textCase(nil)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .listRowInsets(EdgeInsets(top: 8, leading: compactPhoneLayout ? 32 : 16, bottom: 12, trailing: compactPhoneLayout ? 32 : 16))
                                .id(ScrollTarget.continuation)
                            }
                        } footer: {
                            if playerState.repeatMode != .off || !iPadPanelLayout {
                                repeatFooter
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listSectionSeparator(.hidden)
                    }

                    if showAutoplaySection {
                        Section {
                            if autoplayEmpty {
                                Text(String(localized: "Finding similar music…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                                    .queuePlaceholderRow(tint: secondaryContentColor)
                            } else {
                                ForEach(Array(snapshot.autoplay)) { entry in
                                    queueTapRow(entry: entry, snapshot: snapshot, reorderable: true)
                                }
                                .onMove { offsets, target in
                                    moveRows(offsets, to: target, within: snapshot.autoplay, of: snapshot)
                                }
                            }
                        } header: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(String(localized: "Autoplay", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "infinity")
                                    .labelStyle(.titleAndIcon)
                                    .queueHeaderText(font: sectionFont, tint: contentColor)
                                Text(String(localized: "Similar music keeps playing.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                                    .queueHeaderText(font: .lumaCaption, tint: secondaryContentColor)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(ScrollTarget.autoplay)
                        }
                        .listRowBackground(Color.clear)
                        .listSectionSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .listRowSpacing(0)
                .environment(\.defaultMinListRowHeight, compactPhoneLayout || iPadPanelLayout ? 61 : 44)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .lumaHideScrollEdgeEffects()
                .lumaContentEdgeFade(top: iPadPanelLayout ? 0 : 24, bottom: iPadPanelLayout ? 28 : 40)
                .environment(\.editMode, .constant(.active))
                .onAppear {
                    // Land on Continue Playing so History sits above (scroll up to reveal).
                    DispatchQueue.main.async {
                        proxy.scrollTo(initialScrollTarget, anchor: .top)
                    }
                }
                .onChange(of: snapshot.currentIndex) { _, _ in
                    withAnimation(LumaAnimation.surface) {
                        proxy.scrollTo(initialScrollTarget, anchor: .top)
                    }
                }
            }
            VStack(alignment: .leading, spacing: iPadPanelLayout ? LumaSpacing.s : 0) {
                if iPadPanelLayout {
                    iPadContinuationHeader(album: continuationAlbum(in: snapshot))
                }
                rows
            }
        }
    }

    private func iPadContinuationHeader(album: String?) -> some View {
        HStack(spacing: LumaSpacing.m) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "Continue Playing", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                    .queueHeaderText(font: .headline, tint: contentColor)
                if let album {
                    Text(String(localized: "Provided by: \(album)", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                        .lineLimit(1)
                        .queueHeaderText(font: .subheadline, tint: secondaryContentColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            PlayerQueueModeButton(systemImage: "infinity", isActive: playerState.isAutoExtendEnabled,
                                  label: "Auto-extend with Smart Shuffle",
                                  compact: true, contentColor: contentColor, secondaryContentColor: secondaryContentColor,
                                  palette: controlPalette) {
                toggleAutoExtend()
            }
            .frame(width: 72)
            .disabled(playerState.queue.isEmpty)
            .opacity(playerState.queue.isEmpty ? 0.45 : 1)

            let transitions = container?.crossfadeSettings
            let crossfades = transitions?.queueBlendMode == .crossfade
            let blocked = container?.streamingSettings.blocksTrackBlending == true
            PlayerQueueModeButton(glyph: crossfades ? .crossfade : .autoMix,
                                  isActive: !blocked && transitions?.isQueueBlendOn == true,
                                  label: crossfades ? "Crossfade" : "AutoMix",
                                  compact: true, contentColor: contentColor, secondaryContentColor: secondaryContentColor,
                                  palette: controlPalette) {
                toggleQueueBlend(transitions, crossfades: crossfades, blocked: blocked)
            }
            .frame(width: 72)
            .disabled(playerState.queue.isEmpty)
            .opacity(playerState.queue.isEmpty || blocked ? 0.45 : 1)
            .queueBlendUnavailableAlert($blendUnavailable)
        }
        .textCase(nil)
    }

    /// Which repeat mode is on, as a caption under Continue Playing. Nothing when repeat is off.
    @ViewBuilder
    private var repeatFooter: some View {
        switch playerState.repeatMode {
        case .off:
            EmptyView()
        case .one:
            repeatCaption(
                String(localized: "Repeating one", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                systemImage: "repeat.1"
            )
        case .all:
            repeatCaption(
                String(localized: "Repeating \(playerState.queue.count) songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                systemImage: "repeat"
            )
        }
    }

    private func repeatCaption(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.lumaCaption)
            .foregroundStyle(secondaryContentColor)
    }

    /// Shown in place of Continue Playing's rows when nothing is queued after the current song.
    private var emptyContinuationMessage: String {
        if playerState.repeatMode == .one {
            return String(localized: "Repeating this song", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
        return String(localized: "Nothing up next", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    /// Applies a drag-to-reorder inside one section. `offsets` and `target` are relative to the
    /// section's rows, so they are shifted by the section's position in the full queue. The
    /// move is dropped when the live queue no longer matches the rows that were dragged.
    private func moveRows(_ offsets: IndexSet, to target: Int,
                          within section: ArraySlice<QueueListSnapshot.Entry>, of snapshot: QueueListSnapshot) {
        guard let firstOffset = offsets.first else { return }
        let base = section.startIndex
        let from = base + firstOffset
        let to = base + target
        HapticFeedback.light.trigger()
        Task {
            guard container?.playerState.queue == snapshot.tracks else { return }
            await container?.playerService.moveInQueue(fromIndex: from, toIndex: to)
        }
    }

    private func toggleAutoExtend() {
        Task {
            let isEnabled = playerState.isAutoExtendEnabled
            await container?.playerService.setAutoExtendEnabled(!isEnabled)
        }
    }

    /// Turns the queue blend (Crossfade or AutoMix) on or off, or explains why it is unavailable.
    private func toggleQueueBlend(_ transitions: TrackTransitionSettings?, crossfades: Bool, blocked: Bool) {
        if blocked {
            blendUnavailable = crossfades ? .crossfade : .autoMix
            return
        }
        guard let transitions else { return }
        transitions.toggleQueueBlend()
        let player = container?.playerService
        Task { await player?.crossfadeSettingsDidChange() }
    }

    /// A history row plays that song now without replacing the user's queue.
    private func playHistoryItem(_ item: PlayHistoryItem) {
        guard let player = container?.playerService else { return }
        HapticFeedback.medium.trigger()
        Task {
            await player.playNext(item.song)
            try? await player.skipToNext()
        }
    }

    private func historyRow(_ item: PlayHistoryItem) -> some View {
        Button { playHistoryItem(item) } label: {
            QueueRow(
                song: item.song,
                isCurrent: false,
                contentColor: contentColor,
                secondaryContentColor: secondaryContentColor,
                loadArtwork: loadArtwork,
                compactPhoneLayout: compactPhoneLayout || iPadPanelLayout,
                onPlay: { playHistoryItem(item) }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(rowInsets)
        .listRowBackground(Color.clear)
        .listRowSeparator(iPadPanelLayout ? .visible : .hidden, edges: .bottom)
        .listRowSeparator(.hidden, edges: .top)
        .listRowSeparatorTint(secondaryContentColor.opacity(0.25), edges: .bottom)
        .moveDisabled(true)
    }

    @ViewBuilder
    private func queueTapRow(entry: QueueListSnapshot.Entry, snapshot: QueueListSnapshot, reorderable: Bool) -> some View {
        Button {
            playQueueEntry(at: entry.id, snapshot: snapshot, container: container)
        } label: {
            QueueRow(
                song: entry.song,
                isCurrent: false,
                onRemove: { removeFromQueue(at: entry.id, snapshot: snapshot) },
                contentColor: contentColor,
                secondaryContentColor: secondaryContentColor,
                loadArtwork: loadArtwork,
                compactPhoneLayout: compactPhoneLayout || iPadPanelLayout,
                onPlay: { playQueueEntry(at: entry.id, snapshot: snapshot, container: container) }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(rowInsets)
        .listRowBackground(Color.clear)
        .listRowSeparator(iPadPanelLayout ? .visible : .hidden, edges: .bottom)
        .listRowSeparator(.hidden, edges: .top)
        .listRowSeparatorTint(secondaryContentColor.opacity(0.25), edges: .bottom)
        .alignmentGuide(.listRowSeparatorLeading) { dimensions in
            iPadPanelLayout ? 60 : dimensions[.listRowSeparatorLeading]
        }
        .moveDisabled(!reorderable)
    }

    private func removeFromQueue(at position: Int, snapshot: QueueListSnapshot) {
        Task {
            guard let queue = container?.playerState.queue, snapshot.selection(at: position, currentQueue: queue) != nil else { return }
            HapticFeedback.light.trigger()
            await container?.playerService.removeFromQueue(at: position)
        }
    }
}

private extension View {
    /// Section header text: the given font and color, never upper-cased by the list.
    func queueHeaderText(font: Font, tint: Color) -> some View {
        self.font(font)
            .foregroundStyle(tint)
            .textCase(nil)
    }

    /// Small semibold text buttons in the queue (Show Earlier, Clear).
    func queueTextButtonStyle(tint: Color) -> some View {
        self.font(.lumaCaption.weight(.semibold))
            .foregroundStyle(tint)
            .buttonStyle(.plain)
    }

    /// A caption that stands in for a section's rows while it has none.
    func queuePlaceholderRow(tint: Color) -> some View {
        self.font(.lumaCaption)
            .foregroundStyle(tint)
            .listRowBackground(Color.clear)
    }
}

/// The only `PlayerState` reader in a queue row; play/pause re-renders this leaf, not the row.
private struct QueueRowPlaybackIndicator: View {
    @Environment(\.appContainer) private var container

    var body: some View {
        NowPlayingBarsIndicator(isPlaying: container?.playerState.playbackState == .playing,
                                isBuffering: container?.playerState.playbackState == .buffering)
    }
}
