// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData

/// A plain value copy of the `SearchHistoryEntry` fields a history row shows. Rows hold this instead of
/// the `@Model` object, so they don't observe the model: when a SwiftData merge sets `coverArtId` or
/// `serverId` again on an existing entry, no row body is invalidated.
///
/// The persistent identifier is its identity, so `ForEach` keeps rows stable across refreshed snapshots
/// without a model reference in the view tree.
nonisolated struct SearchHistoryRowData: Identifiable, Equatable, Sendable {
    let id: PersistentIdentifier
    let coverArtId: String?
    let itemId: String
    let itemType: String
    let displayName: String

    init(entry: SearchHistoryEntry) {
        itemId = entry.itemId
        itemType = entry.itemType
        displayName = entry.displayName
        coverArtId = entry.coverArtId
        id = entry.persistentModelID
    }
}

/// One row of the search history list.
///
/// The row is `Equatable` through its `SearchHistoryRowData`. When the list's `@Query` re-evaluates but
/// produces the same values, SwiftUI compares the rows, finds them equal and skips their bodies, so a
/// burst of SwiftData merge notifications doesn't re-render every row.
struct SearchHistoryEntryRow: View, Equatable {
    let data: SearchHistoryRowData

    var body: some View {
        HStack(spacing: LumaSpacing.m) {
            thumbnail
            Text(LocalizedTitles.shared.item(data.itemId, data.displayName))
                .font(.lumaCellTitle)
                .lineLimit(1)
            Spacer(minLength: 0)
            disclosureChevron
        }
        .padding(.vertical, LumaSpacing.s)
        .padding(.horizontal, LumaSpacing.m)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    /// Artists get a round thumbnail; albums, songs and playlists a rounded square.
    private var thumbnailShape: AnyShape {
        guard data.itemType == "artist" else {
            return AnyShape(RoundedRectangle(cornerRadius: LumaCornerRadius.standard))
        }
        return AnyShape(Circle())
    }

    private var thumbnail: some View {
        CoverArtView(id: data.coverArtId ?? data.itemId, size: 88)
            .frame(width: 44, height: 44)
            .clipShape(thumbnailShape)
    }

    private var disclosureChevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
    }
}
