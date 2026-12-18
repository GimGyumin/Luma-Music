// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import CoreGraphics

nonisolated struct LandscapeArtworkEdgeColors: Sendable {
    let left: AlbumThemeRGB?
    let right: AlbumThemeRGB?
    let upperLeft: AlbumThemeRGB?
    let middleLeft: AlbumThemeRGB?
    let lowerLeft: AlbumThemeRGB?
    let upperRight: AlbumThemeRGB?
    let middleRight: AlbumThemeRGB?
    let lowerRight: AlbumThemeRGB?
    struct EdgeProfile: Sendable {
        let rows: [AlbumThemeRGB?]
        let diffuseRows: [AlbumThemeRGB?]
        let strength: Double

        init(rows: [AlbumThemeRGB?], diffuseRows: [AlbumThemeRGB?]) {
            self.rows = rows
            self.diffuseRows = diffuseRows
            let levels = rows.compactMap { $0 }.map {
                0.2126 * Double($0.red) + 0.7152 * Double($0.green) + 0.0722 * Double($0.blue)
            }.sorted()
            // Ignore isolated highlights and small variations in a solid border.
            let span = levels.isEmpty ? 0 : levels[levels.count * 9 / 10] - levels[levels.count / 10]
            strength = min(1, max(0, (span - 18) / 95))
        }
    }

    let leadingHighlights: [AlbumThemeRGB]
    let leadingProfile: EdgeProfile?
    let trailingProfile: EdgeProfile?
    let upperPanelAccent: AlbumThemeRGB?
    let middlePanelAccent: AlbumThemeRGB?
    let lowerPanelAccent: AlbumThemeRGB?

    init?(image: CGImage, cropAspectRatio: CGFloat? = nil) {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        let side = 32
        let imageAspectRatio = CGFloat(image.width) / CGFloat(image.height)
        let samplingRatio = cropAspectRatio ?? imageAspectRatio
        guard samplingRatio > 0 else { return nil }
        let horizontalScale = max(1, imageAspectRatio / samplingRatio)
        let verticalScale = max(1, samplingRatio / imageAspectRatio)
        let width = CGFloat(side) * horizontalScale
        let height = CGFloat(side) * verticalScale
        // Sample the full source for fitted artwork and the displayed crop for the legacy layout.
        let rect = CGRect(x: (CGFloat(side) - width) / 2, y: (CGFloat(side) - height) / 2,
                          width: width, height: height)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                              | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: rect)
            return true
        }
        guard rendered else { return nil }

        func edgeColor(columns: Range<Int>, rows: Range<Int>) -> AlbumThemeRGB? {
            var red = 0, green = 0, blue = 0, alpha = 0
            for row in rows {
                for column in columns {
                    let index = (row * side + column) * 4
                    guard pixels[index + 3] >= 128 else { continue }
                    red += Int(pixels[index])
                    green += Int(pixels[index + 1])
                    blue += Int(pixels[index + 2])
                    alpha += Int(pixels[index + 3])
                }
            }
            guard alpha > 0 else { return nil }
            let scale = 255.0 / Double(alpha)
            return AlbumThemeRGB(red: Double(red) * scale, green: Double(green) * scale,
                                 blue: Double(blue) * scale)
        }

        func profile(columns: Range<Int>, outerColumn: Int) -> EdgeProfile? {
            guard cropAspectRatio == nil else { return nil }
            func samples(radius: Int) -> [AlbumThemeRGB?] {
                (0..<side).map { row in
                    edgeColor(columns: columns, rows: max(0, row - radius)..<min(side, row + radius + 1))
                }
            }
            let rows = samples(radius: 1).enumerated().map { row, neighborhood in
                let border = edgeColor(columns: outerColumn..<(outerColumn + 1), rows: row..<(row + 1))
                guard let border, let neighborhood else { return border ?? neighborhood }
                return border.mixed(with: neighborhood, fraction: 0.35)
            }
            return EdgeProfile(rows: rows, diffuseRows: samples(radius: side / 6))
        }
        leadingProfile = profile(columns: 0..<1, outerColumn: 0)
        trailingProfile = profile(columns: (side - 2)..<side, outerColumn: side - 1)

        let upper = 2..<(side / 2)
        let lower = (side / 2)..<(side - 2)
        let trailing = (side - 4)..<(side - 1)
        left = edgeColor(columns: 1..<3, rows: 2..<(side - 2))
        right = edgeColor(columns: (side - 3)..<(side - 1), rows: 2..<(side - 2))
        upperLeft = edgeColor(columns: 1..<4, rows: upper)
        middleLeft = cropAspectRatio == nil ? edgeColor(columns: 1..<4, rows: 12..<20) : nil
        lowerLeft = edgeColor(columns: 1..<4, rows: lower)
        upperRight = edgeColor(columns: trailing, rows: upper)
        middleRight = cropAspectRatio == nil ? edgeColor(columns: trailing, rows: 12..<20) : nil
        lowerRight = edgeColor(columns: trailing, rows: lower)

        // On a chromatic sleeve the bright interior ink can tint the narrow
        // leading gutter even when the outermost column is uniformly dark.
        if cropAspectRatio == nil, let left, Self.chromaWeight(left) > 0 {
            leadingHighlights = stride(from: 0, to: side, by: 2).map { row in
                let neighborhood = max(0, row - 2)..<min(side, row + 4)
                func brightness(_ tone: AlbumThemeRGB) -> Int { 2 * tone.red + 7 * tone.green + tone.blue }
                let tones = neighborhood.flatMap { y in
                    (0..<(side / 2)).compactMap { x in edgeColor(columns: x..<(x + 1), rows: y..<(y + 1)) }
                }.sorted { brightness($0) < brightness($1) }
                return tones.isEmpty ? left : tones[tones.count * 4 / 5]
            }
        } else {
            leadingHighlights = []
        }

        // Use the same raster to recover color from the interior when a neutral
        // border carries little hue. The actual seam samples stay untouched.
        func panelAccent(rows: Range<Int>) -> AlbumThemeRGB? {
            guard cropAspectRatio == nil else { return nil }
            var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
            for row in rows {
                for column in (side / 3)..<(side - 3) {
                    let index = (row * side + column) * 4
                    let alpha = Double(pixels[index + 3])
                    guard alpha >= 128 else { continue }
                    let r = Double(pixels[index]) / alpha
                    let g = Double(pixels[index + 1]) / alpha
                    let b = Double(pixels[index + 2]) / alpha
                    let chroma = max(r, g, b) - min(r, g, b)
                    let weight = max(0, chroma - 0.045) * chroma * alpha / 255
                    red += r * weight
                    green += g * weight
                    blue += b * weight
                    total += weight
                }
            }
            guard total >= 0.08 else { return nil }
            return AlbumThemeRGB(red: red * 255 / total, green: green * 255 / total, blue: blue * 255 / total)
        }

        upperPanelAccent = panelAccent(rows: 2..<12)
        middlePanelAccent = panelAccent(rows: 7..<18)
        lowerPanelAccent = panelAccent(rows: 14..<(side - 2))
    }

    static func chromaWeight(_ color: AlbumThemeRGB) -> Double {
        let spread = max(color.red, color.green, color.blue) - min(color.red, color.green, color.blue)
        return min(1, max(0, Double(spread - 22) / 45))
    }
}
