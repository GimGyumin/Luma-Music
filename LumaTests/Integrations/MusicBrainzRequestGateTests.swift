// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Synchronization
import Testing
@testable import Luma

@Suite("Shared MusicBrainz request gate")
struct MusicBrainzRequestGateTests {
    @Test func concurrentClientsStartAtSeparateIntervals() async throws {
        let gate = MusicBrainzRequestGate(interval: 0.06)
        let recorder = RequestStarts()
        let endpoint = request
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<3 {
                group.addTask {
                    _ = try await gate.data(for: endpoint) { request in
                        recorder.times.withLock { $0.append(.now) }
                        return (Data(), Self.response(for: request, status: 200))
                    }
                }
            }
            try await group.waitForAll()
        }
        let dates = recorder.times.withLock { $0.sorted() }
        #expect(dates.count == 3)
        for (first, second) in zip(dates, dates.dropFirst()) {
            #expect(first.duration(to: second) >= .milliseconds(40))
        }
    }

    @Test func retryAfterAppliesToTheNextClient() async throws {
        let gate = MusicBrainzRequestGate(interval: 0.01)
        await #expect(throws: HTTPTransferFailure.self) {
            _ = try await gate.data(for: request) {
                (Data(), Self.response(for: $0, status: 503, retryAfter: "0.1"))
            }
        }
        let start = ContinuousClock.now
        _ = try await gate.data(for: request) { (Data(), Self.response(for: $0, status: 200)) }
        #expect(start.duration(to: .now) >= .milliseconds(70))
    }

    @Test func cancelledWaitNeverStartsTransport() async throws {
        let gate = MusicBrainzRequestGate(interval: 1)
        _ = try await gate.data(for: request) { (Data(), Self.response(for: $0, status: 200)) }
        let recorder = RequestStarts()
        let endpoint = request
        let waiting = Task {
            try await gate.data(for: endpoint) {
                recorder.times.withLock { $0.append(.now) }
                return (Data(), Self.response(for: $0, status: 200))
            }
        }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { _ = try await waiting.value }
        #expect(recorder.times.withLock { $0.isEmpty })
    }

    private var request: URLRequest {
        URLRequest(url: URL(string: "https://musicbrainz.org/ws/2/recording")!)
    }

    private nonisolated static func response(
        for request: URLRequest, status: Int, retryAfter: String? = nil
    ) -> URLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                        headerFields: retryAfter.map { ["Retry-After": $0] })!
    }
}

private nonisolated final class RequestStarts: Sendable {
    let times = Mutex<[ContinuousClock.Instant]>([])
}
