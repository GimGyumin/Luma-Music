// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import AppIntents
import OSLog
import UIKit

extension ArtistDetailView {
    @ViewBuilder
    func wideProfileHighlights(model: ArtistDetailViewModel) -> some View {
        let item = applePortrait?.latestRelease
        let catalogMatch = item.flatMap { localAlbum(for: $0) }
        let release = catalogMatch ?? newestRelease(model)
        let hasSongs = hasTopSongs(model)
        if release != nil || hasSongs {
            ArtistIPadHighlightsLayout(stacksSections: preferredTypeSize.isAccessibilitySize) {
                if let release {
                    iPadLatestRelease(release, catalogItem: catalogMatch == nil ? nil : item)
                }
                if hasSongs {
                    iPadTopSongs(model: model)
                }
            }
        }
    }

    private func iPadLatestRelease(
        _ album: AlbumID3,
        catalogItem: AppleArtworkCatalogEntry.ArtistCatalogItem?
    ) -> some View {
        let side = ArtistIPadLayout.releaseArtworkSide
        let date = catalogItem?.headline.map(catalogReleaseDate) ?? ReleaseDateFormatting.displayDate(
            from: album.releaseDate ?? album.originalReleaseDate, fallbackYear: album.year
        )
        let releaseTitle = catalogItem?.title ?? album.shownName
        let layout = preferredTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: LumaSpacing.l))
            : AnyLayout(HStackLayout(alignment: .center, spacing: LumaSpacing.l))

        return VStack(alignment: .leading, spacing: LumaSpacing.m) {
            shelfHeading("Latest Release")
                .accessibilityAddTraits(.isHeader)
            layout {
                artistAlbumLink(album, source: "ipad-latest-cover") {
                    Group {
                        if let url = catalogItem?.artwork {
                            catalogCover(url, size: side)
                        } else {
                            CoverArtView(id: album.coverArt ?? album.id, size: Int(side) * 2, tier: .hero,
                                         placeholderTint: artworkPlaceholderTint)
                                .frame(width: side, height: side)
                                .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.standard))
                        }
                    }
                    .accessibilityLabel(Text(releaseTitle))
                }

                VStack(alignment: .leading, spacing: LumaSpacing.s) {
                    artistAlbumLink(album, source: "ipad-latest-details") {
                        VStack(alignment: .leading, spacing: LumaSpacing.xs) {
                            if let date {
                                Text(verbatim: date)
                                    .font(.lumaCaption)
                                    .foregroundStyle(.secondary)
                            }
                            releaseLabels(releaseTitle, subtitle: LumaCountLabel.songs(album.songCount), lines: 3)
                        }
                        .multilineTextAlignment(.leading)
                    }
                    if let account = artistLibraryAccount {
                        ArtistReleaseDownloadButton(albumID: album.id, account: account)
                            .id("\(account.serverID):\(account.revision):\(album.id)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Featured (latest) release — a prominent card, Apple-Music style.
    func featuredReleaseCard(_ album: AlbumID3) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            shelfHeading("Latest Release")
            AlbumNavigationLink(album: album, namespace: releaseZoomNamespace, sourceContext: "featured") { sourceID, namespace in
                HStack(spacing: LumaSpacing.m) {
                    CoverArtView(id: album.coverArt ?? album.id, size: 260, tier: .thumb, placeholderTint: artworkPlaceholderTint)
                        .frame(width: 120, height: 120)
                        .lumaMatchedTransitionSource(id: sourceID, in: namespace)
                        .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.standard, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        if let date = ReleaseDateFormatting.displayDate(
                            from: album.releaseDate ?? album.originalReleaseDate,
                            fallbackYear: album.year
                        ) {
                            Text(verbatim: date)
                                .font(.lumaCaption)
                                .foregroundStyle(heroSecondaryInk)
                        }
                        Text(album.shownName)
                            .font(.lumaCellTitle)
                            .foregroundStyle(heroInk)
                            .lineLimit(2)
                        Text(LumaCountLabel.songs(album.songCount))
                            .font(.lumaCaption)
                            .foregroundStyle(heroSecondaryInk)
                    }
                    Spacer(minLength: 0)
                }
                .padding(LumaSpacing.m)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: LumaCornerRadius.large, style: .continuous))
                // Make the WHOLE card (incl. the Spacer / background) tappable — a styled label in a plain
                // NavigationLink otherwise only registers taps on the opaque content (cover/text), not the gaps.
                .contentShape(RoundedRectangle(cornerRadius: LumaCornerRadius.large, style: .continuous))
                .padding(.horizontal, LumaSpacing.l)
            }
            .buttonStyle(.plain)
            .albumLongPressMenu(album)
        }
    }

    func hasTopSongs(_ model: ArtistDetailViewModel) -> Bool {
        applePortrait?.chart.isEmpty == false || !model.topSongs.isEmpty
    }

    private func iPadTopSongs(model: ArtistDetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.m) {
            Button {
                catalogSheet = .topSongs
            } label: {
                artistShelfButtonLabel("Top Songs")
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)

            if let chart = applePortrait?.chart, !chart.isEmpty {
                let tracks = Array(chart.prefix(ArtistIPadLayout.trackPreviewCount).enumerated())
                let localTracks = model.topSongs + (artistLibrary?.tracks ?? [])
                ArtistIPadTrackGrid(items: tracks, id: \.element.position) { index, track in
                    let local = matchingTrack(track, in: localTracks)
                    ArtistIPadTrackRow(title: track.title, subtitle: albumSubtitle(track),
                                       showsDivider: index % 3 != 2 && index < tracks.count - 1) {
                        Task { await playCatalogTrack(track, local: local) }
                    } artwork: {
                        if let url = track.artwork {
                            catalogCover(url, size: 48)
                        } else if let local {
                            CoverArtView(id: local.effectiveCoverArtId, size: 144, tier: .thumb,
                                         placeholderTint: artworkPlaceholderTint)
                        } else {
                            Rectangle().fill(artworkPlaceholderTint)
                        }
                    } actions: {
                        iPadTrackQueueActions(for: local)
                    }
                }
            } else {
                let popular = model.topSongs
                let tracks = Array(popular.prefix(ArtistIPadLayout.trackPreviewCount).enumerated())
                ArtistIPadTrackGrid(items: tracks, id: \.element.id) { index, song in
                    let subtitle = [song.shownAlbumName, song.year.map(ReleaseDateFormatting.yearLabel)]
                        .compactMap { $0 }.joined(separator: " · ")
                    ArtistIPadTrackRow(title: song.shownTitle, subtitle: subtitle.isEmpty ? nil : subtitle,
                                       showsDivider: index % 3 != 2 && index < tracks.count - 1) {
                        Task { try? await container?.playerService.play(tracks: popular, startIndex: index) }
                    } artwork: {
                        CoverArtView(id: song.effectiveCoverArtId, size: 144, tier: .thumb,
                                     placeholderTint: artworkPlaceholderTint)
                    } actions: {
                        iPadTrackQueueActions(for: song)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func iPadTrackQueueActions(for candidate: DisplayableSong?) -> some View {
        if let candidate {
            Button {
                Task { await container?.playerService.playNext(candidate) }
            } label: {
                DestinationMenuLabel.playNext(after: container?.playerState.currentTrack?.shownTitle)
            }
            Button {
                Task { await container?.playerService.addToQueue(candidate) }
            } label: {
                DestinationMenuLabel.addToQueue()
            }
            ViewCreditsButton { creditsSong = candidate }
        }
    }

    func popularTracksSection(model: ArtistDetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            Button {
                catalogSheet = .topSongs
            } label: {
                artistShelfButtonLabel("Top Songs")
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            topSongsRows(model: model, limit: 5)
                .padding(.horizontal, LumaSpacing.l)
        }
    }

    @ViewBuilder
    func topSongsRows(model: ArtistDetailViewModel, limit: Int?) -> some View {
        if let chart = applePortrait?.chart, !chart.isEmpty {
            let localTracks = model.topSongs + (artistLibrary?.tracks ?? [])
            LazyVStack(spacing: 0) {
                ForEach(chart.prefix(limit ?? chart.count), id: \.position) { track in
                    let local = matchingTrack(track, in: localTracks)
                    HStack(spacing: LumaSpacing.s) {
                        Button {
                            Task { await playCatalogTrack(track, local: local) }
                        } label: {
                            HStack(spacing: LumaSpacing.m) {
                                catalogCover(track.artwork, size: 50)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.lumaBody)
                                        .foregroundStyle(heroInk)
                                        .lineLimit(1)
                                    Text(albumSubtitle(track))
                                        .font(.lumaCaption)
                                        .foregroundStyle(heroSecondaryInk)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Menu {
                            Button("Play") { Task { await playCatalogTrack(track, local: local) } }
                            // Credits need a library song; chart-only entries have none.
                            if let local {
                                ViewCreditsButton { creditsSong = local }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(heroSecondaryInk)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(Text("More options"))
                    }
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(heroInk.opacity(0.16)).frame(height: 1 / displayScale)
                            .padding(.leading, 62)
                    }
                    .padding(.vertical, LumaSpacing.xs)
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(model.topSongs.prefix(limit ?? model.topSongs.count).enumerated()), id: \.element.id) { index, song in
                    SongRow(song: song, index: index + 1, showCoverArt: true, showArtist: false,
                            titleColor: heroInk, secondaryColor: heroSecondaryInk,
                            coverPlaceholderTint: artworkPlaceholderTint,
                            onPlay: { Task { try? await container?.playerService.play(tracks: model.topSongs, startIndex: index) } })
                }
            }
        }
    }

    private func albumSubtitle(_ track: AppleArtworkCatalogEntry.ChartTrack) -> String {
        guard let year = track.year else { return track.album }
        return track.album + " · " + ReleaseDateFormatting.yearLabel(year)
    }

    private func matchingTrack(_ track: AppleArtworkCatalogEntry.ChartTrack, in songs: [DisplayableSong]) -> DisplayableSong? {
        let ownedAlbums = Set((artistModel?.artist?.album ?? []).map(\.id))
        let title = AppleMusicArtworkProvider.normalize(track.title)
        let albumTitle = AppleAlbumMatch.titleWithoutMasteringLabel(track.album)
        let candidates = songs.filter { song in
            guard song.artistId == artist.id || song.albumId.map(ownedAlbums.contains) == true
                    || song.contributingArtists?.contains(where: { $0.id == artist.id }) == true
                    || song.albumArtists?.contains(where: { $0.id == artist.id }) == true,
                  let album = song.albumName else { return false }
            return AppleMusicArtworkProvider.normalize(song.title) == title
                && AppleAlbumMatch.titleWithoutMasteringLabel(album) == albumTitle
        }
        let duration = Double(track.durationMS) / 1_000
        if let nearest = candidates.filter({ $0.duration.isFinite && abs($0.duration - duration) <= 5 })
            .min(by: { abs($0.duration - duration) < abs($1.duration - duration) }) { return nearest }
        guard Set(candidates.map(\.id)).count == 1 else { return nil }
        return candidates.first { $0.duration <= 0 }
    }

    private func playCatalogTrack(_ track: AppleArtworkCatalogEntry.ChartTrack, local: DisplayableSong?) async {
        guard let container, let account = artistLibraryAccount else { return }
        var resolved = local
        // First try a library-wide title search, then the tracks of the matching local album.
        if resolved == nil, isOnline,
           let matches = try? await container.libraryService.search(
               track.title, page: .init(artistCount: 0, albumCount: 0, songCount: 50)
           ) {
            let searchHits = (matches.song ?? []).map { hit in DisplayableSong(from: hit) }
            resolved = matchingTrack(track, in: searchHits)
        }
        if resolved == nil, isOnline, !Task.isCancelled, account == artistLibraryAccount,
           let album = localAlbum(named: track.album, year: track.year),
           let detail = try? await container.libraryService.album(id: album.id) {
            let wantedTitle = AppleMusicArtworkProvider.normalize(track.title)
            let sameTitle = (detail.song ?? [])
                .filter { AppleMusicArtworkProvider.normalize($0.title) == wantedTitle }
                .map { candidate in DisplayableSong(from: candidate) }
            resolved = matchingTrack(track, in: sameTitle) ?? (sameTitle.count == 1 ? sameTitle.first : nil)
        }
        guard !Task.isCancelled, account == artistLibraryAccount else { return }
        guard let resolved else {
            container.toastService.showError(String(localized: "This song is not available in your library.",
                                                     bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            return
        }
        do {
            try await container.playerService.play(tracks: [resolved], startIndex: 0)
        } catch is CancellationError {
            return
        } catch {
            container.toastService.showError(error.localizedDescription)
        }
    }
}
