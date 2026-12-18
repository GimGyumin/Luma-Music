// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

nonisolated struct AppleArtistMatch: Hashable, Sendable {
    struct Track: Hashable, Sendable {
        let title: String
        let album: String
        let durationMS: Int
    }

    struct MusicBrainzEvidence: Sendable {
        let names: [String]
        let appleArtistID: String?

        static func artistID(from url: URL) -> String? {
            guard url.scheme == "https", url.host == "music.apple.com", url.user == nil,
                  url.password == nil, url.port == nil else { return nil }
            let path = url.pathComponents
            guard (4...5).contains(path.count), path[2] == "artist",
                  let id = path.last, isCatalogID(id) else { return nil }
            return id
        }
    }

    let localIdentity: String
    let name: String
    var musicBrainzID: UUID?
    var albums: [AppleAlbumMatch]
    var tracks: [Track]

    static func isCatalogID(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func matchedChartTrack(_ track: Track, chart: AppleArtworkCatalogEntry.ChartTrack) -> Bool {
        let normalize = AppleMusicArtworkProvider.normalize
        return normalize(track.title) == normalize(chart.title)
            && AppleAlbumMatch.titleWithoutMasteringLabel(track.album)
                == AppleAlbumMatch.titleWithoutMasteringLabel(chart.album)
            && track.durationMS > 0 && abs(Double(track.durationMS) - Double(chart.durationMS)) < 1_000
    }
}
