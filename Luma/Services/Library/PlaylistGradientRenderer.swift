// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Turns a `PlaylistGradientSpec` into the square JPEG that is cached and uploaded as the playlist's cover.
/// It draws the same `PlaylistGradientCoverArt` the editor shows, through `ImageRenderer`, at a scale of 1.
@MainActor
enum PlaylistGradientRenderer {
    /// `title` is set into the cover (Music's generated covers carry the playlist
    /// name), so other devices and servers see the same cover as this one.
    static func jpegData(for spec: PlaylistGradientSpec, title: String? = nil, side: CGFloat = 1024,
                         compression: Double = 0.85) -> Data? {
        let artwork = PlaylistGradientCoverArt(spec: spec, title: title ?? "")
            .frame(width: side, height: side)
        let renderer = ImageRenderer(content: artwork)
        renderer.scale = 1
        guard let bitmap = renderer.uiImage else { return nil }
        return bitmap.jpegData(compressionQuality: compression)
    }
}
