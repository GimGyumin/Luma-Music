// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import SwiftSonic

struct HomeShelfHeading: View {
    let title: String
    var showsChevron = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var usesIPadLayout: Bool {
        LumaDashboardLayout.usesRegularCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font((usesIPadLayout ? Font.subheadline : .title3).weight(.semibold))
            .foregroundStyle(.secondary)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(usesIPadLayout ? .title3.weight(.semibold) : .title2.bold()).foregroundStyle(.primary)
            if showsChevron && usesIPadLayout {
                chevron
            }
            Spacer(minLength: 0)
            if showsChevron && !usesIPadLayout {
                chevron
            }
        }
        .frame(minHeight: usesIPadLayout ? 28 : 36, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct HomePlaylistShelf: View {
    let playlists: [Playlist]
    let mixes: [PersonalMix]
    var isLoadingMixes = false
    @Environment(\.appContainer) private var container
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var orderedMixes: [PersonalMix] {
        PlaylistRecommendationPolicy.ordered(mixes)
    }

    private var isIPadLayout: Bool {
        LumaDashboardLayout.usesRegularCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }

    private var itemWidth: CGFloat {
        isIPadLayout ? LumaDashboardLayout.regularItemSize : PersonalMixCard.cardWidth
    }

    private var itemSpacing: CGFloat {
        isIPadLayout ? LumaDashboardLayout.regularItemSpacing : 12
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: HomeDestination.libraryPlaylists) {
                HomeShelfHeading(title: String(localized: "Your Playlists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), showsChevron: true)
            }.buttonStyle(.plain)
            if playlists.isEmpty && orderedMixes.isEmpty && !isLoadingMixes {
                Text("Your playlists and personalized mixes appear here.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: itemSpacing) {
                        ForEach(orderedMixes) { mix in
                            NavigationLink(value: HomeDestination.personalMix(mix.kind)) {
                                PersonalMixCard(mix: mix, width: itemWidth)
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(playlists) { playlist in
                            NavigationLink(value: HomeDestination.playlist(playlist)) {
                                VStack(alignment: .leading, spacing: 8) {
                                    PlaylistCoverThumbnail(playlistId: playlist.id,
                                        serverId: container?.serverState.activeServer?.id,
                                        coverArtId: playlist.coverArt ?? playlist.id,
                                        title: playlist.name, size: itemWidth)
                                    Text(playlist.name)
                                        .font(isIPadLayout ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                                        .foregroundStyle(.primary).lineLimit(1)
                                    VStack(alignment: .leading, spacing: 2) {
                                        if !isIPadLayout, let date = playlist.changed {
                                            Text(String(localized: "Updated \(date.formatted(.relative(presentation: .named)))", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                                        }
                                        Text(LumaCountLabel.tracks(playlist.songCount))
                                    }.font(.caption).foregroundStyle(.secondary)
                                }.frame(width: itemWidth, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

/// One album recommendation based on listening history.
struct HomeListenAgainCard: View {
    let recommendation: AlbumListenAgainRecommendation
    @Environment(\.appContainer) private var container

    private var coverArtID: String {
        container?.libraryIndexService.albumArtworkSnapshot[recommendation.albumId]
            ?? recommendation.coverArtId
    }

    var body: some View {
        HomeEditorialAlbumCard(coverArtID: coverArtID,
            eyebrow: String(localized: "Listen Again", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
            title: LocalizedTitles.shared.album(recommendation.albumId, recommendation.albumTitle), subtitle: LocalizedTitles.shared.artist(recommendation.artistName))
    }
}

struct RecommendedStationsShelf: View {
    let artists: [ArtistID3]
    @Environment(\.appContainer) private var container
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var startingArtistID: String?
    @State private var stationTask: Task<Void, Never>?

    private var isIPadLayout: Bool {
        LumaDashboardLayout.usesRegularCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }

    private var itemWidth: CGFloat {
        isIPadLayout ? LumaDashboardLayout.regularItemSize : 160
    }

    private var itemSpacing: CGFloat {
        isIPadLayout ? LumaDashboardLayout.regularItemSpacing : 12
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeShelfHeading(title: String(localized: "Stations for You", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: itemSpacing) {
                    ForEach(Array(artists.enumerated()), id: \.element.id) { index, artist in
                        Button {
                            startStation(artist)
                        } label: {
                            RecommendedStationCard(artist: artist, index: index, width: itemWidth)
                                .overlay(alignment: .topTrailing) {
                                    if startingArtistID == artist.id {
                                        ProgressView().padding(12).background(.regularMaterial, in: Circle()).padding(8)
                                    }
                                }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .onDisappear { stationTask?.cancel(); startingArtistID = nil }
    }

    private func startStation(_ artist: ArtistID3) {
        guard let container, startingArtistID != artist.id else { return }
        stationTask?.cancel()
        startingArtistID = artist.id
        stationTask = Task { @MainActor in
            defer { if !Task.isCancelled, startingArtistID == artist.id { startingArtistID = nil } }
            await ArtistStation.play(artist, in: container)
        }
    }
}

/// Plays an artist and similar artists, shuffled.
@MainActor
enum ArtistStation {
    static func play(_ artist: ArtistID3, in container: AppContainer) async {
        guard let snapshot = await GeneratedPlaylistSource.artistStation(artist)
            .snapshot(in: container, forceRefresh: false), !Task.isCancelled else { return }
        guard !snapshot.tracks.isEmpty else {
            container.toastService.showError(String(localized: "No songs are available for this station.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            return
        }
        do { try await container.playerService.play(tracks: snapshot.tracks.shuffled(), startIndex: 0) }
        catch {
            if !Task.isCancelled { container.toastService.showError(error.localizedDescription) }
        }
    }
}

struct RecommendedStationCard: View {
    let artist: ArtistID3
    let index: Int
    var width: CGFloat = 160
    var body: some View {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack {
                                    LinearGradient(colors: index.isMultiple(of: 2)
                                        ? [Color(hex: "#17465B"), Color(hex: "#2698AB")]
                                        : [Color(hex: "#1B3A6B"), Color(hex: "#55AFF8")],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
                                    CoverArtView(id: artist.coverArt ?? artist.id, size: 280, placeholderSystemImage: "person.fill")
                                        .frame(width: width * 0.72, height: width * 0.72).clipShape(Circle())
                                }
                                .frame(width: width, height: width)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                Text(GeneratedPlaylistSource.artistStation(artist).title)
                                    .font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                                Text("Radio Station").font(.subheadline).foregroundStyle(.secondary)
                            }.frame(width: width, alignment: .leading)
    }
}

struct MoodPlaylistShelf: View {
    private let kinds: [PersonalMixKind] = [.focus, .chill, .getUp]
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isIPadLayout: Bool {
        LumaDashboardLayout.usesRegularCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }

    private var itemWidth: CGFloat {
        isIPadLayout ? LumaDashboardLayout.regularItemSize : 140
    }

    private var itemSpacing: CGFloat {
        isIPadLayout ? LumaDashboardLayout.regularItemSpacing : 12
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeShelfHeading(title: String(localized: "Moods", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: itemSpacing) {
                    ForEach(kinds, id: \.self) { kind in
                        NavigationLink(value: HomeDestination.personalMix(kind)) {
                            MoodPlaylistCard(kind: kind, width: itemWidth)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct MoodPlaylistCard: View {
    let kind: PersonalMixKind
    var width: CGFloat = 140
    var body: some View {
                            VStack(alignment: .leading, spacing: 8) {
                                PersonalMixArtwork(kind: kind, showsTitle: false, showsSymbol: true)
                                    .frame(width: width, height: width)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                Text(String(localized: String.LocalizationValue(kind.localizationKey), bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                                    .font(.body.weight(.semibold)).foregroundStyle(.primary)
                            }.frame(width: width, alignment: .leading)
    }
}

struct SmartShuffleBanner: View {
    let albums: [AlbumID3]
    var isLoading = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 4) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Smart Shuffle", systemImage: "shuffle").font(.headline)
                    Text("Rediscover Your Library").font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                    Text("A new mix, every time").font(.subheadline).foregroundStyle(.white.opacity(0.8))
                    HStack(spacing: 8) {
                        if isLoading { ProgressView().tint(.white) }
                        else { Image(systemName: "play.fill") }
                        Text("Shuffle").font(.headline)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.white.opacity(0.18), in: Capsule())
                }.frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    ForEach(Array(albums.prefix(3).enumerated()), id: \.element.id) { index, album in
                        CoverArtView(id: album.coverArt ?? album.id, size: 240)
                            .frame(width: 82, height: 82)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .rotationEffect(.degrees(Double(index - 1) * 12))
                            .offset(x: CGFloat(index - 1) * 6, y: CGFloat(index - 1) * 30)
                            .shadow(color: .black.opacity(0.3), radius: 6, y: 4)
                    }
                }.frame(width: 100, height: 150)
            }
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 202, alignment: .leading)
            .background(LinearGradient(colors: [Color(hex: "#1B3A6B"), Color(hex: "#55AFF8")], startPoint: .leading, endPoint: .trailing))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }
}

/// Square artwork that flows into a colour field continued from the artwork's
/// lower edge, with the caption on that field (Listen Again, Recently Added).
struct HomeEditorialAlbumCard: View {
    let coverArtID: String
    let eyebrow: String
    let title: String
    let subtitle: String
    @Environment(\.appContainer) private var container
    @State private var field: Color?

    var body: some View {
        HomeFeaturedCard(eyebrow: eyebrow, title: title, subtitle: subtitle, fieldColor: field ?? .black) {
            CoverArtView(id: coverArtID, size: 800, fillsFrame: true)
        }
        .task(id: coverArtID) {
            guard let container else { return }
            if let ready = container.artworkImageCache.preparedPalette(for: coverArtID)?.edgeAnalysis {
                field = Self.captionField(ready.bottomBackground)
                return
            }
            // The thumbnail the cover shows, fetched if need be: without a colour
            // the sleeve would end on black.
            _ = await AlbumCoverPreloadService.prepareTheme(
                for: coverArtID, artworkImageCache: container.artworkImageCache,
                dominantColorExtractor: container.dominantColorExtractor,
                allowNetwork: true, retryVisibleArtwork: true)
            guard !Task.isCancelled,
                  let edge = container.artworkImageCache.preparedPalette(for: coverArtID)?.edgeAnalysis else { return }
            withAnimation(.easeOut(duration: 0.25)) { field = Self.captionField(edge.bottomBackground) }
        }
    }

    /// The caption colour stays close to the artwork's edge, as Music's cards do:
    /// only very bright colours are scaled down (white keeps at least 3 : 1, with
    /// a shadow behind the text). Scaling in linear light preserves the hue.
    static func captionField(_ color: Color) -> Color {
        let resolved = color.resolve(in: EnvironmentValues())
        let luminance = 0.2126 * resolved.linearRed + 0.7152 * resolved.linearGreen + 0.0722 * resolved.linearBlue
        guard luminance > 0.30 else { return Color(resolved) }
        let scale = 0.30 / luminance
        return Color(.sRGBLinear, red: Double(resolved.linearRed * scale),
                     green: Double(resolved.linearGreen * scale), blue: Double(resolved.linearBlue * scale))
    }
}

private struct HomeFeaturedCard<Artwork: View>: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    /// When set, the artwork is shown square and uncropped at the top and
    /// continues into this colour behind the caption.
    var fieldColor: Color? = nil
    @ViewBuilder let artwork: () -> Artwork
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var usesIPadLayout: Bool {
        LumaDashboardLayout.usesRegularCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }

    private var width: CGFloat { usesIPadLayout ? 240 : 262 }

    var body: some View {
        let height = typeSize.isAccessibilitySize ? width * 1.75 : width * 4 / 3
        ZStack(alignment: .bottomLeading) {
            if let fieldColor {
                fieldColor
                // A soft copy of the sleeve under the whole card carries its
                // left-to-right colour into the caption area.
                artwork()
                    .frame(width: height, height: height)
                    .blur(radius: 44, opaque: true)
                    .frame(width: width, height: height)
                    .clipped()
                    .accessibilityHidden(true)
                LinearGradient(stops: [
                    .init(color: fieldColor.opacity(0), location: 0.42),
                    .init(color: fieldColor.opacity(0.55), location: 0.66),
                    .init(color: fieldColor.opacity(0.92), location: 0.86),
                    .init(color: fieldColor, location: 1),
                ], startPoint: .top, endPoint: .bottom)
                VStack(spacing: 0) {
                    artwork()
                        .frame(width: width, height: width)
                        .clipped()
                        // The sharp sleeve fades out gradually instead of ending.
                        .mask(LinearGradient(stops: [
                            .init(color: .black, location: 0.56),
                            .init(color: .black.opacity(0.78), location: 0.72),
                            .init(color: .black.opacity(0.32), location: 0.88),
                            .init(color: .clear, location: 1),
                        ], startPoint: .top, endPoint: .bottom))
                    Spacer(minLength: 0)
                }
                .frame(width: width, height: height, alignment: .top)
            } else {
                artwork()
                    .frame(width: width, height: height)
                    .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.18), .black.opacity(usesIPadLayout ? 0.84 : 0.68)],
                               startPoint: .center, endPoint: .bottom)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(eyebrow).foregroundStyle(.white.opacity(0.78))
                Text(title).fontWeight(.semibold).lineLimit(typeSize.isAccessibilitySize ? 3 : (usesIPadLayout ? 1 : 3))
                if !subtitle.isEmpty {
                    Text(subtitle).foregroundStyle(.white.opacity(0.88)).lineLimit(2)
                }
            }
            .font(usesIPadLayout ? .subheadline : .body)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if !usesIPadLayout, fieldColor == nil {
                    Rectangle().fill(.ultraThinMaterial)
                        .mask(LinearGradient(colors: [.clear, .black, .black], startPoint: .top, endPoint: .bottom))
                }
            }
        }
        .foregroundStyle(.white)
        .frame(width: width, height: height)
        .background(.black)
        .clipShape(RoundedRectangle(cornerRadius: usesIPadLayout ? LumaCornerRadius.large : 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: usesIPadLayout ? LumaCornerRadius.large : 16)
            .strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}

struct HomeFeaturedAlbumsShelf: View {
    let listenAgain: AlbumListenAgainRecommendation?
    let recentlyAdded: [AlbumID3]
    let featuredMixes: [PersonalMix]
    let favoriteCount: Int
    var newMusic: PersonalMix? = nil
    var latestRelease: AlbumID3? = nil
    var stationArtists: [ArtistID3] = []
    @Namespace private var albumNamespace
    @Environment(\.appContainer) private var container
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var usesIPadLayout: Bool {
        LumaDashboardLayout.usesRegularCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }

    private var featuredSpacing: CGFloat {
        usesIPadLayout ? LumaSpacing.xl : LumaSpacing.m
    }

    var body: some View {
        let latest = latestRelease ?? recentlyAdded.first { $0.id != listenAgain?.albumId } ?? recentlyAdded.first
        if favoriteCount > 0 || listenAgain != nil || latest != nil || newMusic != nil || !featuredMixes.isEmpty {
            VStack(alignment: .leading, spacing: usesIPadLayout ? LumaSpacing.m : LumaSpacing.l) {
                HomeShelfHeading(title: String(localized: "Top Picks", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: featuredSpacing) {
                        if favoriteCount > 0 { favoritesCard }
                        if let newMusic { newMusicCard(newMusic) }
                        if let listenAgain {
                            NavigationLink(value: HomeDestination.albumById(id: listenAgain.albumId,
                                name: listenAgain.albumTitle, subtitle: listenAgain.artistName,
                                coverArtId: listenAgain.coverArtId)) {
                                HomeListenAgainCard(recommendation: listenAgain)
                            }.buttonStyle(.plain)
                        }
                        if let artist = stationArtists.first { stationCard(artist) }
                        if let album = latest {
                            AlbumNavigationLink(album: album, namespace: albumNamespace) { sourceID, namespace in
                                HomeEditorialAlbumCard(
                                    coverArtID: container?.libraryIndexService.albumArtworkSnapshot[album.id] ?? album.coverArt ?? album.id,
                                    eyebrow: latestRelease == nil
                                        ? String(localized: "Recently Added", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                                        : String(localized: "Latest Release", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                                    title: album.shownName, subtitle: album.shownArtist ?? "")
                                    .lumaMatchedTransitionSource(id: sourceID, in: namespace)
                            }.buttonStyle(.plain).albumLongPressMenu(album)
                        }
                        ForEach(featuredMixes) { featuredMix in
                            NavigationLink(value: HomeDestination.personalMix(featuredMix.kind)) {
                                HomeFeaturedCard(
                                    eyebrow: String(localized: "Made for you", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                                    title: String(localized: String.LocalizationValue(featuredMix.kind.localizationKey), bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                                    subtitle: LumaCountLabel.tracks(featuredMix.tracks.count)
                                ) {
                                    PersonalMixArtwork(kind: featuredMix.kind, showsTitle: !usesIPadLayout,
                                                       showsSymbol: usesIPadLayout)
                                        .aspectRatio(1, contentMode: .fit)
                                        .frame(maxHeight: .infinity, alignment: .top)
                                        .background(Color(hex: featuredMix.kind.gradientHexes.bottom))
                                        .accessibilityHidden(true)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollClipDisabled(!usesIPadLayout)
            }
        }
    }

    /// The weekly mix of newly added music, with the artists in it.
    private func newMusicCard(_ mix: PersonalMix) -> some View {
        NavigationLink(value: HomeDestination.personalMix(mix.kind)) {
            HomeFeaturedCard(
                eyebrow: String(localized: "Made for you", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                title: mix.artistNames.formatted(.list(type: .and).locale(AppUILanguage.locale)),
                subtitle: ""
            ) {
                ZStack {
                    LinearGradient(colors: [Color(hex: "#F0455E"), Color(hex: "#F6919D"), Color(hex: "#F4BCC0")],
                                   startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [Color(hex: "#D91F6B").opacity(0.75), .clear],
                                   center: UnitPoint(x: 0.68, y: 0.22), startRadius: 4, endRadius: 190)
                    Text(verbatim: "New\nMusic")
                        .font(.system(size: 50, weight: .bold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                }
                .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "New Music", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
    }

    /// The first station artist with two more beside them on a red field.
    private func stationCard(_ artist: ArtistID3) -> some View {
        Button {
            guard let container else { return }
            Task { await ArtistStation.play(artist, in: container) }
        } label: {
            HomeFeaturedCard(
                eyebrow: String(localized: "Featuring \(artist.shownName)", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                title: GeneratedPlaylistSource.artistStation(artist).title,
                subtitle: ""
            ) {
                GeometryReader { geometry in
                    let side = geometry.size.width
                    ZStack {
                        LinearGradient(colors: [Color(hex: "#5E1008"), Color(hex: "#B82315"), Color(hex: "#E63326")],
                                       startPoint: .top, endPoint: .bottom)
                        ForEach(Array(stationArtists.prefix(3).enumerated()), id: \.element.id) { index, item in
                            let layout = Self.stationCircles[index]
                            CoverArtView(id: item.coverArt ?? item.id, size: 400, placeholderSystemImage: "person.fill")
                                .frame(width: side * layout.size, height: side * layout.size)
                                .clipShape(Circle())
                                .position(x: side * layout.x, y: side * layout.y) // grid: ok poster composition
                        }
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
    }

    /// Size and centre of the poster's circles, as fractions of the card width.
    private static var stationCircles: [(size: CGFloat, x: CGFloat, y: CGFloat)] {
        [(0.60, 0.37, 0.35), (0.33, 0.77, 0.64), (0.29, 0.46, 0.80)]
    }

    private var favoritesCard: some View {
        DetailNavigationLink(destination: .libraryFavorites) {
            HomeFeaturedCard(
                eyebrow: String(localized: "Your Playlists", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                title: String(localized: "Favorite Songs", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                subtitle: String(localized: "All the songs you favorited", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            ) {
                GeometryReader { geometry in
                    let side = geometry.size.width - 56
                    VStack(spacing: 0) {
                        RoundedRectangle(cornerRadius: LumaCornerRadius.standard)
                            .fill(Color(white: 0.93))
                            .frame(width: side, height: side)
                            .overlay {
                                Image(systemName: "star.fill")
                                    .font(.system(size: side * 0.55, weight: .semibold))
                                    .foregroundStyle(Color(hex: "#E63E45"))
                            }
                            .padding(.top, 28)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                }
                .background(Color(white: 0.61))
                .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
    }
}
