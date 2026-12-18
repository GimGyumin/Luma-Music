// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import OSLog
import UniformTypeIdentifiers

extension PlaylistDetailView {
    // MARK: - Header

    /// The immersive first row: the cover (stretching on over-scroll), an optional
    /// title drawn on generated covers, and the title block and actions at its foot.
    func playlistHeader(vm: PlaylistDetailViewModel?) -> some View {
        ZStack(alignment: .topLeading) {
            stretchingHeroCover

            // Generated covers carry their title, as Music's do. A photo or server
            // cover is shown as it is, without a title drawn over it.
            if let gradientSpec, generatedSource == nil {
                generatedCoverTitle(on: gradientSpec, vm: vm)
            }

            heroFooter(vm: vm)
        }
        .frame(height: heroHeight)
        .frame(maxWidth: .infinity)
    }

    /// The cover sits in the scrolling content, so it moves up with the list, and
    /// bleeds under the transparent navigation bar. Pulling down past the top grows
    /// it upward instead of uncovering the page colour behind it.
    private var stretchingHeroCover: some View {
        GeometryReader { proxy in
            let overscroll = max(0, proxy.frame(in: .global).minY)
            heroCoverArtwork
                .frame(width: proxy.size.width, height: heroHeight + overscroll)
                .offset(y: -overscroll)
                .id(coverRefreshID)
        }
        .frame(height: heroHeight)
    }

    @ViewBuilder
    private var heroCoverArtwork: some View {
        if let generatedSource {
            PersonalMixArtwork(kind: generatedSource.mixKind ?? .essentials, showsTitle: false)
                .overlay {
                    LinearGradient(colors: [.clear, bodyColor], startPoint: .top, endPoint: .bottom)
                }
        } else {
            let meltColor: Color? = atmosphere.isThemed ? atmosphere.gradientTop : nil
            PlaylistThemedBackground(
                coverArtId: effectiveCoverArtId,
                coverImage: initialCoverImage,
                theme: theme,
                heroHeight: heroHeight,
                gradientSpec: gradientSpec,
                meltTargetColor: meltColor
            )
        }
    }

    /// The loaded name once there is one, otherwise the name the page opened with.
    private func heroPlaylistName(_ vm: PlaylistDetailViewModel?) -> String {
        guard let loadedName = vm?.name, !loadedName.isEmpty else { return initialName }
        return loadedName
    }

