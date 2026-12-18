// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import SwiftData
import SwiftSonic
import Testing
@testable import Luma

@Suite("Lyrics cancellation", .serialized)
struct LyricsCancellationTests {
    @Test @MainActor func wrappedLyricsCancellationPropagatesAsCancellation() async throws {
        let key = LyricsSourcePreference.userDefaultsKey
        let previous = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(LyricsSourcePreference.embedded.rawValue, forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        let server = MockLyricsServerService()
        server.lyricsClient = SwiftSonicClient(configuration: ServerConfiguration(
            serverURL: URL(string: "https://lyrics.invalid")!, username: "test", password: "test"),
            transport: CancelledLyricsTransport(), retryPolicy: .none)
        let model = try ModelContainer(for: Schema([CachedLyrics.self]),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let service = LyricsService(serverService: server, modelContainer: model)
        do {
            _ = try await service.fetchLyrics(forSongId: "cancelled", serverId: UUID())
            Issue.record("Cancelled lyrics unexpectedly succeeded")
        } catch { #expect(error is CancellationError) }
    }
}

private actor CancelledLyricsTransport: HTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.cancelled)
    }
}
