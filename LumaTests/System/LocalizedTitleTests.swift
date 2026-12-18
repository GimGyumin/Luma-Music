// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Localized titles")
struct LocalizedTitleTests {
    @Test func albumPageGivesTitlesWithTheirPositions() throws {
        let html = """
        <script type="application/json" id="serialized-server-data">{"data":[{"intent":{"contentDescriptor":\
        {"kind":"album","identifiers":{"storeAdamID":"1"}}},"data":{"sections":[\
        {"id":"album-detail-header-section - 1","items":[{"title":"팔레트"}]},\
        {"id":"track-list - 1","items":[{"title":"이 지금","trackNumber":1,"discNumber":1,"duration":176099}]}]}}]}</script>
        """
        let release = try AppleMusicArtworkParser.localizedRelease(fromHTML: html, expectedID: "1")
        #expect(release.title == "팔레트")
        #expect(release.tracks == [.init(disc: 1, number: 1, title: "이 지금", duration: 176.099)])
    }

    @Test func onlyAMatchingTrackIsRenamed() {
        let remote = [AppleLocalizedRelease.Track(disc: 1, number: 1, title: "이 지금", duration: 176),
                      AppleLocalizedRelease.Track(disc: 1, number: 2, title: "Palette", duration: 217)]
        let local = [LocalizedTitleRules.LocalTrack(id: "a", title: "Dlwlrma", disc: nil, number: 1, duration: 176),
                     LocalizedTitleRules.LocalTrack(id: "b", title: "Other Edit", disc: 1, number: 1, duration: 200),
                     LocalizedTitleRules.LocalTrack(id: "c", title: "Palette", disc: 1, number: 2, duration: 217)]
        let titles = LocalizedTitleRules.songTitles(local: local, remote: remote, language: "ko")
        #expect(titles == ["a": .init(original: "Dlwlrma", localized: "이 지금")])
    }

    @Test func translatedTitlesAreSearchedAndRankedAsTitles() {
        let candidate = LibrarySearchRanking.Candidate(id: "song:a", kind: .song, title: "Through the Night",
                                                       alternateTitle: "밤편지")
        #expect(LibrarySearchRanking.rank([candidate], query: "밤편지").lexical.map(\.id) == ["song:a"])
        #expect(LibrarySearchRanking.rank([candidate], query: "through").lexical.map(\.id) == ["song:a"])
    }

    @Test func koreanTagsAlsoSearchTheKoreanStore() {
        #expect(LocalizedTitleRules.regions(storefront: "us", titles: ["밤편지"]) == ["us", "kr"])
        // English names from the US store need its index even on a Korean device.
        #expect(LocalizedTitleRules.regions(storefront: "kr", titles: ["Palette"]) == ["kr", "us"])
    }

    @Test func artistNamesComeFromTheSameAlbum() {
        let release = AppleLocalizedRelease(title: "Palette", artist: "아이유", tracks: [
            .init(disc: 1, number: 1, title: "이 지금", duration: 176, artist: "아이유")
        ])
        let local = [LocalizedTitleRules.LocalTrack(id: "a", title: "Dlwlrma", disc: 1, number: 1,
                                                    duration: 176, artist: "IU")]
        #expect(LocalizedTitleRules.artistNames(albumArtist: "IU", local: local, release: release,
                                                language: "ko") == ["IU": "아이유"])
        let candidate = LibrarySearchRanking.Candidate(id: "song:a", kind: .song, title: "Dlwlrma", artist: "IU",
                                                       alternateTitle: "이 지금", alternateArtist: "아이유")
        #expect(LibrarySearchRanking.rank([candidate], query: "아이유 지금").lexical.map(\.id) == ["song:a"])
    }
}
