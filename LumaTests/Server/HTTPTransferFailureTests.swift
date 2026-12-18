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

@Suite("HTTP transfer failures and retry")
struct HTTPTransferFailureTests {
    @Test func httpFailurePreservesStatusAndRetryAfterWithoutCredentials() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let response = try #require(HTTPURLResponse(url: URL(string: "https://user:secret@example.invalid/rest/stream.view?t=token")!,
            statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "120"]))
        let error = HTTPTransferFailure(response: response, stage: "audio response", now: now)
        #expect(error.statusCode == 429)
        #expect(error.retryAfter == 120)
        #expect(error.endpoint == "stream.view")
        for secret in ["user", "secret", "token", "?"] { #expect(!error.description.contains(secret)) }
        #expect(PlaybackFailure.classify(LumaError.downloadFailed(songId: "song", underlying: error)).code == 429)
        #expect(HTTPTransferFailure.retryDelay("Thu, 01 Jan 1970 00:20:00 GMT", now: now) == 200)
        #expect(HTTPTransferFailure.retryDelay("nan", now: now) == nil)
    }

    @Test func automaticRetryHonorsServerDelayAndHasAnAttemptLimit() throws {
        var policy = AutomaticMediaRetryPolicy()
        let now = Date(timeIntervalSince1970: 100)
        let response = try #require(HTTPURLResponse(url: URL(string: "https://example.invalid/stream")!,
            statusCode: 503, httpVersion: nil, headerFields: ["Retry-After": "600"]))
        let error = LumaError.downloadFailed(songId: "song", underlying: HTTPTransferFailure(response: response, stage: "audio"))
        let key = "account-revision-song-quality"
        policy.failed(key, error: error, now: now)
        #expect(!policy.permits(key, now: now.addingTimeInterval(599)))
        #expect(policy.permits(key, now: now.addingTimeInterval(600)))
        policy.failed(key, error: error, now: now.addingTimeInterval(600))
        policy.failed(key, error: error, now: now.addingTimeInterval(1200))
        #expect(!policy.permits(key, now: now.addingTimeInterval(86_400)))
        #expect(policy.permits("new-account-revision", now: now))
        policy.succeeded(key)
        #expect(policy.permits(key, now: now))
        policy.failed(key, error: SwiftSonicError.network(URLError(.cancelled)), now: now)
        #expect(policy.permits(key, now: now))
    }
}
