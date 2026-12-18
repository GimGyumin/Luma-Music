// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// This device's record of the generated cover chosen for a playlist: the gradient form and its frozen base
/// colour. Records are keyed by `(playlistId, serverId)` because playlist ids can repeat across servers. The
/// uploaded JPEG is what other devices see; this record lets this device redraw the cover sharply and know
/// which form was chosen.
///
/// `isUserPicked` separates a deliberate choice from a system default (such as the neutral gradient of an
/// empty playlist), so a default never replaces a real choice.
@Model
final class PlaylistCoverChoice {
    var playlistId: String
    var serverId: UUID
    /// `PlaylistGradientShape.rawValue`.
    var shapeRawValue: String
    var red: Double
    var green: Double
    var blue: Double
    var isUserPicked: Bool
    var updatedAt: Date

    init(
        playlistId: String,
        serverId: UUID,
        spec: PlaylistGradientSpec,
        isUserPicked: Bool,
        updatedAt: Date = Date()
    ) {
        self.playlistId = playlistId
        self.serverId = serverId
        shapeRawValue = spec.shape.rawValue
        red = spec.red
        green = spec.green
        blue = spec.blue
        self.isUserPicked = isUserPicked
        self.updatedAt = updatedAt
    }

    /// The stored spec, or `nil` when the saved form name isn't a known shape (for example one added by a
    /// newer version of the app).
    var spec: PlaylistGradientSpec? {
        PlaylistGradientShape(rawValue: shapeRawValue).map { shape in
            PlaylistGradientSpec(shape: shape, red: red, green: green, blue: blue)
        }
    }
}
