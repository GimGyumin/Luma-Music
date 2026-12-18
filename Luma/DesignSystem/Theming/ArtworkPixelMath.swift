// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// Converts the premultiplied RGBA bytes produced by a Core Graphics bitmap context back to
/// straight color channels.
///
/// `AlbumColorAnalyzer.Raster` draws into `CGImageAlphaInfo.premultipliedLast`. Reading those
/// bytes directly and dividing by 255 darkens every semi-transparent pixel by its alpha, which
/// skews palettes for transparent or soft-edged artwork. Alpha below `minimumAlpha` is a
/// background pixel and is ignored rather than turned into black.
nonisolated enum ArtworkPixelMath {
    static let minimumAlpha = 0.08

    static func straightColor(
        red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8
    ) -> (red: Double, green: Double, blue: Double)? {
        let alphaValue = Double(alpha) / 255
        guard alphaValue > minimumAlpha else { return nil }
        func channel(_ value: UInt8) -> Double {
            min(1, max(0, (Double(value) / 255) / alphaValue))
        }
        return (channel(red), channel(green), channel(blue))
    }
}
