// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import WidgetKit

/// Pinned items at every widget size: one item, a row of four, or a grid of six.
struct PinnedWidgetView: View {
    let entry: PinnedEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let first = entry.items.first {
                switch family {
                case .systemSmall: small(first)
                case .systemLarge: large
                // systemMedium, and any other family the system might hand us.
                default: medium
                }
            } else {
                PinnedEmptyState()
            }
        }
        .lumaWidgetBackground()
    }

    private func small(_ item: SharedPinnedItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header(noteSize: 18)
            Spacer(minLength: 0)
            tile(item, coverSize: 72, titleSize: 12)
            Spacer(minLength: 0)
        }
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 8) {
            header(noteSize: 18)
            HStack(alignment: .top, spacing: 12) {
                ForEach(entry.items.prefix(4), id: \.id) { tile($0, coverSize: 62, titleSize: 13) }
            }
            Spacer(minLength: 0)
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(noteSize: 19)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3), spacing: 14) {
                ForEach(entry.items.prefix(6), id: \.id) { tile($0, coverSize: 96, titleSize: 13) }
            }
            Spacer(minLength: 0)
        }
    }

    private func header(noteSize: CGFloat) -> some View {
        WidgetSectionHeader(title: WidgetChrome.text(korean: "고정", english: "Pinned"), noteSize: noteSize)
    }

    private func tile(_ item: SharedPinnedItem, coverSize: CGFloat, titleSize: CGFloat) -> some View {
        PinnedTileView(item: item, image: entry.coverImages[item.coverArtFilename ?? ""],
                       coverSize: coverSize, titleSize: titleSize)
    }
}

private struct PinnedEmptyState: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            WidgetMusicNote(size: 22)
            Spacer(minLength: 0)
            Text(WidgetChrome.text(korean: "고정한 항목이 없습니다", english: "Nothing pinned yet"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
            Text(WidgetChrome.text(
                korean: "Luma에서 앨범이나 플레이리스트를 고정하십시오.",
                english: "Pin albums or playlists in Luma."
            ))
            .font(.system(size: 12))
            .foregroundStyle(.primary.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
