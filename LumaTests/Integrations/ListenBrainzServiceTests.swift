// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Test doubles

private let lookupResponseURL = URL(string: "https://api.listenbrainz.org/1/user/test")!

/// Answers user lookups with a pre-set list of status codes, in order. A 200 carries a
/// minimal listen-count payload, any other status an empty body. With nothing left to
/// answer, the request fails with `URLError(.unknown)`.
@MainActor
private final class UserLookupTransport: ListenBrainzTransport {
    private var statuses: [Int]

    init(statuses: [Int] = []) {
        self.statuses = statuses
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let status = statuses.first else { throw URLError(.unknown) }
        statuses.removeFirst()
        let body = status == 200 ? Data(#"{"payload":{"count":0}}"#.utf8) : Data()
        let reply = HTTPURLResponse(
            url: lookupResponseURL,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: nil
        )!
        return (body, reply)
    }
}

// MARK: - Harness

/// Persistence locations the service writes the recommendations account to.
private let usernameKeychainKey = "listenbrainz-username"
private let enabledDefaultsKey = "app.luma.listenbrainz.isEnabled"

/// A service wired to an in-memory keychain and a throwaway defaults suite,
/// plus read-only views of what it persisted there.
private struct LookupHarness {
    let service: ListenBrainzService
    let keychain: SubmitMockKeychain
    let defaults: UserDefaults

    init(lookupStatuses: [Int] = []) {
        let memoryKeychain = SubmitMockKeychain()
        let suite = UserDefaults(suiteName: "test.lb.\(UUID().uuidString)")!
        service = ListenBrainzService(
            client: ListenBrainzClient(transport: UserLookupTransport(statuses: lookupStatuses)),
            keychain: memoryKeychain,
            userDefaults: suite
        )
        keychain = memoryKeychain
        defaults = suite
    }

    func persistedUsername() async throws -> String? {
        try await keychain.retrieve(String.self, forKey: usernameKeychainKey)
    }

    var persistedEnabledFlag: Bool {
        defaults.bool(forKey: enabledDefaultsKey)
    }
}

private func isInvalid(_ status: ValidationStatus) -> Bool {
    guard case .invalid = status else { return false }
    return true
}

/// Records an issue unless `operation` fails with `ListenBrainzError.userNotFound`.
private func expectUserNotFound(_ operation: () async throws -> Void) async {
    do {
        try await operation()
        Issue.record("Expected throw")
    } catch ListenBrainzError.userNotFound {
        // The outcome under test.
    } catch {
        Issue.record("Unexpected error: \(error)")
    }
}

// MARK: - enable() tests

@Suite("ListenBrainzService — enable")
struct ListenBrainzServiceEnableTests {

    @Test("happy path: transitions to .valid, persists username, flips isEnabled")
    func enableValidatesAndPersists() async throws {
        let harness = LookupHarness(lookupStatuses: [200])

        let before = await harness.service.currentSnapshot()
        #expect(before.validationStatus == .unknown)
        #expect(!before.isEnabled)

        try await harness.service.enable(username: "validuser")

        let after = await harness.service.currentSnapshot()
        #expect(after.isEnabled)
        #expect(after.validationStatus == .valid)
        #expect(after.username == "validuser")

        #expect(try await harness.persistedUsername() == "validuser")
        #expect(harness.persistedEnabledFlag)
    }

    @Test("user not found: stays disabled, username not persisted, status .invalid")
    func enableRejectsUnknownUser() async throws {
        let harness = LookupHarness(lookupStatuses: [404])

        await expectUserNotFound {
            try await harness.service.enable(username: "ghostuser")
        }

        let state = await harness.service.currentSnapshot()
        #expect(!state.isEnabled)
        #expect(isInvalid(state.validationStatus), "Expected .invalid status, got \(state.validationStatus)")

        #expect(try await harness.persistedUsername() == nil)
        #expect(!harness.persistedEnabledFlag)
    }
}

// MARK: - disable() tests

@Suite("ListenBrainzService — disable")
struct ListenBrainzServiceDisableTests {

    @Test("isEnabled flips to false; username remains in Keychain")
    func disableKeepsStoredUsername() async throws {
        let harness = LookupHarness(lookupStatuses: [200])

        try await harness.service.enable(username: "keepme")
        await harness.service.disable()

        let state = await harness.service.currentSnapshot()
        #expect(!state.isEnabled)

        // The username stays put so turning the feature back on needs no re-entry.
        #expect(try await harness.persistedUsername() == "keepme")
    }
}

// MARK: - clearCredentials() tests

@Suite("ListenBrainzService — clearCredentials")
struct ListenBrainzServiceClearTests {

    @Test("purges username, isEnabled, and validationStatus")
    func clearRemovesEverything() async throws {
        let harness = LookupHarness(lookupStatuses: [200])

        try await harness.service.enable(username: "clearme")
        await harness.service.clearCredentials()

        let state = await harness.service.currentSnapshot()
        #expect(!state.isEnabled)
        #expect(state.username == nil)
        #expect(state.validationStatus == .unknown)

        #expect(try await harness.persistedUsername() == nil)
        #expect(!harness.persistedEnabledFlag)
    }
}

// MARK: - revalidate() tests

@Suite("ListenBrainzService — revalidate")
struct ListenBrainzServiceRevalidateTests {

    @Test("no stored username: no-op, no network call")
    func revalidateSkipsWithoutUsername() async throws {
        // The transport has no replies and would throw if asked, so finishing cleanly
        // shows the username-less path never touched the network.
        let harness = LookupHarness()
        try await harness.service.revalidate()
    }

    @Test("with stored username: re-validates via network, transitions to .valid")
    func revalidateConfirmsKnownUser() async throws {
        let harness = LookupHarness(lookupStatuses: [200, 200])  // enable, then revalidate

        try await harness.service.enable(username: "myuser")
        try await harness.service.revalidate()

        let state = await harness.service.currentSnapshot()
        #expect(state.validationStatus == .valid)
    }

    @Test("with stored username and network failure: transitions to .invalid")
    func revalidateFlagsVanishedUser() async throws {
        let harness = LookupHarness(lookupStatuses: [200, 404])  // enable, then the user is gone

        try await harness.service.enable(username: "myuser")
        await expectUserNotFound {
            try await harness.service.revalidate()
        }

        let state = await harness.service.currentSnapshot()
        #expect(isInvalid(state.validationStatus), "Expected .invalid, got \(state.validationStatus)")
    }
}

// MARK: - Canary: username must never leak

@Suite("ListenBrainzService — canary secrets")
struct ListenBrainzServiceCanaryTests {

    @Test("username never appears in error descriptions or validation reason")
    func usernameStaysOutOfMessages() async throws {
        let canary = "CANARY_USER_DO_NOT_LEAK_42"
        let harness = LookupHarness(lookupStatuses: [404])

        var failure: ListenBrainzError?
        do {
            try await harness.service.enable(username: canary)
        } catch let error as ListenBrainzError {
            failure = error
        } catch {
            // Only ListenBrainzError descriptions are inspected below.
        }

        if let failure {
            #expect(!failure.localizedDescription.contains(canary), "localizedDescription leaks username")
            #expect(!(failure.errorDescription ?? "").contains(canary), "errorDescription leaks username")
            #expect(!failure.description.contains(canary), "description leaks username")
            #expect(!failure.debugDescription.contains(canary), "debugDescription leaks username")
        }

        let state = await harness.service.currentSnapshot()
        if case .invalid(let reason) = state.validationStatus {
            #expect(!reason.contains(canary), "validationStatus.invalid(reason:) leaks username")
        }
    }
}
