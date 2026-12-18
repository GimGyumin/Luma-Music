// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AppIntents
import CoreSpotlight
import Foundation

// A pure constant namespace read from nonisolated SQLite/Spotlight code. The module's
// default MainActor isolation would otherwise make `indexName` main-actor-only.
nonisolated enum LumaSpotlight {
    static let indexName = "Luma"
}

@available(iOS 27.0, macOS 27.0, *)
extension LumaSongQuery: IndexedEntityQuery {
    func reindexEntities(for identifiers: [LumaSongEntity.ID], indexDescription: CSSearchableIndexDescription) async throws {
        await SiriBridge.waitUntilReady()
        try await LumaNativeSearch.shared.reindex(kind: .song, identifiers: identifiers)
    }
    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await SiriBridge.waitUntilReady()
        try await LumaNativeSearch.shared.reindex(kind: .song, all: true)
    }
}

@available(iOS 27.0, macOS 27.0, *)
extension LumaAlbumQuery: IndexedEntityQuery {
    func reindexEntities(for identifiers: [LumaAlbumEntity.ID], indexDescription: CSSearchableIndexDescription) async throws {
        await SiriBridge.waitUntilReady()
        try await LumaNativeSearch.shared.reindex(kind: .album, identifiers: identifiers)
    }
    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await SiriBridge.waitUntilReady()
        try await LumaNativeSearch.shared.reindex(kind: .album, all: true)
    }
}

@available(iOS 27.0, macOS 27.0, *)
extension LumaArtistQuery: IndexedEntityQuery {
    func reindexEntities(for identifiers: [LumaArtistEntity.ID], indexDescription: CSSearchableIndexDescription) async throws {
        await SiriBridge.waitUntilReady()
        try await LumaNativeSearch.shared.reindex(kind: .artist, identifiers: identifiers)
    }
    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await SiriBridge.waitUntilReady()
        try await LumaNativeSearch.shared.reindex(kind: .artist, all: true)
    }
}

@available(iOS 27.0, macOS 27.0, *)
extension LumaPlaylistQuery: IndexedEntityQuery {
    func reindexEntities(for identifiers: [LumaPlaylistEntity.ID], indexDescription: CSSearchableIndexDescription) async throws {
        await SiriBridge.waitUntilReady()
        try await LumaNativeSearch.shared.reindex(kind: .playlist, identifiers: identifiers)
    }
    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        await SiriBridge.waitUntilReady()
        try await LumaNativeSearch.shared.reindex(kind: .playlist, all: true)
    }
}
