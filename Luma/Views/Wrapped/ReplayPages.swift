// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI
import OSLog

/// A Replay detail page: a large two-line title over its content.
struct ReplayPage<Content: View>: View {
    let title: String
    var shareText: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LumaSpacing.l) {
                Text(title)
                    .font(.largeTitle.bold())
                    .padding(.horizontal, ReplayLayout.margin)
                    .accessibilityAddTraits(.isHeader)
                content()
            }
            .padding(.bottom, LumaSpacing.xxl)
        }
        .miniPlayerBottomMargin()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let shareText {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: shareText) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel(Text("Share"))
                }
            }
        }
    }
}

private let replayColumns = [GridItem(.flexible(), spacing: ReplayLayout.gap, alignment: .top),
                             GridItem(.flexible(), spacing: ReplayLayout.gap, alignment: .top)]

struct ReplaySongListPage: View {
    let title: String
    let items: [ReplaySongPages.Item]
    let shareText: String

    @Environment(\.appContainer) private var container

    var body: some View {
        ReplayPage(title: title, shareText: shareText) {
            HStack(spacing: ReplayLayout.gap) {
                playButton("Play", systemImage: "play.fill") { play(items.map(\.song), at: 0) }
                playButton("Shuffle", systemImage: "shuffle") { play(items.map(\.song).shuffled(), at: 0) }
            }
            .padding(.horizontal, ReplayLayout.margin)

            VStack(spacing: LumaSpacing.s) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    ReplaySongRow(song: item.song, rank: item.rank, eyebrow: item.eyebrow, detail: item.detail) {
                        play(items.map(\.song), at: index)
                    }
                    if index < items.count - 1 { Divider().padding(.leading, 64) }
                }
            }
            .padding(.horizontal, ReplayLayout.margin)
        }
    }

    private func playButton(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 12))
        .controlSize(.large)
        .disabled(items.isEmpty)
    }

    private func play(_ songs: [DisplayableSong], at index: Int) {
        ReplayPlayback.play(songs, at: index, container: container)
    }
}

@MainActor
enum ReplayPlayback {
    static func play(_ songs: [DisplayableSong], at index: Int, container: AppContainer?) {
        guard songs.indices.contains(index) else { return }
        Task {
            do { try await container?.playerService.play(tracks: songs, startIndex: index) }
            catch { Logger.player.error("[PLAYBACK] replay play failed: \(error.logSummary, privacy: .public)") }
        }
    }
}

struct ReplayArtistListPage: View {
    let title: String
    let artists: [TopArtistEntry]
    let shareText: String

    var body: some View {
        ReplayPage(title: title, shareText: shareText) {
            ForEach(artists) { artist in
                NavigationLink(value: HomeDestination.artistById(id: artist.artistId, name: artist.name,
                                                                 coverArtId: artist.artistId)) {
                    HStack(spacing: ReplayLayout.gap) {
                        CoverArtCard(id: artist.artistId, size: 64, cornerRadius: 32)
                        Text(verbatim: "\(artist.rank)").font(.title3.bold()).monospacedDigit().frame(minWidth: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(LocalizedTitles.shared.artist(artist.name)).lineLimit(1)
                            Text(ReplayFormat.amount(seconds: artist.totalSecondsListened, plays: artist.playCount))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, ReplayLayout.margin)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Albums two across, for a period or one per month.
struct ReplayAlbumGridPage: View {
    struct Item: Identifiable {
        let id: String
        let album: TopAlbumEntry
        let coverID: String
        let eyebrow: String
    }

    let title: String
    let items: [Item]
    var showsAmount = true
    let shareText: String

    var body: some View {
        ReplayPage(title: title, shareText: shareText) {
            LazyVGrid(columns: replayColumns, spacing: LumaSpacing.xl) {
                ForEach(items) { item in
                    ReplayAlbumCard(album: item.album, coverID: item.coverID, eyebrow: item.eyebrow,
                                    showsAmount: showsAmount)
                }
            }
            .padding(.horizontal, ReplayLayout.margin)
        }
    }
}

/// A month's leading artist in a circle.
struct ReplayMonthArtist: View {
    let month: String
    let artist: TopArtistEntry

    var body: some View {
        NavigationLink(value: HomeDestination.artistById(id: artist.artistId, name: artist.name,
                                                         coverArtId: artist.artistId)) {
            VStack(spacing: 2) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { CoverArtView(id: artist.artistId, size: 500, cornerRadius: 0, contentMode: .fill) }
                    .clipShape(Circle())
                    .padding(.bottom, LumaSpacing.s)
                Text(month).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text(LocalizedTitles.shared.artist(artist.name)).multilineTextAlignment(.center).lineLimit(2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

struct ReplayMonthArtistsPage: View {
    let months: [ReplayModel.Month]
    let year: Int

    var body: some View {
        ReplayPage(title: ReplayFormat.text("Monthly Top Artists")) {
            LazyVGrid(columns: replayColumns, spacing: LumaSpacing.xl) {
                ForEach(months) { month in
                    if let artist = month.data.topArtists.first {
                        ReplayMonthArtist(month: ReplayFormat.monthName(month.month, year: year), artist: artist)
                    }
                }
            }
            .padding(.horizontal, ReplayLayout.margin)
        }
    }
}

struct ReplayMilestoneListPage: View {
    let milestones: [ReplayMilestone]

    var body: some View {
        ReplayPage(title: ReplayFormat.text("Milestones")) {
            LazyVGrid(columns: replayColumns, spacing: ReplayLayout.gap) {
                ForEach(milestones) { ReplayMilestoneCard(milestone: $0) }
            }
            .padding(.horizontal, ReplayLayout.margin)
        }
    }
}

struct ReplayMilestonePage: View {
    let milestone: ReplayMilestone

    private var achieved: String { ReplayFormat.text("Achieved \(ReplayFormat.day(milestone.achieved))") }

    var body: some View {
        VStack(spacing: LumaSpacing.l) {
            Spacer()
            ReplayMedal(milestone: milestone)
                .aspectRatio(1, contentMode: .fit)
                .padding(.horizontal, LumaSpacing.xxxxl)
            Spacer()
            Text(ReplayMedal.title(milestone.kind)).font(.title)
            Text(achieved).font(.headline).foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(ReplayMedal.title(milestone.kind))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: "\(ReplayMedal.title(milestone.kind)): \(ReplayFormat.number(milestone.threshold)) — \(achieved)") {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel(Text("Share"))
            }
        }
        .accessibilityElement(children: .combine)
    }
}
