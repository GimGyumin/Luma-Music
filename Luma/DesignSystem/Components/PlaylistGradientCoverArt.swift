// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

/// A generated playlist cover: the gradient with the playlist title set in its
/// top-leading corner, the way Music's generated covers carry their name.
///
/// One view draws the editor carousel cards, the library thumbnails and the
/// JPEG that is cached and uploaded, so the title looks the same everywhere and
/// a rename produces a cover with the new name.
struct PlaylistGradientCoverArt: View {
    let spec: PlaylistGradientSpec
    let title: String
    /// Carousel/list previews avoid the expensive mesh and angular shaders.
    var lightweight = false
    /// Shown dimmed in the editor before a title is typed.
    var placeholder: String? = nil

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            ZStack(alignment: .topLeading) {
                PlaylistGradientView(spec: spec, lightweight: lightweight)
                titleText(side: side)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    @ViewBuilder
    private func titleText(side: CGFloat) -> some View {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = trimmed.isEmpty ? (placeholder ?? "") : trimmed
        if !text.isEmpty {
            Text(text)
                .font(.system(size: max(8, side * 0.105), weight: .bold))
                .foregroundStyle(PlaylistCoverInk.title(on: spec).opacity(trimmed.isEmpty ? 0.55 : 1))
                .lineLimit(3)
                .minimumScaleFactor(0.6)
                .multilineTextAlignment(.leading)
                .padding(side * 0.075)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .accessibilityHidden(true)
        }
    }
}

/// Title ink for a generated cover: dark on a light top band, white otherwise.
enum PlaylistCoverInk {
    static func title(on spec: PlaylistGradientSpec) -> Color {
        // The title sits over the gradient's light top stop.
        let top = spec.baseColor.adjusted(saturation: -0.04, brightness: 0.18)
        return top.luminance >= 0.62 ? .black : .white
    }
}

/// Suggested gradient covers for the create and edit carousels.
///
/// The first cards take their colour from the playlist's own artwork (distinct
/// album colours, in track order); the remainder come from a fixed set of
/// hues so an empty playlist still offers a choice of colourful covers.
@MainActor
enum PlaylistCoverSuggestions {
    static let fallbackHexes = ["#E5484D", "#D6409F", "#F76B15", "#8E4EC6",
                                "#3E63DD", "#0D9B8A", "#46A758", "#AD7F58"]
    static let optionCount = 8

    /// Fallback-only suggestions, available synchronously for the first frame.
    static var fallback: [PlaylistGradientSpec] { specs(colors: []) }

    static func specs(colors: [Color]) -> [PlaylistGradientSpec] {
        var palette = colors
        for hex in fallbackHexes where palette.count < optionCount {
            let candidate = Color(hex: hex)
            if palette.allSatisfy({ !isClose($0, candidate) }) { palette.append(candidate) }
        }
        let shapes = PlaylistGradientShape.allCases
        return palette.prefix(optionCount).enumerated().map { index, color in
            PlaylistGradientSpec(shape: shapes[index % shapes.count], baseColor: color)
        }
    }

    /// Up to four distinct artwork colours from `coverArtIds`, then fallback hues.
    /// Only local artwork is read; nothing is downloaded for a suggestion.
    static func suggest(coverArtIds: [String], artworkImageCache: ArtworkImageCache,
                        colorExtractor: DominantColorExtractor, serverID: UUID?) async -> [PlaylistGradientSpec] {
        var colors: [Color] = []
        var seen = Set<String>()
        for id in coverArtIds where seen.insert(id).inserted {
            guard colors.count < 4, !Task.isCancelled else { break }
            let color: Color?
            if let cached = colorExtractor.cachedColor(for: id), cached != .clear {
                color = cached
            } else if let image = await artworkImageCache.load(coverArtId: id, tier: .thumb, allowNetwork: false) {
                let packed = await Task.detached(priority: .utility) {
                    DominantColorExtractor.packedAverageColor(from: image)
                }.value
                let stored = colorExtractor.storeColor(packed: packed, for: id, scope: serverID?.uuidString)
                color = stored == .clear ? nil : stored
            } else {
                color = nil
            }
            guard let color else { continue }
            let vivid = color.vibranceBoosted()
            if colors.allSatisfy({ !isClose($0, vivid) }) { colors.append(vivid) }
            // Scanning a long playlist for colours is not worth more than a few covers.
            if seen.count >= 24 { break }
        }
        return specs(colors: colors)
    }

    private static func isClose(_ lhs: Color, _ rhs: Color) -> Bool {
        guard let a = lhs.rgbComponents, let b = rhs.rgbComponents else { return false }
        let distance = abs(a.red - b.red) + abs(a.green - b.green) + abs(a.blue - b.blue)
        return distance < 0.22
    }
}
