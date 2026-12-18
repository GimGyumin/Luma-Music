// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The square album / playlist thumbnail used across the app. It loads the image through `CoverArtView`,
/// keeps a 1:1 frame, and applies `.lumaCoverStyle()` (shadow in light mode, hairline border in dark mode).
/// While the image loads, `CoverArtView` shows its gradient placeholder with a symbol.
///
/// ```swift
/// CoverArtCard(id: album.coverArt ?? album.id, size: 60)
/// CoverArtCard(id: song.coverArt ?? song.id, size: 220, cornerRadius: LumaCornerRadius.large)
/// ```
struct CoverArtCard: View {
    let id: String
    let size: CGFloat
    /// Optional explicit tier. Default `nil` preserves CoverArtView's size-based resolution
    /// (`ArtworkTier.resolve(requestedPixels: size * 2)`). Pass `.hero` for a
    /// full-res surface whose display size is below 480px (e.g. Wrapped artist cards).
    var tier: ArtworkTier? = nil
    var cornerRadius: CGFloat = LumaCornerRadius.standard
    var placeholderSystemImage: String = "music.note"
    var initialImage: PlatformImage? = nil
    var placeholderTint: Color? = nil
    var isPlaybackCover = false

    /// Pixels requested from the server: twice the point size, so the image stays sharp on @2x screens.
    private var requestedPixels: Int {
        Int(size * 2)
    }

    var body: some View {
        CoverArtView(
            id: id,
            size: requestedPixels,
            tier: tier,
            cornerRadius: cornerRadius,
            placeholderSystemImage: placeholderSystemImage,
            initialImage: initialImage,
            placeholderTint: placeholderTint,
            isPlaybackCover: isPlaybackCover
        )
        .frame(width: size, height: size)
        .lumaCoverStyle(cornerRadius: cornerRadius)
    }
}

/// Small, medium and large cards side by side, for the previews below.
private struct CoverArtCardSizes: View {
    var body: some View {
        HStack(spacing: LumaSpacing.l) {
            CoverArtCard(id: "preview-small", size: 44)
            CoverArtCard(id: "preview-medium", size: 60)
            CoverArtCard(id: "preview-large", size: 160, cornerRadius: LumaCornerRadius.large)
        }
        .padding()
    }
}

#Preview("Light") {
    CoverArtCardSizes()
}

#Preview("Dark") {
    CoverArtCardSizes()
        .preferredColorScheme(.dark)
}
