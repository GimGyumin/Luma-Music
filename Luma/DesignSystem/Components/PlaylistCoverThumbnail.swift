// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Playlist cover for the library surfaces. When the user picked a gradient cover, it is drawn live (the
/// static `PlaylistGradientView`, with the title set on it as in the cover editor), so it always matches
/// the editor and follows later changes. Photo and server covers are drawn from the image (`CoverArtView`,
/// no title). Corners are continuous.
///
/// The stored gradient choice is looked up again in a `.task` keyed on `coverArtUploadVersion`, the counter
/// `PlaylistCoverManager` bumps on every cover change. That refreshes the thumbnail without a reactive
/// `@Query` / `@Model` in each cell, which would hurt scrolling. The live gradient doesn't animate, so a
/// screen full of them stays cheap.
struct PlaylistCoverThumbnail: View {
    let playlistId: String
    let serverId: UUID?
    /// Cover id for the RASTER (photo / server) path — used when there is no user-picked gradient (and on macOS).
    let coverArtId: String
    let title: String
    let size: CGFloat
    /// The live-gradient cover normally draws its own title. Home's editorial
    /// cards put the title over a bottom gradient instead, so they turn this off.
    var showsTitleOverlay: Bool = true
    /// 12 pt for cards, smaller for sidebar/list thumbnails.
    var cornerRadius: CGFloat = LumaCornerRadius.large

    @Environment(\.appContainer) private var container
    @AppStorage("coverArtUploadVersion") private var coverArtUploadVersion = 0
    @State private var spec: PlaylistGradientSpec?

    var body: some View {
        coverContent
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: refreshKey) {
                spec = userPickedGradient()
            }
    }

    @ViewBuilder
    private var coverContent: some View {
        ZStack {
            if let spec, showsTitleOverlay {
                // Same cover-art view as the editor and the uploaded JPEG.
                PlaylistGradientCoverArt(spec: spec, title: title, lightweight: size < 120)
            } else if let spec {
                PlaylistGradientView(spec: spec)
            } else {
                CoverArtView(id: coverArtId, size: Int(size * 2))
            }
        }
    }

    /// Changes whenever the playlist, its server, or any stored cover changes.
    private var refreshKey: String {
        let serverPart = serverId?.uuidString ?? "-"
        return "\(playlistId):\(serverPart):\(coverArtUploadVersion)"
    }

    /// The gradient the user chose for this playlist, or `nil` when the cover should come from the image
    /// (no choice stored, only a system default, or no server to look it up for). A one-row fetch on the
    /// main context, the same lookup the playlist detail screen does.
    private func userPickedGradient() -> PlaylistGradientSpec? {
        guard let container else { return nil }
        // Downloaded / pinned models pass their own server; everything else uses the active one.
        guard let owningServer = serverId ?? container.serverState.activeServer?.id else { return nil }
        let store = PlaylistCoverStore(modelContainer: container.modelContainer)
        guard let stored = store.choice(playlistId: playlistId, serverId: owningServer),
              stored.isUserPicked else { return nil }
        return stored.spec
    }
}
