// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The inset cover at the top of an album page, with the title and actions under it. First item of
/// the scroll view, so it moves with the content.
struct AlbumCoverCardHero<Details: View>: View {
    let coverArtId: String
    let coverImage: PlatformImage?
    /// Height of the area the square cover is centered in, below `topInset`.
    let coverAreaHeight: CGFloat
    let sideInset: CGFloat
    /// Keeps the cover clear of the transparent navigation buttons.
    let topInset: CGFloat
    let detailsInset: CGFloat
    let shadowColor: Color
    var reveal: CoverArtReveal?
    var motion: MotionArtworkSelection?
    var motionAllowsNetwork = false
    var effects: ArtworkVisualEffects?
    @ViewBuilder let details: () -> Details

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { area in
                cover(side: max(1, min(area.size.width - sideInset * 2, area.size.height)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: coverAreaHeight)
            .padding(.top, topInset)
            details()
                .padding(.vertical, detailsInset)
        }
        .frame(maxWidth: .infinity)
    }

    private func cover(side: CGFloat) -> some View {
        // Same corner formula as the full player's cover.
        let corner = max(14, side * 0.055)
        return CoverArtView(id: coverArtId, size: ArtworkTier.hero.decodePixels, tier: .hero,
                            initialImage: coverImage, contentMode: .fill, reveal: reveal)
            .frame(width: side, height: side)
            .overlay {
                if let motion { MotionArtworkLayer(selection: motion, allowNetwork: motionAllowsNetwork) }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .modifier(AlbumCoverDepth(effects: effects, cornerRadius: corner))
            .shadow(color: shadowColor, radius: 28, y: 14)
    }
}
