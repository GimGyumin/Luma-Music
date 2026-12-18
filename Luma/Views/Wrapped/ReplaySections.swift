// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI
import OSLog

enum ReplayLayout {
    static let margin: CGFloat = LumaSpacing.xl
    static let gap: CGFloat = LumaSpacing.m
}

/// A section title that opens the full list when there is one.
struct ReplayHeader<Destination: View>: View {
    let title: String
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: LumaSpacing.xs) {
                Text(title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.right")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, ReplayLayout.margin)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A horizontal shelf that snaps item by item.
struct ReplayShelf<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: ReplayLayout.gap) { content() }
                .scrollTargetLayout()
        }
        .contentMargins(.horizontal, ReplayLayout.margin, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
    }
}

// MARK: - Artists

/// A tall portrait card with its rank, name and listening time.
struct ReplayArtistCard: View {
    let artist: TopArtistEntry

    var body: some View {
        NavigationLink(value: HomeDestination.artistById(id: artist.artistId, name: artist.name,
                                                         coverArtId: artist.artistId)) {
            Color.black
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay {
                    CoverArtView(id: artist.artistId, size: 700, tier: .hero, cornerRadius: 0, contentMode: .fill)
                }
                .overlay {
                    LinearGradient(colors: [.clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .topLeading) {
                    Text(verbatim: "\(artist.rank)")
                        .font(.system(size: 48, weight: .bold))
                        .shadow(color: .black.opacity(0.5), radius: 6)
                        .padding(LumaSpacing.l)
                }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 2) {
                        Text(LocalizedTitles.shared.artist(artist.name)).font(.headline).lineLimit(2)
                        Text(ReplayFormat.amount(seconds: artist.totalSecondsListened, plays: artist.playCount))
                            .font(.subheadline)
                            .opacity(0.85)
                    }
                    .multilineTextAlignment(.center)
                    .padding(LumaSpacing.l)
                }
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .containerRelativeFrame(.horizontal) { width, _ in width * 0.7 }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Songs

/// One ranked song: artwork, rank (or month), title, detail and the song menu.
struct ReplaySongRow: View {
    let song: DisplayableSong
    var rank: Int? = nil
    var eyebrow: String? = nil
    let detail: String
    let play: () -> Void

    var body: some View {
        HStack(spacing: ReplayLayout.gap) {
            Button(action: play) {
                HStack(spacing: ReplayLayout.gap) {
                    CoverArtCard(id: song.coverArtId ?? song.id, size: 52, cornerRadius: 6)
                    if let rank {
                        Text(verbatim: "\(rank)")
                            .font(.title3.bold())
                            .monospacedDigit()
                            .frame(minWidth: 26)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        if let eyebrow {
                            Text(eyebrow).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        Text(song.shownTitle).lineLimit(1)
                        Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Color.clear
                .frame(width: 32, height: 44)
                .modifier(SongContextMenuModifier(song: song, coverImage: nil, asButton: true))
        }
        .songContextMenu(song: song)
    }
}

/// Songs in pages of rows that scroll sideways.
struct ReplaySongPages: View {
    struct Item: Identifiable {
        let id: String
        let song: DisplayableSong
        var rank: Int? = nil
        var eyebrow: String? = nil
        let detail: String
    }

    let items: [Item]
    let rowsPerPage: Int
    let play: (Int) -> Void

    private var pages: [[(offset: Int, element: Item)]] {
        let indexed = Array(items.enumerated())
        return stride(from: 0, to: indexed.count, by: rowsPerPage).map {
            Array(indexed[$0..<min($0 + rowsPerPage, indexed.count)])
        }
    }

    var body: some View {
        ReplayShelf {
            ForEach(Array(pages.enumerated()), id: \.offset) { _, page in
                VStack(spacing: LumaSpacing.s) {
                    ForEach(page, id: \.element.id) { entry in
                        ReplaySongRow(song: entry.element.song, rank: entry.element.rank,
                                      eyebrow: entry.element.eyebrow, detail: entry.element.detail) {
                            play(entry.offset)
                        }
                        if entry.element.id != page.last?.element.id {
                            Divider().padding(.leading, 64)
                        }
                    }
                }
                .containerRelativeFrame(.horizontal) { width, _ in width - LumaSpacing.xl }
            }
        }
    }
}

// MARK: - Albums

/// A square sleeve with its rank (or month), title, artist and listening time.
struct ReplayAlbumCard: View {
    let album: TopAlbumEntry
    let coverID: String
    let eyebrow: String
    var showsAmount = true

    var body: some View {
        NavigationLink(value: HomeDestination.albumById(id: album.albumId, name: album.title,
                                                        subtitle: album.artistName, coverArtId: coverID)) {
            VStack(alignment: .leading, spacing: 2) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { CoverArtView(id: coverID, size: 500, cornerRadius: 0, contentMode: .fill) }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.bottom, LumaSpacing.s)
                Text(eyebrow).font(.subheadline.weight(.medium))
                Text(album.title).lineLimit(1)
                Text(LocalizedTitles.shared.artist(album.artistName)).foregroundStyle(.secondary).lineLimit(1)
                if showsAmount {
                    Text(ReplayFormat.amount(seconds: album.totalSecondsListened, plays: album.playCount))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Genres

struct ReplayGenreCard: View {
    let genres: [String]
    let shareText: String

    private static let opacities: [Double] = [1, 0.8, 0.6, 0.42, 0.28]

    var body: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            ForEach(Array(genres.prefix(5).enumerated()), id: \.offset) { index, genre in
                Text(genre)
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .opacity(Self.opacities[min(index, Self.opacities.count - 1)])
            }
        }
        .frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading)
        .padding(LumaSpacing.xl)
        .foregroundStyle(.white)
        .background { ReplayDarkCard() }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            ReplayShareButton(text: shareText).padding(LumaSpacing.l)
        }
        .padding(.horizontal, ReplayLayout.margin)
    }
}

struct ReplayShareButton: View {
    let text: String

    var body: some View {
        ShareLink(item: text) {
            Image(systemName: "square.and.arrow.up")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(.white.opacity(0.14), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Share"))
    }
}

// MARK: - Compared with last year

/// This year's leader against last year's.
struct ReplayComparisonCard: View {
    struct Side {
        let year: Int
        let name: String
        let value: String
        let coverID: String
    }

    let title: String
    let current: Side
    let previous: Side
    var roundArtwork = true

    var body: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.xl) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.8)
                Text("Compared").font(.title3.weight(.semibold)).opacity(0.7)
            }
            side(current, artworkLeading: false)
            Spacer(minLength: 0)
            side(previous, artworkLeading: true)
        }
        .padding(LumaSpacing.xl)
        .padding(.bottom, LumaSpacing.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
        .background { ReplayDarkCard() }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            ReplayShareButton(text: "\(title)\n\(ReplayFormat.yearName(current.year)) \(current.name)\n\(ReplayFormat.yearName(previous.year)) \(previous.name)")
                .padding(LumaSpacing.m)
        }
        .containerRelativeFrame(.horizontal) { width, _ in width * 0.78 }
        .frame(minHeight: 400)
    }

    private func side(_ side: Side, artworkLeading: Bool) -> some View {
        HStack(spacing: ReplayLayout.gap) {
            if artworkLeading { artwork(side) }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: String(side.year)).font(.subheadline.weight(.semibold)).opacity(0.6)
                Text(side.name).font(.title3).lineLimit(2)
                Text(side.value).opacity(0.6)
            }
            Spacer(minLength: 0)
            if !artworkLeading { artwork(side) }
        }
    }

    private func artwork(_ side: Side) -> some View {
        CoverArtCard(id: side.coverID, size: 78, cornerRadius: roundArtwork ? 39 : 6)
    }
}

// MARK: - Milestones

struct ReplayMilestoneCard: View {
    let milestone: ReplayMilestone

    var body: some View {
        NavigationLink {
            ReplayMilestonePage(milestone: milestone)
        } label: {
            VStack(spacing: LumaSpacing.l) {
                ReplayMedal(milestone: milestone)
                    .aspectRatio(1, contentMode: .fit)
                    .padding(LumaSpacing.l)
                VStack(spacing: 2) {
                    Text(ReplayMedal.title(milestone.kind)).font(.headline)
                    Text(ReplayFormat.text("Achieved \(ReplayFormat.day(milestone.achieved))"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(LumaSpacing.l)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
