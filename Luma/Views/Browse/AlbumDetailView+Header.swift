// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

extension AlbumDetailContentView {
    // MARK: - Header

    @ViewBuilder
    func albumHeader(vm: AlbumDetailViewModel?, songs: [DisplayableSong]) -> some View {
        switch artworkStyle {
        case .faded: fadedHeader(vm: vm, songs: songs)
        case .uniform: uniformHeader(vm: vm, songs: songs)
        default: cardHeader(vm: vm, songs: songs)
        }
    }

    /// The cover runs under the title and fades into the page.
    private func fadedHeader(vm: AlbumDetailViewModel?, songs: [DisplayableSong]) -> some View {
        ScrollLinkedFadedArtworkHero(
            coverArtId: albumCoverId,
            initialImage: effectiveInitialImage,
            externalImage: appleImmersiveImage,
            externalArtworkHeightRatio: appleTallHeightRatio,
            background: atmosphere.pageColor,
            title: LocalizedTitles.shared.album(albumId, albumDisplayName),
            titleColor: heroTitleInk,
            treatment: usesAppleImmersiveArtwork ? .graphic : (artworkAnalysis?.fadedTreatment ?? .textured),
            edgeColor: usesAppleImmersiveArtwork ? atmosphere.pageColor : artworkAnalysis?.bottomBackground,
            artworkReveal: albumArtworkReveal,
            motion: albumMotionSelection,
            motionAllowsNetwork: albumMotionAllowsNetwork
        ) {
            albumHeaderInformation(vm: vm, songs: songs, includesTitle: false)
                .padding(.bottom, LumaSpacing.xxl)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(appleTallHeightRatio != nil ? "album.artwork.tall" : "album.artwork.immersive")
        // The page and its uploaded cover, never the resolved cover id: that one changes when the
        // album loads and would rebuild the hero in the middle of the zoom transition.
        .id("\(albumId):\(coverArtUploadVersion)")
    }

    /// The cover's own background color is the page color, so the cover has no visible edge.
    private func uniformHeader(vm: AlbumDetailViewModel?, songs: [DisplayableSong]) -> some View {
        VStack(spacing: 0) {
            SeamlessArtworkHero(
                coverArtId: albumCoverId,
                initialImage: effectiveInitialImage,
                background: atmosphere.pageColor,
                artworkReveal: albumArtworkReveal
            )
            .overlay {
                if let albumMotionSelection {
                    MotionArtworkLayer(selection: albumMotionSelection, allowNetwork: albumMotionAllowsNetwork)
                }
            }
            .overlay(alignment: .bottom) {
                if atmosphere.pageColor != contentBackgroundColor {
                    LinearGradient(colors: [atmosphere.pageColor.opacity(0), atmosphere.pageColor],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: heroHeight * 0.14)
                        .allowsHitTesting(false)
                }
            }
            albumHeaderInformation(vm: vm, songs: songs)
                .padding(.top, LumaSpacing.s)
                .padding(.bottom, LumaSpacing.xxl)
        }
    }

    private func cardHeader(vm: AlbumDetailViewModel?, songs: [DisplayableSong]) -> some View {
        AlbumCoverCardHero(
            coverArtId: albumCoverId,
            coverImage: effectiveInitialImage,
            coverAreaHeight: heroHeight,
            sideInset: LumaAlbumLayout.coverSideInset,
            topInset: LumaSpacing.xxl,
            detailsInset: LumaSpacing.xxl,
            shadowColor: albumArtworkShadow(fallback: atmosphere.coverShadowColor),
            reveal: albumArtworkReveal,
            motion: albumMotionSelection,
            motionAllowsNetwork: albumMotionAllowsNetwork,
            effects: reduceAlbumTransparency ? nil : nativeAlbumTheme?.artworkVisualEffects
        ) {
            albumHeaderInformation(vm: vm, songs: songs)
        }
    }

    private func albumHeaderInformation(
        vm: AlbumDetailViewModel?, songs: [DisplayableSong], includesTitle: Bool = true
    ) -> some View {
        let isFaded = artworkStyle == .faded
        let playWidth: CGFloat = isFaded ? LumaAlbumLayout.fadedPlayWidth
            : (usesFullBleedArtwork ? .infinity : LumaAlbumLayout.insetPlayWidth)
        return VStack(spacing: isFaded ? LumaSpacing.m : LumaSpacing.l) {
            albumTitleBlock(vm: vm, songs: songs, alignment: .center, includesTitle: includesTitle)
                .anchorPreference(key: FadedArtworkLayoutKey.self, value: .bounds) { .init(details: $0) }
                .padding(.horizontal, LumaSpacing.xl)
            albumActionBar(vm: vm, songs: songs, playMaxWidth: playWidth)
                .padding(.horizontal, usesFullBleedArtwork ? LumaSpacing.xxxl : LumaSpacing.l)
                .padding(.top, isFaded ? LumaSpacing.xs : (usesFullBleedArtwork ? LumaSpacing.s : 0))
            if let description = vm?.albumDescription, !description.isEmpty {
                albumAboutPreview(description)
            }
        }
    }

    // MARK: - Title block

    func albumTitleBlock(
        vm: AlbumDetailViewModel?,
        songs: [DisplayableSong],
        alignment: HorizontalAlignment,
        includesTitle: Bool = true
    ) -> some View {
        let artist = vm?.artistName ?? initialArtist
        return VStack(alignment: alignment, spacing: 0) {
            if includesTitle {
                Text(LocalizedTitles.shared.album(albumId, albumDisplayName))
                    // Music uses SF Pro Display here rather than the rounded display face.
                    .font(usesFullBleedArtwork ? .lumaAlbumTitle : .lumaAlbumCardTitle)
                    .foregroundStyle(heroTitleInk)
                    .multilineTextAlignment(alignment == .leading ? .leading : .center)
                    .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .center)
                    .lineSpacing(1)
                    .padding(.bottom, LumaSpacing.xs)
                    .contentTransition(.opacity)
            }
            albumArtistLine(artist, vm: vm)
            if let vm {
                albumMetadataLine(vm, qualities: vm.audioQualities(for: songs))
                    .task(id: vm.atmosAlternativeIDs(for: songs)) {
                        await vm.refreshLocalAtmosAvailability(for: songs)
                    }
            }
        }
        .animation(.easeOut(duration: 0.18), value: artist)
    }

