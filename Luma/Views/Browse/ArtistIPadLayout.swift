// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

enum ArtistIPadLayout {
    static let portraitSide: CGFloat = 184
    static let releaseArtworkSide: CGFloat = 164
    static let albumArtworkSide: CGFloat = 232
    static let standardReleaseSide: CGFloat = 208
    static let pageInset = LumaSpacing.xxxl
    static let trackPreviewCount = 6
}

struct ArtistIPadHighlightsLayout: Layout {
    var stacksSections: Bool
    private let spacing = LumaSpacing.xxl
    private let minimumCombinedWidth: CGFloat = 824

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposedWidth = proposal.width ?? minimumCombinedWidth
        let width = proposedWidth.isFinite ? proposedWidth : minimumCombinedWidth
        let horizontal = usesColumns(width: width, count: subviews.count)
        let proposals = sectionProposals(width: width, horizontal: horizontal, count: subviews.count)
        let heights = zip(subviews, proposals).map { subview, proposal in
            subview.sizeThatFits(proposal).height
        }
        let height = horizontal ? (heights.max() ?? 0)
            : heights.reduce(0, +) + CGFloat(max(0, subviews.count - 1)) * spacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let horizontal = usesColumns(width: bounds.width, count: subviews.count)
        let proposals = sectionProposals(width: bounds.width, horizontal: horizontal, count: subviews.count)
        var origin = bounds.origin
        for (subview, proposal) in zip(subviews, proposals) {
            subview.place(at: origin, anchor: .topLeading, proposal: proposal)
            if horizontal {
                origin.x += (proposal.width ?? 0) + spacing
            } else {
                origin.y += subview.sizeThatFits(proposal).height + spacing
            }
        }
    }

    private func usesColumns(width: CGFloat, count: Int) -> Bool {
        count == 2 && width >= minimumCombinedWidth && !stacksSections
    }

    private func sectionProposals(width: CGFloat, horizontal: Bool, count: Int) -> [ProposedViewSize] {
        guard horizontal else {
            return Array(repeating: ProposedViewSize(width: width, height: nil), count: count)
        }
        let release = max(320, (width - spacing) / 3)
        return [ProposedViewSize(width: release, height: nil),
                ProposedViewSize(width: width - release - spacing, height: nil)]
    }
}

struct ArtistIPadTrackGrid<Items: RandomAccessCollection, ID: Hashable, Content: View>: View {
    let items: Items
    let id: KeyPath<Items.Element, ID>
    @ViewBuilder var content: (Items.Element) -> Content

    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 56
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let count = items.count
        let rows = Array(repeating: GridItem(.fixed(rowHeight), spacing: 0), count: min(count, 3))
        ScrollView(.horizontal) {
            LazyHGrid(rows: rows, spacing: LumaSpacing.xl) {
                ForEach(items, id: id) { item in
                    content(item)
                        .containerRelativeFrame(.horizontal) { width, _ in
                            width >= 600 && !dynamicTypeSize.isAccessibilitySize && count > 3
                                ? (width - LumaSpacing.xl) / 2 : width
                        }
                }
            }
        }
        .scrollIndicators(.hidden)
        .frame(height: rowHeight * CGFloat(rows.count))
    }
}

struct ArtistIPadTrackRow<Artwork: View, Actions: View>: View {
    let title: String
    let subtitle: String?
    let showsDivider: Bool
    let play: () -> Void
    @ViewBuilder var artwork: Artwork
    @ViewBuilder var actions: Actions

    private let artworkSide: CGFloat = 48

    var body: some View {
        HStack(spacing: LumaSpacing.xs) {
            Button(action: play) {
                HStack(spacing: LumaSpacing.m) {
                    artwork
                        .frame(width: artworkSide, height: artworkSide)
                        .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.s))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(.lumaBody)
                            .lineLimit(1)
                        if let subtitle {
                            Text(subtitle)
                                .font(.lumaCaption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button("Play", action: play)
                actions
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel(Text("More options"))
        }
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Divider()
                    .padding(.leading, artworkSide + LumaSpacing.m)
                    .allowsHitTesting(false)
            }
        }
    }
}
