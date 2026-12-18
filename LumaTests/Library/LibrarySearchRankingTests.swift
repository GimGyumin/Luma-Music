// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

struct LibrarySearchRankingTests {
    typealias C = LibrarySearchRanking.Candidate
    private static let songs: [(String, String)] = [("Billie Jean","Thriller"),("Earth Song","HIStory"),
        ("Human Nature","Thriller"),("Bad","Bad"),("Thriller","Thriller"),("Dangerous","Dangerous")]
    static var library: [C] {
        var result = [C(id: "mj", kind: .artist, title: "Michael Jackson"),
                      C(id: "ko", kind: .artist, title: "마이클 잭슨"),
                      C(id: "akmu", kind: .artist, title: "악뮤"),
                      C(id: "jazz", kind: .artist, title: "Miles Davis"),
                      C(id: "blue", kind: .album, title: "Kind of Blue", artist: "Miles Davis"),
                      C(id: "hangul", kind: .song, title: "낙하", artist: "악뮤"),
                      C(id: "list", kind: .playlist, title: "Late Night Jazz")]
        for name in ["Bad", "Thriller", "Thriller 40", "Dangerous", "HIStory"] {
            result.append(.init(id: "album-" + name, kind: .album, title: name, artist: "Michael Jackson"))
        }
        result += songs.map { .init(id: $0.0, kind: .song, title: $0.0, artist: "Michael Jackson", album: $0.1) }
        result += [.init(id: "wembley", kind: .song, title: "Billie Jean (Live)", artist: "Michael Jackson", album: "Live at Wembley 1988"),
                   .init(id: "remix", kind: .song, title: "Billie Jean (Remix)", artist: "Michael Jackson"),
                   .init(id: "remaster", kind: .song, title: "Billie Jean (Remastered)", artist: "Michael Jackson")]
        return result
    }
    @Test(arguments: [
        ("michael","mj"), ("Michael Jackson","mj"), ("jackson","mj"), ("Billie Jean","Billie Jean"),
        ("Earth Song","Earth Song"), ("Thriller 40","album-Thriller 40"), ("Bad","album-Bad"),
        ("Thriller","album-Thriller"), ("Dangerous","album-Dangerous"), ("HIStory","album-HIStory"),
        ("Michael Jackson Billie Jean","Billie Jean"), ("Billie Jean Wembley 1988","wembley"),
        ("Michael Jackson Dangerous","album-Dangerous"), ("Live","wembley"), ("Remix","remix"),
        ("마이클 잭슨","ko"), ("악뮤 낙하","hangul"), ("mIcHaEl","mj"), ("  Billie—Jean! ","Billie Jean"),
        ("Bilie Jean","Billie Jean"), ("Miles Davis","jazz"), ("Kind of Blue","blue"), ("Late Night Jazz","list")
    ])
    func firstHit(_ example: (String, String)) {
        let result = LibrarySearchRanking.rank(Self.library, query: example.0)
        #expect(result.top.first?.id == example.1)
    }

    @Test func artistSearchMixesRowsAndRetainsEveryPerformance() {
        let rows = LibrarySearchRanking.rank(Self.library, query: "michael")
        #expect(Set(rows.top.prefix(5).map(\.kind)) == [.artist, .album, .song])
        #expect(Set(rows.top.map(\.id)) == Set(rows.lexical.map(\.id)))
        #expect(rows.top.map(\.id) == LibrarySearchRanking.rank(Self.library.reversed(), query: "michael").top.map(\.id))
        #expect(Set(rows.top.map(\.id)).isSuperset(of: ["wembley","remix","remaster"]))
    }

    @Test func popularityCannotBuyAnExactMatchAndUserPlaysBreakTies() {
        let candidates = [C(id:"first",kind:.song,title:"Pulse"), C(id:"played",kind:.song,title:"Pulse",
            signals:.init(plays:10,lastPlayed:.now,favorite:true)), C(id:"other",kind:.song,title:"Moon",artist:"Pulse",
            signals:.init(plays:Int.max,lastPlayed:.now,favorite:true)), C(id:"artist",kind:.artist,title:"Pulse")]
        let rows = LibrarySearchRanking.rank(candidates, query:"Pulse").top
        #expect(rows.map(\.id) == ["artist","played","first","other"])
    }

    private static var classicalLibrary: [C] {
        let composer = "Ludwig van Beethoven"
        var result = [C(id: "artist", kind: .artist, title: composer)]
        for (id, movement) in [("m1", "I. Allegro con brio"), ("m2", "II. Andante con moto"),
                               ("m3", "III. Scherzo. Allegro"), ("m4", "IV. Allegro")] {
            result.append(.init(id: id, kind: .song,
                                title: "Symphony No. 5 in C minor, Op. 67: \(movement)",
                                artist: composer, album: "Beethoven: Symphony No. 5"))
        }
        result.append(.init(id: "s7", kind: .song, title: "Symphony No. 7 in A major, Op. 92: I. Poco sostenuto",
                            artist: composer, album: "Beethoven: Symphony No. 7"))
        return result
    }

    @Test func everyMovementOfAWorkIsReachableByTheWorkName() {
        let ids = LibrarySearchRanking.rank(Self.classicalLibrary, query: "Beethoven 5").top.map(\.id)
        #expect(ids == ["m1", "m2", "m3", "m4"])
        let byCatalogue = LibrarySearchRanking.rank(Self.classicalLibrary, query: "Op. 67").top.map(\.id)
        #expect(Set(byCatalogue) == ["m1", "m2", "m3", "m4"])
    }

    @Test func askingForAMovementPromotesThatMovement() {
        #expect(LibrarySearchRanking.rank(Self.classicalLibrary, query: "Op. 67 1악장").top.first?.id == "m1")
        #expect(LibrarySearchRanking.rank(Self.classicalLibrary, query: "Op. 67 iii").top.first?.id == "m3")
    }

    @Test func romanizedKoreanNamesFindHangulEntries() {
        let candidates = [C(id: "kim", kind: .artist, title: "김규민"),
                          C(id: "iu", kind: .artist, title: "아이유")]
        #expect(LibrarySearchRanking.rank(candidates, query: "kim gyumin").top.first?.id == "kim")
        #expect(LibrarySearchRanking.rank(candidates, query: "aiyu").top.first?.id == "iu")
    }
}
