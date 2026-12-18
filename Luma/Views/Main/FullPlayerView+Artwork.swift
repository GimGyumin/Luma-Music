// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Combine
import AppIntents
import SwiftUI
import SwiftData
import SwiftSonic
import OSLog
import AVKit
import AVFoundation

extension FullPlayerView {
    var nextQueueArtworkID: String? {
        guard let state = container?.playerState, !state.isLiveStream,
              state.queue.indices.contains(state.currentIndex + 1) else { return nil }
        let next = state.queue[state.currentIndex + 1]
        return container?.playbackCoverId(for: next) ?? next.effectiveCoverArtId
    }

    var dedicatedArtworkKey: ApplePlaybackArtworkLoader.Key? {
        guard let container, !container.playerState.isLiveStream else { return nil }
        return container.applePlaybackArtwork.key(for: container.playerState.currentTrack?.albumId,
                                                   forceImmersive: forceImmersiveAlbums)
    }

    var dedicatedArtwork: LoadedAppleArtwork? {
        guard let dedicatedArtworkResult, dedicatedArtworkResult.key == dedicatedArtworkKey else { return nil }
        return dedicatedArtworkResult.artwork
    }

    var brightDedicatedArtworkBackground: Color? {
        guard let artwork = dedicatedArtwork,
              let background = artwork.topBackground ?? artwork.resource.frame.background else { return nil }
        let color = Color(appleColor: background)
        return color.luminance >= 0.88 ? color : nil
    }

    var isWaitingForDedicatedArtwork: Bool {
        guard let key = dedicatedArtworkKey else { return false }
        return dedicatedArtworkResult?.key != key
    }

    func dedicatedArtworkInk(_ index: Int, background: Color, fallback: Color) -> Color {
        guard let colors = dedicatedArtwork?.resource.frame.textColors, colors.indices.contains(index) else { return fallback }
        let color = Color(appleColor: colors[index])
        let shadedBackground = background.blended(with: .black, amount: 0.55)
        return LumaColors.meetsContrast(color, on: shadedBackground, minimum: 4.5) ? color : fallback
    }

    var immersiveArtworkEnabled: Bool { forceImmersiveAlbums || dedicatedArtwork?.resource.kind.isAlbumTall == true }

    var usesImmersivePortraitLayout: Bool { usesReferencePortraitLayout && immersiveArtworkEnabled }

    var landscapeImmersiveArtwork: LoadedAppleArtwork? {
        guard immersiveArtworkEnabled, usesPhoneLandscape || isLandscapeViewport else { return nil }
        return dedicatedArtwork
    }

    var motionAllowsNetwork: Bool {
        guard let server = container?.serverState else { return false }
        return server.isOnline && !server.isNetworkConstrained
    }

    func playerMotion(immersive: Bool) -> MotionArtworkSelection? {
        guard surface == .player, !isRotating, let dedicatedArtworkResult,
              dedicatedArtworkResult.key == dedicatedArtworkKey, let catalog = dedicatedArtworkResult.catalog else { return nil }
        return .album(catalog, immersive: immersive)
    }

    /// Release player backdrop: the sharp sleeve and its edge extensions own the
    /// lyrics-off surface. Lyrics/queue continue to use the shared Luma Flow material.
    var showsImmersivePlayer: Bool {
        usesImmersivePortraitLayout && surface == .player && !isWaitingForDedicatedArtwork
    }

    func resolvedPlayerCoverId(_ state: PlayerState) -> String? {
        if state.isLiveStream { return state.currentRadio?.coverArt }
        if state.currentTrack?.id == resolvedArtworkTrackID, let resolvedArtworkID {
            return resolvedArtworkID
        }
        // Fallback until the local high-quality candidates resolve: the playback
        // cover (prepared album cover when the index knows it), then the song's
        // effective cover. The resolved id above wins once a downloaded original
        // or local hero is available.
        return container?.playbackCoverId(for: state.currentTrack)
            ?? state.currentTrack?.effectiveCoverArtId
    }

    func playerCoverImage(for coverID: String) -> PlatformImage? {
        if coverID == resolvedArtworkID, let resolvedArtworkImage {
            return resolvedArtworkImage
        }
        if vm.themeColor(for: coverID, serverID: container?.serverState.activeServer?.id) != nil,
           let image = vm.coverImage(for: coverID) { return image }
        return container?.artworkImageCache.cachedImage(for: coverID, tier: .hero)
            ?? container?.artworkImageCache.cachedImage(for: coverID, tier: .thumb)
    }

    @ViewBuilder
    func fullPlayerCover(id: String, size: Int, tier: ArtworkTier? = nil, showsMotion: Bool = false) -> some View {
        if hasPlaybackItem {
            CoverArtView(id: id, size: size, tier: tier, initialImage: playerCoverImage(for: id), contentMode: .fill,
                         isPlaybackCover: true)
                .overlay {
                    if showsMotion, let motion = playerMotion(immersive: false) {
                        MotionArtworkLayer(selection: motion, allowNetwork: motionAllowsNetwork)
                    }
                }
        } else {
            EmptyPlayerArtwork()
        }
    }

    func toggleArtworkPlayback(_ state: PlayerState) {
        guard hasPlaybackItem, isLandscapeViewport, state.isPlaybackAvailable else { return }
        HapticFeedback.transport.trigger()
        Task { await playbackService?.togglePlayPause() }
    }
}
