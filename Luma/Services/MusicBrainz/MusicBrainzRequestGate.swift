// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// All MusicBrainz features share the API's per-client request interval and cooldown.
actor MusicBrainzRequestGate {
    static let shared = MusicBrainzRequestGate()

    private let clock = ContinuousClock()
    private let interval: TimeInterval
    private var nextRequest: ContinuousClock.Instant?

    init(interval: TimeInterval = 1.1) {
        self.interval = interval
    }

    func data(
        for request: URLRequest,
        load: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    ) async throws -> Data {
        try await waitForTurn()
        try Task.checkCancellation()
        let (data, response) = try await load(request)
        let failure = HTTPTransferFailure(response: response, stage: "MusicBrainz lookup")
        guard (200..<300).contains(failure.statusCode) else {
            if failure.statusCode == 429 || failure.statusCode == 503 {
                deferRequests(for: max(interval, failure.retryAfter ?? 0))
            }
            throw failure
        }
        return data
    }

    func deferRequests(for interval: TimeInterval) {
        let deadline = clock.now.advanced(by: .seconds(interval))
        nextRequest = nextRequest.map { max($0, deadline) } ?? deadline
    }

    private func waitForTurn() async throws {
        while true {
            try Task.checkCancellation()
            let now = clock.now
            if let nextRequest, nextRequest > now {
                try await clock.sleep(until: nextRequest)
            } else {
                nextRequest = now.advanced(by: .seconds(interval))
                return
            }
        }
    }
}
