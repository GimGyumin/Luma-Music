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

extension Color {
    nonisolated init(appleColor: AppleArtworkColor) {
        self.init(.sRGB, red: appleColor.red, green: appleColor.green, blue: appleColor.blue)
    }
}

nonisolated struct AppleAlbumArtworkRequest: Hashable, Sendable {
    let match: AppleAlbumMatch
    let localIdentity: String
    let accountRevision: UInt64
    let force: Bool
    let allowNetwork: Bool
}

enum AppleAlbumArtworkAppearance {
    case entering, visible, departed
}

struct AppleAlbumArtworkResolution {
    let request: AppleAlbumArtworkRequest
    let image: LoadedAppleArtwork?
    let palette: AppleArtworkResource?
    let catalog: MotionArtworkCatalogID?
    let background: AlbumThemeRGB?
    var preparedTheme: PreparedAppleAlbumTheme?

    init(request: AppleAlbumArtworkRequest, image: LoadedAppleArtwork?, palette: AppleArtworkResource?,
         catalog: MotionArtworkCatalogID?) {
        self.request = request
        self.image = image
        self.palette = palette
        self.catalog = catalog
        background = palette?.frame.background.map { .init(red: $0.red * 255, green: $0.green * 255, blue: $0.blue * 255) }
    }
}

struct PreparedAppleAlbumTheme {
    let key: AlbumThemeCache.Key
    let theme: AlbumTheme
}

struct AlbumContentColorRequest: Equatable {
    let original: Color
    let background: Color
    let shelfOpacity: Double
    let appearance: AlbumThemeEngine.Appearance

    func makeContent() -> AlbumTheme.Content {
        func rgb(_ color: Color) -> AlbumThemeRGB {
            let resolved = color.resolve(in: EnvironmentValues())
            return .init(red: Double(resolved.red) * 255, green: Double(resolved.green) * 255,
                         blue: Double(resolved.blue) * 255)
        }
        let page = rgb(background)
        return AlbumThemeEngine.contentColors(original: rgb(original), background: page,
            shelf: page.mixed(with: .black, fraction: shelfOpacity), appearance: appearance)
    }
}
