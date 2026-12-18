// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import UIKit


/// Sidebar controls share the bottom inset, with loading progress above the account.
struct SidebarAccountButton: View {
    let username: String
    let accountID: UUID?
    let isLoadingLibrary: Bool
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            if let accountID {
                SidebarLibraryProgress(accountID: accountID, isLoadingLibrary: isLoadingLibrary)
            }
            Button(action: action) {
                HStack(alignment: .center, spacing: 12) {
                    LumaProfileAvatar(username: username, size: 32)
                    Text(verbatim: username)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, LumaSpacing.m)
                .padding(.vertical, LumaSpacing.s)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Account", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .accessibilityValue(username)
            .accessibilityIdentifier("ipad.sidebar.account")
        }
        .padding(.horizontal, LumaSpacing.m)
        .padding(.vertical, LumaSpacing.s)
    }
}

private struct SidebarLibraryProgress: View {
    @Environment(\.appContainer) var container
    let accountID: UUID
    let isLoadingLibrary: Bool

    var body: some View {
        if let container, container.serverState.authenticatedAccountID == accountID {
            let index = container.libraryIndexService
            let preparation = container.libraryPreparationService
            if isLoadingLibrary || index.isPreparing || preparation.phase.isPreparing {
                let progress = preparation.phase == .covers ? preparation.progress.coverFraction : index.progress
                let title = String(localized: "Loading Library…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                VStack(spacing: LumaSpacing.s) {
                    Text(title)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    ProgressView(value: progress > 0 ? progress : nil)
                        .progressViewStyle(LinearProgressViewStyle())
                        .accessibilityLabel(title)
                }
                .padding(.horizontal, LumaSpacing.m)
                .padding(.bottom, LumaSpacing.xs)
                .accessibilityIdentifier("ipad.sidebar.library-progress")
            }
        }
    }
}

/// Keep real Label semantics for native TabView title/icon extraction. Artwork
/// rows share one icon column and row height.
struct SidebarArtworkLabelStyle: LabelStyle {
    nonisolated private static let iconSide: CGFloat = 30
    nonisolated private static let minimumRowHeight: CGFloat = 44
    nonisolated private static let iconTitleGap: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Self.iconTitleGap) {
            configuration.icon
                .frame(width: Self.iconSide, height: Self.iconSide)
                .accessibilityHidden(true)
            configuration.title
                .font(.body)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: Self.minimumRowHeight)
    }
}

/// One playlist row in the TabView sidebar: live cover thumbnail + title,
/// matching the “All Playlists” hierarchy rather than a generic list glyph.
struct PlaylistSidebarLabel: View {
    let playlist: Playlist
    let artwork: SidebarArtworkStore
    let scope: SidebarArtworkStore.Scope

    private var artworkEntry: SidebarArtworkStore.Entry {
        .init(coverArtID: playlist.coverArt ?? playlist.id, playlistID: playlist.id)
    }

    var body: some View {
        Label {
            Text(verbatim: playlist.name)
        } icon: {
            if let image = artwork.image(for: artworkEntry, scope: scope) {
                Image(uiImage: image).renderingMode(.original)
            } else {
                Image(systemName: "music.note.list")
            }
        }
        .labelStyle(SidebarArtworkLabelStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(playlist.name))
    }
}

/// Pinned album, artist, playlist, or song in the Library sidebar section.
struct PinnedSidebarLabel: View {
    let pin: PinnedItem
    let artwork: SidebarArtworkStore
    let scope: SidebarArtworkStore.Scope

    var type: PinnedItemType {
        PinnedItemType(rawValue: pin.itemType) ?? .album
    }

    var entry: SidebarArtworkStore.Entry {
        .init(coverArtID: pin.coverArtId ?? pin.itemId,
              playlistID: type == .playlist ? pin.itemId : nil,
              isArtist: type == .artist)
    }

    var body: some View {
        Label {
            Text(LocalizedTitles.shared.item(pin.itemId, pin.displayName))
        } icon: {
            if let image = artwork.image(for: entry, scope: scope) {
                Image(uiImage: image).renderingMode(.original)
            } else {
                Image(systemName: type == .artist ? "person.crop.circle" : "music.note")
            }
        }
        .labelStyle(SidebarArtworkLabelStyle())
        .padding(.leading, 12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(LocalizedTitles.shared.item(pin.itemId, pin.displayName)))
    }
}

/// Compact sheet for reordering or removing the pins that appear above the
/// Library rows in the iPad sidebar.
struct SidebarPinsEditor: View {
    @Environment(\.appContainer) var container
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PinnedItem.sortOrder) private var allPins: [PinnedItem]
    @State private var localPins: [PinnedItem] = []

    private var activePins: [PinnedItem] {
        guard let sid = container?.serverState.activeServer?.id else { return [] }
        return allPins.filter {
            $0.serverId == sid && PinnedItemType(rawValue: $0.itemType) != nil
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if localPins.isEmpty {
                    ContentUnavailableView("Pinned", systemImage: "pin.slash")
                } else {
                    ForEach(localPins) { pin in
                        HStack(alignment: .center, spacing: 10) {
                            PinnedEditorArtwork(pin: pin)
                                .frame(width: PinnedEditorArtwork.side, height: PinnedEditorArtwork.side)
                            Text(LocalizedTitles.shared.item(pin.itemId, pin.displayName))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                    .onMove { offsets, destination in
                        localPins.move(fromOffsets: offsets, toOffset: destination)
                        container?.pinService.reorder(items: localPins)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            let pin = localPins[index]
                            if let type = PinnedItemType(rawValue: pin.itemType) {
                                container?.pinService.unpin(itemType: type, itemId: pin.itemId)
                            }
                        }
                        localPins.remove(atOffsets: offsets)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(Text("Edit Pins"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    LumaToolbarConfirmButton { dismiss() }
                }
            }
            .onAppear { localPins = activePins }
            .onChange(of: allPins.map(\.id)) { _, _ in
                localPins = activePins
            }
        }
    }
}

private struct PinnedEditorArtwork: View {
    /// Edge length of the artwork in the pins editor rows.
    nonisolated static let side: CGFloat = 32

    let pin: PinnedItem

    var type: PinnedItemType {
        PinnedItemType(rawValue: pin.itemType) ?? .album
    }

    private var shape: AnyShape {
        if type == .artist { return AnyShape(Circle()) }
        return AnyShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    var body: some View {
        Group {
            if type == .playlist {
                PlaylistCoverThumbnail(
                    playlistId: pin.itemId,
                    serverId: pin.serverId,
                    coverArtId: pin.coverArtId ?? pin.itemId,
                    title: pin.displayName,
                    size: Self.side,
                    showsTitleOverlay: false,
                    cornerRadius: 5
                )
            } else {
                CoverArtView(id: pin.coverArtId ?? pin.itemId, size: 80)
            }
        }
        .clipShape(shape)
    }
}
