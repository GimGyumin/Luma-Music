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

@Suite("Superseded library loads", .serialized)
@MainActor
struct LibraryLoadSupersessionTests {
    @Test func supersededIndexFailureCannotOverwriteASuccessfulBuild() async throws {
        let index = LibraryIndexService()
        let first = SearchLibraryStub()
        var pending: CheckedContinuation<[ArtistIndex], any Error>?
        first.artistsOperation = { try await withCheckedThrowingContinuation { pending = $0 } }
        let stale = Task { await index.rebuildAndWait(using: first) }
        try await waitUntil { pending != nil }
        #expect(await index.rebuildAndWait(using: SearchLibraryStub()))
        pending?.resume(throwing: URLError(.cancelled))
        _ = await stale.value
        #expect(index.hasUsableIndex)
        #expect(index.lastError == nil)
    }

    @Test(arguments: [SongListFilter.downloads, .favorites])
    func staleLibraryPageCannotReplaceTheSelectedSource(filter: SongListFilter) async throws {
        let library = SearchLibraryStub()
        var pending: CheckedContinuation<[Song], any Error>?
        library.songsOperation = { try await withCheckedThrowingContinuation { pending = $0 } }
        library.starredOperation = { try JSONDecoder().decode(Starred2.self, from: Data("{}".utf8)) }
        let vm = SongsListViewModel(libraryService: library)
        let load = Task { await vm.load() }
        try await waitUntil { pending != nil }
        await vm.setFilter(filter)
        pending?.resume(returning: try starredTrack().song ?? [])
        await load.value
        #expect(vm.filter == filter)
        #expect(vm.allSongs.isEmpty)
        #expect(!vm.isLoading && !vm.isLoadingFilterSource)
    }
}
