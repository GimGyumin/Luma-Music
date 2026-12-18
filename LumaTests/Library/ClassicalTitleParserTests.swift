// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Testing
@testable import Luma

@Suite("ClassicalTitleParser")
struct ClassicalTitleParserTests {
    @Test("splits a work, its catalogue number and its movement")
    func parsesSymphonyMovement() {
        let parsed = ClassicalTitleParser.parse("Symphony No. 5 in C minor, Op. 67: I. Allegro con brio")
        #expect(parsed?.work == "Symphony No. 5 in C minor")
        #expect(parsed?.catalogue == "Op. 67")
        #expect(parsed?.movement == "I. Allegro con brio")
        #expect(parsed?.movementNumber == 1)
    }

    @Test("every movement of one work shares a key")
    func movementsShareWorkKey() {
        let keys = [
            "Symphony No. 5 in C minor, Op. 67: I. Allegro con brio",
            "Symphony No. 5 in C minor, Op. 67: II. Andante con moto",
            "Symphony No. 5 in C minor, Op. 67: III. Scherzo. Allegro",
            "Symphony No. 5 in C minor, Op. 67: IV. Allegro",
        ].compactMap { ClassicalTitleParser.parse($0)?.key }
        #expect(Set(keys).count == 1)
        #expect(keys.first == "symphony no 5 in c minor|op 67")
    }

    @Test("recognizes other catalogue systems and a work without movements")
    func parsesCatalogues() {
        #expect(ClassicalTitleParser.parse("Cello Suite No. 1 in G major, BWV 1007: I. Prélude")?.catalogue == "BWV 1007")
        #expect(ClassicalTitleParser.parse("Requiem in D minor, K. 626: I. Introitus")?.movementNumber == 1)
        let nocturne = ClassicalTitleParser.parse("Nocturne in E-flat major, Op. 9 No. 2")
        #expect(nocturne?.work == "Nocturne in E-flat major")
        #expect(nocturne?.catalogue == "Op. 9 No. 2")
        #expect(nocturne?.movement == nil)
    }

    @Test("accepts Korean movement and dash separators")
    func parsesKoreanMovement() {
        let korean = ClassicalTitleParser.parse("Piano Concerto No. 2 in C minor, Op. 18, 2악장")
        #expect(korean?.movementNumber == 2)
        #expect(korean?.catalogue == "Op. 18")
        let dashed = ClassicalTitleParser.parse("Symphony No. 5 - II. Andante con moto")
        #expect(dashed?.movementNumber == 2)
        #expect(dashed?.work == "Symphony No. 5")
    }

    @Test("leaves ordinary song titles alone")
    func ignoresPopTitles() {
        for title in ["Billie Jean (Live)", "Live at Wembley 1988", "Midnight Rain", "Thriller 40", "Dynamite"] {
            #expect(ClassicalTitleParser.parse(title) == nil, "\(title) must not parse as a work")
        }
    }

    @Test("reads a requested movement from the query")
    func readsMovementRequest() {
        #expect(ClassicalTitleParser.movementRequest("Op. 67 1악장") == 1)
        #expect(ClassicalTitleParser.movementRequest("symphony movement 3") == 3)
        #expect(ClassicalTitleParser.movementRequest("symphony no. 5 ii") == 2)
        // "no. 5" is the work number, not a movement.
        #expect(ClassicalTitleParser.movementRequest("symphony no. 5") == nil)
        #expect(ClassicalTitleParser.movementRequest("nocturne") == nil)
    }
}
