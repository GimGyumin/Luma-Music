// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import UIKit

/// Cross-platform album link used by shelves, grids and lists.
///
/// On iOS the album uses a standard navigation push. macOS uses its
/// sidebar/detail navigation.
struct AlbumNavigationLink<Label: View>: View {
    let album: AlbumID3
    let namespace: Namespace.ID
    var destination: HomeDestination? = nil
    var sourceContext = ""
    @ViewBuilder let label: (String, Namespace.ID) -> Label

    private var sourceID: String { sourceContext.isEmpty ? album.id : "\(sourceContext):\(album.id)" }

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            DetailNavigationLink(destination: destination ?? .album(album)) { label(sourceID, namespace) }
        } else {
            NavigationLink(value: (destination ?? .album(album)).albumZoom(sourceID: sourceID, namespace: namespace)) {
                label(sourceID, namespace)
            }
        }
    }
}
