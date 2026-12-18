// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import AppIntents
import WidgetKit

struct RecentWidget: Widget {
    let kind = WidgetKind.recent

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RecentProvider()) { entry in
            PlaybackWidgetView(entry: entry)
        }
        .configurationDisplayName(Text(WidgetChrome.recentlyPlayed))
        .description(Text(WidgetChrome.text(
            korean: "최근 재생한 음악을 모두 찾고 현재 재생 중인 음악을 봅니다.",
            english: "Find everything you played recently and see what is playing now."
        )))
        .supportedFamilies(PlaybackWidgetView.families)
        .contentMarginsDisabled()
    }
}

/// The playback card of both widgets: now playing on top, recent plays below on
/// the larger sizes. Content margins are drawn here so the lower section of the
/// large sizes can reach the widget's edges.
struct PlaybackWidgetView: View {
    let entry: RecentEntry
    @Environment(\.widgetFamily) private var family

    static var families: [WidgetFamily] {
        var families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge]
        if #available(iOS 27.0, *) { families.append(.systemExtraLargePortrait) }
        return families
    }

    private static let margin: CGFloat = 16

    var body: some View {
        Group {
            if let featured = entry.featured {
                switch family {
                case .systemSmall: small(featured)
                case .systemMedium: header(featured, coverSide: nil).padding(Self.margin)
                case .systemLarge: tall(featured, headerSide: 106, rowCount: 3)
                default: tall(featured, headerSide: 116, rowCount: 6)
                }
            } else {
                RecentEmptyState().padding(Self.margin)
            }
        }
        .lumaWidgetBackground(entry.featured == nil ? nil : entry.palette)
    }

    // MARK: Small

    private func small(_ featured: SharedTrackInfo) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            linked(featured) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 8) {
                        cover(entry.featuredImage, radius: 7)
                            .frame(maxWidth: 56, maxHeight: 56)
                        Spacer(minLength: 0)
                        WidgetMusicNote()
                    }
                    Spacer(minLength: 6)
                    Text(featured.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Text(featured.artist)
                        .font(.system(size: 15))
                        .foregroundStyle(entry.palette.secondary)
                        .lineLimit(1)
                }
            }
            playPill(featured)
                .padding(.top, 7)
        }
        .padding(Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Header (medium, and the top of the large sizes)

    private func header(_ featured: SharedTrackInfo, coverSide: CGFloat?) -> some View {
        HStack(spacing: 16) {
            linked(featured) {
                cover(entry.featuredImage, radius: 9)
                    .frame(width: coverSide, height: coverSide)
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                linked(featured) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.featuredLabel)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(entry.palette.secondary)
                            .lineLimit(1)
                        Text(featured.title)
                            .font(.system(size: 18, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Text(featured.artist)
                            .font(.system(size: 18))
                            .foregroundStyle(entry.palette.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                playPill(featured)
                    .padding(.top, 8)
            }
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: coverSide)
        .overlay(alignment: .topTrailing) { WidgetMusicNote() }
    }

    // MARK: Large sizes

    private func tall(_ featured: SharedTrackInfo, headerSide: CGFloat, rowCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(featured, coverSide: headerSide)
                .padding([.horizontal, .top], Self.margin)
                .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 8) {
                Text(WidgetChrome.recentlyPlayed)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(entry.palette.secondary)
                // Rows share the remaining height, so they fit every phone size.
                GeometryReader { geometry in
                    let spacing: CGFloat = 11
                    let side = max(28, min(52, (geometry.size.height - spacing * CGFloat(rowCount - 1))
                                           / CGFloat(rowCount)))
                    VStack(alignment: .leading, spacing: spacing) {
                        ForEach(entry.rows.prefix(rowCount), id: \.id) { row($0, side: side) }
                    }
                }
            }
            .padding(.horizontal, Self.margin)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.black.opacity(0.06))
        }
    }

    private func row(_ item: SharedTrackInfo, side: CGFloat) -> some View {
        HStack(spacing: 12) {
            linked(item) {
                HStack(spacing: 12) {
                    cover(entry.image(for: item), radius: 6)
                        .frame(width: side, height: side)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.title)
                            .font(.system(size: 16))
                            .lineLimit(item.artist.isEmpty ? 2 : 1)
                        if !item.artist.isEmpty {
                            Text(item.artist)
                                .font(.system(size: 16))
                                .foregroundStyle(entry.palette.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            // Outside the link, so the tap plays instead of opening the app.
            Button(intent: WidgetPlayTrackIntent(trackID: item.id, serverID: item.serverID)) {
                WidgetCircularPlayIndicator(size: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(WidgetChrome.play))
        }
        .frame(height: side)
    }

    // MARK: Pieces

    private func cover(_ image: PlatformImage?, radius: CGFloat) -> some View {
        WidgetCoverArtView(image: image, cornerRadius: radius)
            .aspectRatio(1, contentMode: .fit)
    }

    /// Resumes the current track; with nothing loaded it plays the featured item.
    @ViewBuilder
    private func playPill(_ featured: SharedTrackInfo) -> some View {
        if entry.isCurrent {
            WidgetPlayPillButton(isPlaying: entry.isPlaying, height: 30)
        } else {
            Button(intent: WidgetPlayTrackIntent(trackID: featured.id, serverID: featured.serverID)) {
                WidgetPlayPillLabel(title: WidgetChrome.play, height: 30)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func linked<Content: View>(_ item: SharedTrackInfo, @ViewBuilder content: () -> Content) -> some View {
        if let url = RecentDeepLink.url(for: item) {
            Link(destination: url, label: content)
        } else {
            content()
        }
    }
}

struct RecentEmptyState: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            WidgetMusicNote()
            Spacer(minLength: 0)
            Text(WidgetChrome.text(korean: "아직 재생한 음악이 없습니다", english: "Nothing played yet"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
            Text(WidgetChrome.text(korean: "Luma에서 음악을 재생하십시오.", english: "Play something in Luma."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

enum RecentDeepLink {
    static func url(for item: SharedTrackInfo) -> URL? {
        guard let serverID = item.serverID, UUID(uuidString: serverID) != nil else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let local = item.id.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "luma://song/\(serverID)/\(local)")
    }
}