    /// Opens the artist page once the artist is known and the server can be reached.
    @ViewBuilder
    private func albumArtistLine(_ artist: String?, vm: AlbumDetailViewModel?) -> some View {
        if let artist, !artist.isEmpty {
            let name = Text(artist)
                .font(albumArtistFont)
                .foregroundStyle(heroTitleInk)
                .lineLimit(1)
                .contentTransition(.opacity)
            Group {
                if let artistId = vm?.artistId, vm?.isOffline != true {
                    // `artistPush` carries a token that makes the push unique. With the id alone,
                    // an artist already in the path would be reused and this album dropped from it.
                    DetailNavigationLink(destination: HomeDestination.artistPush(
                        id: artistId, name: artist, coverArtId: nil, token: artistRouteToken
                    )) { name }
                    .buttonStyle(.plain)
                } else {
                    name
                }
            }
            .transition(.opacity)
            .padding(.bottom, LumaSpacing.s)
        } else {
            // Holds the line's height, so the buttons stay put when the artist arrives.
            Text(" ")
                .font(albumArtistFont)
                .padding(.bottom, LumaSpacing.s)
                .accessibilityHidden(true)
        }
    }

    /// Genre · year · audio quality, leaving out what is unknown.
    private func albumMetadataLine(_ vm: AlbumDetailViewModel, qualities: [AudioQualityKind]) -> some View {
        let genre = vm.genre ?? ""
        let hasLeadingText = !genre.isEmpty || vm.year != nil
        return HStack(spacing: LumaSpacing.xs) {
            if !genre.isEmpty { Text(genre) }
            if let year = vm.year {
                if !genre.isEmpty { Text("·") }
                Text(ReleaseDateFormatting.yearLabel(year))
            }
            ForEach(qualities.indices, id: \.self) { index in
                if index > 0 || hasLeadingText { Text("·") }
                AudioQualityLabelView(quality: qualities[index], foreground: albumHeaderMetadataInk,
                                      interactive: false, style: .album)
            }
        }
        .font(.lumaFootnote)
        .foregroundStyle(albumHeaderMetadataInk)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    // MARK: - Action bar

    func albumActionBar(
        vm: AlbumDetailViewModel?,
        songs: [DisplayableSong],
        playMaxWidth: CGFloat?
    ) -> some View {
        let circle = actionCircleColors
        return HStack(spacing: LumaSpacing.m) {
            Button {
                HapticFeedback.medium.trigger()
                play(songs.shuffled())
            } label: {
                Image(systemName: "shuffle")
                    .font(.lumaCellTitle)
                    .albumTransportCircle(ink: circle.ink, fill: circle.fill, side: albumControlSide)
            }
            .buttonStyle(.plain)
            .disabled(songs.isEmpty)
            .opacity(vm == nil ? 0.4 : 1)

            PlayButton(
                action: { play(songs) },
                label: String(localized: "Play", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                isDisabled: songs.isEmpty,
                accentColor: heroButtonVariant.background,
                height: usesDesktopDetail && !usesWideIPadAlbum ? nil : albumControlSide,
                labelColor: heroButtonVariant.foreground
            )
            .frame(maxWidth: playMaxWidth)

            downloadControl(vm: vm, songs: songs, ink: circle.ink, fill: circle.fill)
        }
    }

    private var actionCircleColors: (ink: Color, fill: Color) {
        let ink = (immersiveHeaderColors?.circleInk ?? albumBodyColors?.circleForeground)
            .map { Color(albumRGB: $0) } ?? headerTextColor
        let fill = (immersiveHeaderColors?.circle ?? albumBodyColors?.circleBackground)
            .map { Color(albumRGB: $0) } ?? ink.opacity(0.12)
        return (ink, fill)
    }

    private func play(_ songs: [DisplayableSong]) {
        guard !songs.isEmpty else { return }
        Task { try? await container?.playerService.play(tracks: songs, startIndex: 0) }
    }

    /// Remove on the Downloaded page, otherwise the download button; a disabled glyph until the
    /// album has loaded.
    @ViewBuilder
    private func downloadControl(
        vm: AlbumDetailViewModel?, songs: [DisplayableSong], ink: Color, fill: Color
    ) -> some View {
        if mode == .downloadedOnly {
            Button {
                guard let vm else { return }
                HapticFeedback.heavy.trigger()
                Task { await vm.deleteDownload(albumID: albumId) }
            } label: {
                AlbumDownloadGlyph(status: .complete, primary: ink, secondary: headerSecondaryColor, isAlbum: true)
                    .albumTransportCircle(ink: ink, fill: fill, side: albumControlSide)
            }
            .buttonStyle(.plain)
            .disabled(vm == nil)
            .accessibilityLabel(Text("Remove Download"))
        } else if let vm {
            AlbumDownloadButton(
                indicators: downloadIndicators, albumID: vm.displayAlbumID, trackIDs: songs.map(\.id),
                completed: savedTrackIDs(vm), starting: vm.submittedAlbumDownload, online: !vm.isOffline,
                primary: ink, secondary: headerSecondaryColor, fill: fill, size: albumControlSide,
                start: { Task { await vm.downloadAlbum() } },
                cancel: { Task { await vm.cancelAlbumDownload() } },
                remove: {
                    HapticFeedback.heavy.trigger()
                    showDeleteAlert = true
                }
            )
        } else {
            Button {} label: {
                Image(systemName: "arrow.down")
                    .albumTransportCircle(ink: ink, fill: fill, side: albumControlSide)
            }
            .buttonStyle(.plain)
            .disabled(true)
            .opacity(0.4)
        }
    }

    /// The live query catches downloads that finish after the album loaded.
    private func savedTrackIDs(_ vm: AlbumDetailViewModel) -> Set<String> {
        let serverID = container?.serverState.activeServer?.id
        let stored = Set(downloadedAlbumTracks.lazy.filter { $0.serverId == serverID }.map(\.songId))
        return stored.union(vm.songs.lazy.filter(\.isDownloaded).map(\.id))
    }
}
