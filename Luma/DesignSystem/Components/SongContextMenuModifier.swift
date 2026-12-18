// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import OSLog
import SwiftSonic
import SwiftUI

/// The actions for one song, either on a long press or behind an ellipsis button (`asButton`).
struct SongContextMenuModifier: ViewModifier {
    let song: DisplayableSong
    let coverImage: PlatformImage?
    /// Shows the same items from an ellipsis button over `content` instead of a long press.
    var asButton = false

    @Environment(\.appContainer) private var container
    @State private var isPinLimitAlertPresented = false
    @State private var isAddToPlaylistPresented = false
    @State private var creditsSong: DisplayableSong?

    private var isOffline: Bool { container?.serverState.isOnline != true }

    func body(content: Content) -> some View {
        host(content)
            .homePinLimitAlert(isPresented: $isPinLimitAlertPresented)
            .sheet(isPresented: $isAddToPlaylistPresented) { AddToPlaylistSheet(song: song) }
            .songCreditsSheet($creditsSong)
    }

    @ViewBuilder
    private func host(_ content: Content) -> some View {
        if asButton {
            content.overlay { ellipsisMenu }
        } else {
            content
                .musicShareDraggable(itemID: song.id, title: song.title)
                .contextMenu { menuItems } preview: {
                    SongContextPreview(coverImage: coverImage ?? cachedCover, song: song)
                        .lumaPreviewEnvironment(container)
                }
        }
    }

    private var ellipsisMenu: some View {
        Menu { menuItems } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                // A color, not the hierarchical style: that would follow the tint.
                .foregroundStyle(Color.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("More options"))
    }

    private var cachedCover: PlatformImage? {
        container?.artworkImageCache.cachedImage(for: song.effectiveCoverArtId, tier: .thumb)
    }

    // MARK: - Items

    private var menuItems: some View {
        Group {
            ControlGroup {
                SongDownloadMenuAction(song: song)
                favoriteButton
                ContextMenuShareAction(itemID: song.id, text: shareText)
            }
            Divider()
            playbackItems
            Divider()
            libraryItems
            Divider()
            SongGoToMenuItems(song: song)
            Divider()
            queueItems
        }
        .tint(.primary)
        .foregroundStyle(.primary)
    }

    /// Pin and favorite state come from the shared `LibraryMembershipStore` through leaf views, so a
    /// scrolling list never does a SwiftData lookup per row.
    private var favoriteButton: some View {
        Button(action: toggleFavorite) {
            FavoriteMembershipReader(itemType: .song, itemId: song.id) { isFavorite in
                Label(isFavorite ? "Unfavorite" : "Favorite", systemImage: isFavorite ? "star.fill" : "star")
            }
        }
        .disabled(isOffline)
    }

    @ViewBuilder
    private var playbackItems: some View {
        Button("Play", systemImage: "play.fill", action: playNow)
        Button("Instant Mix", systemImage: "wand.and.stars") {
            playInstantMix(container: container, itemID: song.id, source: .song)
        }
        .disabled(isOffline)
    }

    @ViewBuilder
    private var libraryItems: some View {
        HomePinMenuButton(
            pin: HomePin(kind: .song, id: song.id, title: song.title,
                         subtitle: song.artist ?? "", coverID: song.coverArtId),
            limitAlertShown: $isPinLimitAlertPresented,
            pinLabel: String(localized: "Pin Song", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        )
        Button { isAddToPlaylistPresented = true } label: {
            DestinationMenuLabel.addToPlaylist(systemImage: "text.badge.plus")
        }
        .disabled(isOffline)
        ViewCreditsButton { creditsSong = song }
    }

    @ViewBuilder
    private var queueItems: some View {
        Button { Task { await container?.playerService.playNext(song) } } label: {
            PlayNextAfterCurrentLabel()
        }
        Button { Task { await container?.playerService.addToQueue(song) } } label: {
            DestinationMenuLabel.addToQueue()
        }
    }

    // MARK: - Actions

    private var shareText: String {
        let parts = [song.title, song.artist ?? "", song.albumName ?? ""]
        return parts.filter { !$0.isEmpty }.joined(separator: " — ")
    }

    private func playNow() {
        Task {
            do {
                try await container?.playerService.play(tracks: [song], startIndex: 0)
            } catch {
                Logger.player.error("[PLAYBACK] play failed: \(error.logSummary, privacy: .public)")
            }
        }
    }

    /// The service updates the shared store as soon as it writes and rolls it back on failure.
    private func toggleFavorite() {
        guard let container else { return }
        let wasFavorite = container.libraryMembership.isFavorite(.song, itemId: song.id)
        Task {
            if wasFavorite {
                try? await container.favoritesService.unstar(itemType: .song, itemId: song.id)
            } else {
                try? await container.favoritesService.star(itemType: .song, itemId: song.id)
            }
        }
    }
}
