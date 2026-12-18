// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Luma

// MARK: - Mock service

/// In-memory `ServerServiceProtocol` shared by many suites. Outcomes are set through
/// the public properties; calls are recorded so tests can assert on them afterwards.
@MainActor
final class MockServerService: ServerServiceProtocol {
    let state = ServerState()

    // MARK: Knobs

    /// Thrown by the parameterised `testConnection(url:…)` after it records the URL.
    var testConnectionError: (any Error)?
    /// Runs inside `testConnection(url:…)`, before any configured error is thrown.
    var onTestConnection: (() -> Void)?
    /// Thrown by `addServer(…)` once the call has been recorded.
    var addServerError: (any Error)?
    /// When false, a successful `addServer(…)` leaves `state` untouched.
    var activatesAddedServer = true
    /// Handed out by `makeSwiftSonicClient()`; nil makes it throw.
    var musicClient: SwiftSonicClient?
    /// Handed out by `activeCredentials()` unless `credentialsOperation` is set.
    var credentials: ServerCredentials?
    /// Takes precedence over `credentials` when present.
    var credentialsOperation: (() async throws -> ServerCredentials)?

    // MARK: Recorded calls

    var addServerCalled = false
    var lastTestedURL: String?
    var lastAddedBaseURL: String?

    // MARK: Connection probing

    func testConnection(url: String, username _: String, password _: String, customHeaders _: [String: String]) async throws {
        lastTestedURL = url
        onTestConnection?()
        if let failure = testConnectionError {
            throw failure
        }
    }

    func testConnection() async throws {}

    // MARK: Adding accounts

    func addServer(displayName: String, baseURL: String, username: String, password _: String, customHeaders _: [String: String]) async throws {
        addServerCalled = true
        lastAddedBaseURL = baseURL
        if let failure = addServerError {
            throw failure
        }
        guard activatesAddedServer else { return }

        let record = ServerConfig(displayName: displayName, baseURL: baseURL, username: username, isActive: true)
        let added = ServerSnapshot(from: record)
        state.servers.append(added)
        state.activeServer = added
    }

    /// Token sign-in behaves like a password sign-in with an empty password.
    func addServerWithJellyfinToken(displayName: String, baseURL: String, username: String, jellyfinAccessToken _: String, customHeaders: [String: String]) async throws {
        try await addServer(displayName: displayName, baseURL: baseURL, username: username, password: "", customHeaders: customHeaders)
    }

    // MARK: Clients and credentials

    func makeSwiftSonicClient() async throws -> SwiftSonicClient {
        if let musicClient {
            return musicClient
        }
        throw LumaError.notImplemented
    }

    func activeCredentials() async throws -> ServerCredentials {
        if let operation = credentialsOperation {
            return try await operation()
        }
        if let credentials {
            return credentials
        }
        throw LumaError.notImplemented
    }

    // MARK: Not exercised by the tests

    func removeServer(id _: UUID) async throws {}
    func setActiveServer(id _: UUID) async throws {}
    func updateCustomHeaders(_: [String: String], forServer _: UUID) async throws {}
    func updateServer(id _: UUID, displayName _: String, baseURL _: String, username _: String, password _: String, customHeaders _: [String: String]) async throws {}
    func restorePassword(_ password: String, for server: ServerSnapshot) async throws { throw LumaError.notImplemented }
    func loadPersistedState() async {}
    func preWarmClient() async {}
}

// MARK: - Suite

@Suite("OnboardingViewModel — testConnection error routing")
@MainActor
struct OnboardingViewModelTests {

    /// A view model whose sign-in form is already filled with a valid HTTPS account.
    private func filledForm(service: MockServerService? = nil) -> OnboardingViewModel {
        let form = OnboardingViewModel(serverService: service ?? MockServerService())
        form.serverURL = "https://music.example.com"
        form.username = "admin"
        form.password = "secret"
        return form
    }

    /// A mock whose connection probe fails with `failure`.
    private func serviceFailingProbe(with failure: any Error) -> MockServerService {
        let stub = MockServerService()
        stub.testConnectionError = failure
        return stub
    }

    private func isUnknown(_ error: ConnectionTestError?) -> Bool {
        guard case .unknown? = error else { return false }
        return true
    }

    // MARK: Address entry

    @Test func bareAddressUsesHTTPSForProbeAndSavedAccount() async {
        let backend = MockServerService()
        let form = filledForm(service: backend)

        form.serverURL = "music.example.com:8443/jellyfin"
        #expect(form.hasEnteredServerURL)
        #expect(form.isHTTP == false)

        await form.testConnection()
        #expect(backend.lastTestedURL == "https://music.example.com:8443")

        let saved = await form.addServer()
        #expect(saved)
        #expect(backend.lastAddedBaseURL == "https://music.example.com:8443")

        form.serverURL = " HTTP://music.local:8096 "
        #expect(form.isHTTP)
    }

