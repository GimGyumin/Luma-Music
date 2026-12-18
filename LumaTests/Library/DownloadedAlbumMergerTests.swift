// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Downloaded album identity")
@MainActor
struct DownloadedAlbumMergerTests {
    @Test func identicalRemoteIDsOnDifferentServersRemainSeparate() {
        let first = UUID(), second = UUID()
        let record = DownloadedAlbum(albumId: "album", serverId: first, name: "Same Album",
            tracksCount: 1, totalTracksCount: 10)
        let tracks = [first, second, second].enumerated().map { index, server in
            DownloadedTrack(songId: "track-\(index)", serverId: server, albumId: "album",
                filePath: "fixture", fileSize: 1, mimeType: "audio/flac", title: "Track", album: "Same Album")
        }
        let albums = DownloadedAlbumMerger.merge(records: [record], tracks: tracks)
        #expect(albums.count == 2)
        #expect(Set(albums.map(\.id)).count == 2)
        #expect(albums.first { $0.serverId == first }?.downloadedTracksCount == 1)
        #expect(albums.first { $0.serverId == first }?.hasFullDownloadIntent == true)
        #expect(albums.first { $0.serverId == second }?.downloadedTracksCount == 2)
        #expect(albums.first { $0.serverId == second }?.hasFullDownloadIntent == false)
        #expect(albums.allSatisfy { $0.albumId == "album" })
    }
}
