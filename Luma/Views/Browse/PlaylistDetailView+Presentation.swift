// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import OSLog
import UniformTypeIdentifiers

extension PlaylistDetailView {
    // MARK: - Color loading

    func loadDominantColor(coverArtId: String) async {
        guard !presentationSuspended else { return }
        guard let image = await container?.artworkImageCache.load(coverArtId: coverArtId, tier: .hero) else { return }
        guard !presentationSuspended, !Task.isCancelled else { return }
        let packed = await Task.detached(priority: .utility) {
            DominantColorExtractor.packedAverageColor(from: image)
        }.value
        guard !presentationSuspended, !Task.isCancelled else { return }
        let color = colorExtractor.storeColor(packed: packed, for: coverArtId, scope: container?.serverState.activeServer?.id.uuidString)
        withAnimation(LumaAnimation.theme) {
            dominantColor = color
        }
    }
}