    @Test(arguments: [
        JellyfinLoginStatus.idle,
        .checking,
        .unavailable,
        .available(serverName: nil, version: nil, quickConnectEnabled: false),
    ])
    func quickConnectOnlyAppearsWhenServerEnablesIt(_ status: JellyfinLoginStatus) {
        let form = filledForm()
        form.jellyfinStatus = status
        #expect(form.supportsQuickConnect == false)
    }

    @Test func quickConnectAppearsOnceTheServerEnablesIt() {
        let form = filledForm()
        form.jellyfinStatus = .available(serverName: "Music", version: "1", quickConnectEnabled: true)
        #expect(form.supportsQuickConnect)
    }

    // MARK: testConnection

    @Test func successfulProbeLeavesNoError() async {
        let form = filledForm()
        await form.testConnection()
        #expect(form.connectionError == nil)
        #expect(form.isLoading == false)
    }

    /// Typed probe failures reach the form unchanged.
    @Test(arguments: [
        ConnectionTestError.cannotConnect, .unauthorized, .invalidURL,
        .subsonicError(code: .generic, message: "Quota exceeded"),
    ])
    func testConnection_typedFailure_isSurfacedAsIs(_ failure: ConnectionTestError) async {
        let form = filledForm(service: serviceFailingProbe(with: failure))
        await form.testConnection()
        #expect(form.connectionError == failure)
    }

    @Test func untypedProbeFailureBecomesUnknown() async {
        let form = filledForm(service: serviceFailingProbe(with: LumaError.notImplemented))
        await form.testConnection()
        #expect(isUnknown(form.connectionError), "Expected .unknown, got \(String(describing: form.connectionError))")
    }

    @Test func failedProbeStillClearsLoading() async {
        let form = filledForm(service: serviceFailingProbe(with: ConnectionTestError.cannotConnect))
        await form.testConnection()
        #expect(form.isLoading == false)
    }

    // MARK: addServer

    @Test func successfulSaveLeavesNoError() async {
        let backend = MockServerService()
        let form = filledForm(service: backend)

        let saved = await form.addServer()

        #expect(saved)
        #expect(form.connectionError == nil)
        #expect(backend.addServerCalled)
    }

    @Test func logoutDuringValidationPreventsServerSave() async {
        let backend = MockServerService()
        let account = backend.state
        account.isLoadingPersistedState = false
        // Simulate a sign-out that starts and finishes while the probe is in flight.
        backend.onTestConnection = { [weak account] in
            account?.isSigningOut = true
            account?.isSigningOut = false
        }
        let form = filledForm(service: backend)

        let firstAttempt = await form.addServer()
        #expect(firstAttempt == false)
        #expect(backend.addServerCalled == false)
        #expect(account.authenticatedAccountID == nil)
        #expect(account.isSigningIn == false)
        #expect(form.connectionError == nil)

        backend.onTestConnection = nil
        let secondAttempt = await form.addServer()
        #expect(secondAttempt)
        #expect(account.authenticatedAccountID == account.activeServer?.id)
    }

    @Test func jellyfinAddressIsNormalizedForConnectionAndStorage() async {
        let backend = MockServerService()
        let form = filledForm(service: backend)
        form.serverURL = "https://music.example.com/jellyfin/"

        let saved = await form.addServer()

        #expect(saved)
        for recorded in [backend.lastTestedURL, backend.lastAddedBaseURL] {
            #expect(recorded == "https://music.example.com")
        }
    }

    @Test func duplicateSubmitCannotAdvanceOnboarding() async {
        let backend = MockServerService()
        let form = filledForm(service: backend)
        form.isLoading = true

        let saved = await form.addServer()

        #expect(saved == false)
        #expect(backend.addServerCalled == false)
        #expect(form.isLoading)
    }

    @Test func persistedButInactiveServerCannotAdvanceOnboarding() async {
        let backend = MockServerService()
        backend.activatesAddedServer = false
        let form = filledForm(service: backend)

        let saved = await form.addServer()

        #expect(saved == false)
        #expect(form.connectionError != nil)
        #expect(form.isLoading == false)
    }

    @Test func invalidFormCannotAdvanceOnboarding() async {
        let backend = MockServerService()
        let form = filledForm(service: backend)
        form.password = ""

        let saved = await form.addServer()

        #expect(saved == false)
        #expect(backend.addServerCalled == false)
    }

    @Test func failedProbeSkipsSaving() async {
        let backend = serviceFailingProbe(with: ConnectionTestError.cannotConnect)
        let form = filledForm(service: backend)

        await form.addServer()

        #expect(form.connectionError == .cannotConnect)
        #expect(backend.addServerCalled == false)
    }

    @Test func failedSaveBecomesUnknownError() async {
        let backend = MockServerService()
        backend.addServerError = LumaError.keychainWriteFailed(-1)
        let form = filledForm(service: backend)

        await form.addServer()

        #expect(
            isUnknown(form.connectionError),
            "Expected .unknown after persist failure, got \(String(describing: form.connectionError))"
        )
        #expect(backend.addServerCalled)
    }
}
