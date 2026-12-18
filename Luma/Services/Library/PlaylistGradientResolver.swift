// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Turns a chosen cover form into a full gradient spec by taking the base colour from the playlist's first
/// track. Both the cover editor (when the user picks a form) and the first song being added to an empty
/// playlist go through here, so "form + content → spec" is decided in one place.
///
/// - No first track (`firstTrackCoverArtId == nil`): the neutral brand spec.
/// - Otherwise: the dominant colour of the first track's cover, given extra vibrance. The colour is averaged
///   off the main actor and remembered by `DominantColorExtractor`.
///
/// Callers store the result in `PlaylistCoverChoice` and don't recompute it when tracks are reordered or
/// removed; it only runs again for a new pick or that one-time first-track case.
@MainActor
enum PlaylistGradientResolver {
    static func resolve(
        form: PlaylistGradientShape,
        firstTrackCoverArtId: String?,
        artworkImageCache: ArtworkImageCache,
        colorExtractor: DominantColorExtractor,
        serverID: UUID? = nil
    ) async -> PlaylistGradientSpec {
        func neutralSpec() -> PlaylistGradientSpec {
            .neutral(shape: form)
        }
        // Averaged artwork colours tend to be dull, so derived colours are boosted before they are frozen
        // into the spec (and from there into the hero and the uploaded JPEG). The neutral spec is left alone.
        func derivedSpec(from color: Color) -> PlaylistGradientSpec {
            PlaylistGradientSpec(shape: form, baseColor: color.vibranceBoosted())
        }

        guard let coverArtId = firstTrackCoverArtId else { return neutralSpec() }
        if let known = colorExtractor.cachedColor(for: coverArtId) {
            return derivedSpec(from: known)
        }
        guard let thumbnail = await artworkImageCache.load(coverArtId: coverArtId, tier: .thumb) else {
            return neutralSpec()
        }
        let average = await Task.detached(priority: .userInitiated) {
            DominantColorExtractor.packedAverageColor(from: thumbnail)
        }.value
        guard let average else { return neutralSpec() }
        let dominant = colorExtractor.storeColor(packed: average, for: coverArtId, scope: serverID?.uuidString)
        if dominant == .clear {
            return neutralSpec()
        }
        return derivedSpec(from: dominant)
    }
}
