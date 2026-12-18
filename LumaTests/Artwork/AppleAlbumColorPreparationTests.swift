// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftSonic
import Testing
@testable import Luma

@MainActor
struct AppleAlbumColorPreparationTests {
    @Test func visitsDistinctAlbumsAndRemembersTheServerAndStorefront() async throws {
        let suite = "AppleAlbumColorPreparationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = UUID()
        let otherServer = UUID()
        let recorder = AppleColorLookupRecorder()
        let albums = [album("first"), album("second"), album("first"), album("uncredited", artist: nil)]
        var counts: [Int] = []

        func prepare(_ serverID: UUID, storefront: String) async {
            await AppleAlbumColorPreparation.prepare(albums: albums, serverID: serverID, storefront: storefront,
                defaults: defaults, canContinue: { true }, lookup: { _, identity in
                    await recorder.record(identity)
                }, progress: { completed, total in
                    #expect(total == 3)
                    counts.append(completed)
                })
        }

        await prepare(server, storefront: "kr")
        #expect(counts == [0, 1, 2, 3])
        #expect(await recorder.identities.sorted() == ["\(server.uuidString)|first", "\(server.uuidString)|second"])
        await prepare(server, storefront: "kr")
        #expect(counts.count == 4)
        await prepare(otherServer, storefront: "kr")
        await prepare(server, storefront: "us")
        #expect(counts.count == 12)
        #expect(await recorder.identities.count == 6)
    }

    @Test func interruptedPreparationCanResumeWithoutACompletionMarker() async throws {
        let suite = "AppleAlbumColorPreparationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = UUID()
        let albums = [album("first"), album("second"), album("third")]
        let recorder = AppleColorLookupRecorder()
        var available = true
        var completed = 0
        await AppleAlbumColorPreparation.prepare(albums: albums, serverID: server, storefront: "us",
            defaults: defaults, canContinue: { available }, lookup: { _, identity in
                await recorder.record(identity)
            }, progress: { count, _ in
                completed = count
                if count == 1 { available = false }
            })
        #expect(completed == 1)
        #expect(await recorder.identities.count <= 2)

        available = true
        await AppleAlbumColorPreparation.prepare(albums: albums, serverID: server, storefront: "us",
            defaults: defaults, canContinue: { available }, lookup: { _, identity in
                await recorder.record(identity)
            }, progress: { count, _ in completed = count })
        #expect(completed == albums.count)
        #expect(Set(await recorder.identities) == Set(albums.map { "\(server.uuidString)|\($0.id)" }))
    }

    private func album(_ id: String, artist: String? = "Artist") -> AlbumID3 {
        .init(id: id, name: id, songCount: 2, duration: 120, artist: artist)
    }
}

private actor AppleColorLookupRecorder {
    private(set) var identities: [String] = []

    func record(_ identity: String) {
        identities.append(identity)
    }
}
