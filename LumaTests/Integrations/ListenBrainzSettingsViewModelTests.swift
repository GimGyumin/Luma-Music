// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

// MARK: - Helpers

/// Serves user-lookup replies in the order they were scripted. A 200 carries a minimal
/// listen-count payload, anything else an empty body. Runs dry as a timeout.
@MainActor
private final class ScriptedUserLookupTransport: ListenBrainzTransport {
    private var script: [(Data, HTTPURLResponse)] = []

    func reply(status: Int, user: String = "user") {
        let payload = status == 200 ? #"{"payload":{"count":0}}"# : ""
        let lookupURL = URL(string: "https://api.listenbrainz.org/1/user/\(user)")!
        let head = HTTPURLResponse(url: lookupURL, statusCode: status, httpVersion: nil, headerFields: nil)!
        script.append((Data(payload.utf8), head))
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if script.isEmpty {
            throw URLError(.timedOut)
        }
        return script.removeFirst()
    }
}

/// Keychain replacement that keeps JSON-encoded values in a dictionary.
@MainActor
private final class DictionaryKeychain: KeychainServiceProtocol {
    private var entries: [String: Data] = [:]
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    func store<T: Codable & Sendable>(_ value: T, forKey key: String) async throws {
        let encoded = try encoder.encode(value)
        entries[key] = encoded
    }

    func retrieve<T: Codable & Sendable>(_ type: T.Type, forKey key: String) async throws -> T? {
        try entries[key].map { try decoder.decode(type, from: $0) }
    }

    func delete(forKey key: String) async throws {
        entries.removeValue(forKey: key)
    }
}

/// View model backed by a real service, whose only collaborators are the fakes above.
@MainActor
private struct SettingsFixture {
    let viewModel: ListenBrainzSettingsViewModel
    let transport: ScriptedUserLookupTransport

    init() {
        let lookups = ScriptedUserLookupTransport()
        let isolatedDefaults = UserDefaults(suiteName: "test.vmtest.\(UUID().uuidString)")!
        let service = ListenBrainzService(
            client: ListenBrainzClient(transport: lookups),
            keychain: DictionaryKeychain(),
            userDefaults: isolatedDefaults
        )
        viewModel = ListenBrainzSettingsViewModel(service: service)
        transport = lookups
    }

    /// Scripts one lookup reply (its URL naming `lookupOwner`), types `username` and connects.
    func connect(as username: String, status: Int, lookupOwner: String = "user") async {
        transport.reply(status: status, user: lookupOwner)
        viewModel.usernameInput = username
        await viewModel.connect()
    }
}

// MARK: - Tests

@Suite("ListenBrainzSettingsViewModel")
struct ListenBrainzSettingsViewModelTests {

    // MARK: validateUsernameInputLocally

    @Test("local check leaves well-formed or empty input unflagged", arguments: ["valid_user-123", ""])
    @MainActor func localCheckAccepts(input: String) {
        let model = SettingsFixture().viewModel
        model.usernameInput = input
        model.validateUsernameInputLocally()
        #expect(model.usernameInputValidationError == nil)
    }

    @Test("local check flags a space or more than 40 characters",
          arguments: ["bad user", String(repeating: "a", count: 41)])
    @MainActor func localCheckRejects(input: String) {
        let model = SettingsFixture().viewModel
        model.usernameInput = input
        model.validateUsernameInputLocally()
        #expect(model.usernameInputValidationError != nil)
    }

    // MARK: connect

    @Test("a 200 during connect turns the integration on")
    @MainActor func connectEnables() async {
        let fixture = SettingsFixture()
        await fixture.connect(as: "user", status: 200)

        let model = fixture.viewModel
        #expect(model.snapshot.isEnabled == true)
        #expect(model.userFacingError == nil)
        #expect(model.isProcessing == false)
    }

    @Test("a 404 during connect reports an error and stays off")
    @MainActor func connectReportsMissingUser() async {
        let fixture = SettingsFixture()
        await fixture.connect(as: "ghost", status: 404)

        let model = fixture.viewModel
        #expect(model.userFacingError != nil)
        #expect(model.snapshot.isEnabled == false)
        #expect(model.isProcessing == false)
    }

    // MARK: disconnect

    @Test("disconnect after a successful connect turns the integration off")
    @MainActor func disconnectTurnsOff() async {
        let fixture = SettingsFixture()
        await fixture.connect(as: "user", status: 200)
        await fixture.viewModel.disconnect()

        #expect(fixture.viewModel.snapshot.isEnabled == false)
        #expect(fixture.viewModel.isProcessing == false)
    }

    // MARK: resetCredentials

    @Test("resetCredentials clears the typed username and the snapshot")
    @MainActor func resetClearsEverything() async {
        let fixture = SettingsFixture()
        await fixture.connect(as: "user", status: 200)
        await fixture.viewModel.resetCredentials()

        let model = fixture.viewModel
        #expect(model.usernameInput == "")
        #expect(model.snapshot.username == nil)
        #expect(model.snapshot.isEnabled == false)
        #expect(model.isProcessing == false)
    }

    // MARK: Canary — the username must stay out of userFacingError

    @Test("userFacingError never repeats the canary username", arguments: [404, 500])
    @MainActor func failureMessageOmitsUsername(status: Int) async {
        let canary = "CANARY_USER_DO_NOT_LEAK_42"
        let fixture = SettingsFixture()
        await fixture.connect(as: canary, status: status, lookupOwner: canary)

        guard let message = fixture.viewModel.userFacingError else { return }
        #expect(!message.contains(canary), "userFacingError must not expose the username — found canary in: \"\(message)\"")
    }
}
