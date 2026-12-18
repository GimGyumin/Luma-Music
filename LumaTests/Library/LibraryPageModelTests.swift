// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic
import Testing
@testable import Luma

@MainActor
@Suite("Library page model")
struct LibraryPageModelTests {
    /// Replays one scripted answer per load.
    @MainActor
    private final class Server {
        var answers: [Result<[String], any Error>] = []
        func next() throws -> [String] { try answers.removeFirst().get() }
    }

    private func makeModel(_ answers: Result<[String], any Error>...) -> LibraryPageModel<[String]> {
        let server = Server()
        server.answers = answers
        return LibraryPageModel(empty: []) { try server.next() }
    }

    @Test func loadPublishesContentAndBumpsTheRevision() async {
        let model = makeModel(.success(["a"]), .success(["b"]))
        #expect(model.content.isEmpty)
        #expect(model.revision == 0)

        await model.load()
        #expect(model.content == ["a"])
        await model.load()
        #expect(model.content == ["b"])
        #expect(model.revision == 2)
        #expect(!model.isLoading)
        #expect(model.error == nil)
    }

    @Test func aFailedRefreshKeepsWhatIsOnScreen() async {
        let model = makeModel(.success(["a"]), .failure(URLError(.notConnectedToInternet)), .success(["a", "b"]))
        await model.load()
        await model.load()
        #expect(model.content == ["a"])
        #expect(model.revision == 1, "memoized lists stay valid")
        #expect(model.error != nil)
        #expect(!model.isLoading)

        await model.load()
        #expect(model.error == nil, "a successful load clears the error")
        #expect(model.content == ["a", "b"])
    }

    @Test func leavingThePageIsNotAFailure() async {
        let model = makeModel(.failure(CancellationError()), .failure(URLError(.cancelled)))
        await model.load()
        #expect(model.error == nil)
        await model.load()
        #expect(model.error == nil)
        #expect(!model.isLoading)
    }

    @Test func isLoadingCoversTheWholeRequest() async {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let (started, markStarted) = AsyncStream.makeStream(of: Void.self)
        let model = LibraryPageModel<[String]>(empty: []) {
            markStarted.yield()
            for await _ in gate { break }
            return ["late"]
        }
        let load = Task { await model.load() }
        for await _ in started { break }
        #expect(model.isLoading)
        open.yield()
        await load.value
        #expect(!model.isLoading)
        #expect(model.content == ["late"])
    }

    @Test func favoritesAreEmptyOnlyWithoutAnyKind() throws {
        let artist = try JSONDecoder().decode(ArtistID3.self, from: Data(#"{"id":"a","name":"A"}"#.utf8))
        #expect(FavoritesContent().isEmpty)
        #expect(!FavoritesContent(songs: [Song(id: "s", title: "S", artist: "A")]).isEmpty)
        #expect(!FavoritesContent(artists: [artist]).isEmpty)
    }
}