    private func generatedCoverTitle(on spec: PlaylistGradientSpec, vm: PlaylistDetailViewModel?) -> some View {
        Text(heroPlaylistName(vm))
            .font(.system(size: heroTitleSize, weight: .bold))
            .foregroundStyle(PlaylistCoverInk.title(on: spec))
            .lineLimit(3)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, LumaSpacing.xxxl)
            .padding(.top, 104)
            .modifier(PlaylistSearchTitleOffset(search: search))
            .accessibilityHidden(true)
    }

    private func heroFooter(vm: PlaylistDetailViewModel?) -> some View {
        VStack(spacing: LumaSpacing.l) {
            playlistTitleBlock(vm: vm, alignment: .center, showsMetadata: false)
                .padding(.horizontal, LumaSpacing.xxxl)

            playlistActionBar(vm: vm, playMaxWidth: 180, controlSize: 52)
                .padding(.horizontal, LumaSpacing.l)

            if let vm, vm.isDownloadingPlaylist {
                heroDownloadProgress(vm)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, LumaSpacing.xl)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func heroDownloadProgress(_ vm: PlaylistDetailViewModel) -> some View {
        PlaylistDownloadProgressView(
            songs: vm.songs,
            total: vm.songs.count,
            serverId: container?.serverState.activeServer?.id ?? UUID(),
            secondaryColor: headerSecondaryColor
        )
    }

    @ViewBuilder
    func playlistTitleBlock(
        vm: PlaylistDetailViewModel?,
        alignment: HorizontalAlignment,
        showsMetadata: Bool = true
    ) -> some View {
        let leadingAligned = alignment == .leading
        VStack(alignment: alignment, spacing: 0) {
            Text(heroPlaylistName(vm))
                .font(.lumaDetailTitle)
                .foregroundStyle(headerTextColor)
                .multilineTextAlignment(leadingAligned ? .leading : .center)
                .frame(maxWidth: .infinity, alignment: leadingAligned ? .leading : .center)
                .padding(.bottom, LumaSpacing.xs)
            if let owner = vm?.owner {
                Text(owner)
                    .font(.title3)
                    .foregroundStyle(headerSecondaryColor)
                    .padding(.bottom, LumaSpacing.s)
            }
            if let vm {
                Text(titleBlockSubtitle(vm, showsMetadata: showsMetadata))
                    .font(.lumaCaption)
                    .foregroundStyle(headerSecondaryColor.opacity(0.8))
            }
        }
    }

    /// Full metadata ("N songs · Updated …") when asked for; otherwise just the
    /// update date, or the song count when the playlist has no update date.
    private func titleBlockSubtitle(_ vm: PlaylistDetailViewModel, showsMetadata: Bool) -> String {
        let songCount = resolvedSongs(vm).count
        if showsMetadata {
            return metadataLine(count: songCount, updated: vm.updatedAt)
        }
        guard let updated = vm.updatedAt else { return LumaCountLabel.songs(songCount) }
        let relativeDate = updated.formatted(.relative(presentation: .named))
        return String(localized: "Updated \(relativeDate)", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    func playlistActionBar(
        vm: PlaylistDetailViewModel?,
        playMaxWidth: CGFloat?,
        controlSize: CGFloat = 44
    ) -> some View {
        let hasNoSongs = resolvedSongs(vm).isEmpty
        let variant = heroButtonVariant
        return HStack(spacing: LumaSpacing.m) {
            Button {
                HapticFeedback.medium.trigger()
                Task { await playFromStart(resolvedSongs(vm).shuffled()) }
            } label: {
                heroGlassIcon("shuffle", size: controlSize)
            }
            .disabled(hasNoSongs)
            .opacity(vm == nil ? 0.4 : 1)

            PlayButton(
                action: { Task { await playFromStart(orderedSongs(vm)) } },
                isDisabled: hasNoSongs || vm?.isDownloadingPlaylist == true,
                accentColor: variant.background,
                labelColor: variant.foreground
            )
            .frame(maxWidth: playMaxWidth, minHeight: controlSize)

            if vm?.isOffline != true {
                heroDownloadControl(vm: vm, size: controlSize)
            }
        }
        .buttonStyle(.borderless)
    }

    private func playFromStart(_ queue: [DisplayableSong]) async {
        guard !queue.isEmpty else { return }
        try? await container?.playerService.play(tracks: queue, startIndex: 0)
    }

    /// Round glass control used for every icon button of the hero action bar.
    private func heroGlassIcon(_ symbol: String, size: CGFloat) -> some View {
        let glyphColor = headerTextColor
        return Image(systemName: symbol)
            .font(.lumaCellTitle)
            .foregroundStyle(glyphColor)
            .lumaGlassButton(size: size, tint: atmosphere.controlGlassTint)
    }

    private func heroIconButton(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            heroGlassIcon(symbol, size: size)
        }
    }

    /// Cancel while a download runs, otherwise the action matching what is stored.
    /// Before the model exists a disabled placeholder keeps the bar's layout.
    @ViewBuilder
    private func heroDownloadControl(vm: PlaylistDetailViewModel?, size: CGFloat) -> some View {
        if let vm {
            if vm.isDownloadingPlaylist {
                heroIconButton("xmark", size: size) {
                    Task { await vm.cancelPlaylistDownload() }
                }
            } else {
                heroDownloadStateButton(vm: vm, size: size)
            }
        } else {
            heroIconButton("arrow.down.circle", size: size) {}
                .disabled(true)
                .opacity(0.4)
        }
    }

    @ViewBuilder
    private func heroDownloadStateButton(vm: PlaylistDetailViewModel, size: CGFloat) -> some View {
        switch CollectionDownloadState(songs: vm.songs) {
        case .notDownloaded:
            heroIconButton("arrow.down.circle", size: size) {
                Task { await vm.downloadPlaylist() }
            }
            .disabled(vm.songs.isEmpty)
        case .partiallyDownloaded:
            heroIconButton("arrow.down.circle.dotted", size: size) {
                Task { await vm.downloadMissingTracks() }
            }
        case .fullyDownloaded:
            heroIconButton("trash", size: size) {
                HapticFeedback.heavy.trigger()
                showDeleteAlert = true
            }
        }
    }

    /// Apple-Music style "Featured Artists" rail: the artists that appear most in the
    /// playlist, as circles that open the artist page through the shared
    /// `.lumaNavigateToArtist` notification. Only artists with an `artistId` are
    /// listed (see FeaturedArtist), each shown with one of their track covers.
    func featuredArtistsSection(_ artists: [FeaturedArtist]) -> some View {
        let railInset = LumaSpacing.l
        return VStack(alignment: .leading, spacing: LumaSpacing.s) {
            Text("Featured Artists")
                .font(.lumaSectionTitle)
                .foregroundStyle(headerTextColor)
                .padding(.horizontal, railInset)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: LumaSpacing.m) {
                    ForEach(artists) { artist in
                        featuredArtistTile(artist)
                    }
                }
                .padding(.horizontal, railInset)
                .padding(.bottom, LumaSpacing.s)
            }
        }
        .padding(.top, LumaSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func featuredArtistTile(_ artist: FeaturedArtist) -> some View {
        Button {
            HapticFeedback.light.trigger()
            postNavigateToArtist(artistId: artist.id, artistName: artist.name, coverArtId: artist.coverArtId)
        } label: {
            VStack(spacing: LumaSpacing.xs) {
                FeaturedArtistAvatar(artist: artist, size: 76)
                Text(LocalizedTitles.shared.artist(artist.name))
                    .font(.lumaCaption)
                    .foregroundStyle(headerSecondaryColor)
                    .lineLimit(1)
                    .frame(width: 84)
            }
        }
        .buttonStyle(.plain)
    }
}
