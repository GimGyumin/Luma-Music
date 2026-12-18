// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct AlbumZoomDestinationView: View {
    let route: AlbumZoomDestination

    var body: some View {
        Group {
            if let album = route.album {
                AlbumDetailView(album: album, coverArtId: route.coverArtID)
            } else {
                AlbumDetailView(albumId: route.id, albumName: route.name, coverArtId: route.coverArtID,
                    mode: route.downloadedOnly ? .downloadedOnly : .full)
            }
        }
        .environment(\.albumNavigationAttempt, route.attemptID.uuidString)
    }
}
