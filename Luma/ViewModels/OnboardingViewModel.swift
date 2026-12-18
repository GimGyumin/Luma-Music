// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

nonisolated enum JellyfinLoginStatus: Equatable, Sendable {
    case idle
    case checking
    case available(serverName: String?, version: String?, quickConnectEnabled: Bool)
    case unavailable
}

nonisolated enum JellyfinQuickConnectLoginState: Equatable, Sendable {
    /// Nothing requested yet, or a code is being requested from the server.
    case idle, starting
    case awaitingApproval(code: String)
    case completing
    case suspended
    case expired
    case cancelled
    /// The attempt ended: signed in, or stopped with a message for the user.
    case authenticated, failed(message: String)
}

nonisolated enum JellyfinLANDiscoveryState: Equatable, Sendable {
    case idle
    case searching
    case finished
    /// The system refused every probe — Local Network access is off for Luma.
    case permissionDenied
    case failed
}

@Observable
@MainActor
final class OnboardingViewModel {
    var serverURL = ""
    var username = ""
    var password = ""
    var customHeaders = [CustomHeaderEntry]()
    var isLoading = false
    var connectionError: ConnectionTestError?
    var jellyfinStatus: JellyfinLoginStatus = .idle
    var jellyfinPublicUsers: [JellyfinUser] = []
    var quickConnectState: JellyfinQuickConnectLoginState = .idle
    var discoveredServers: [JellyfinDiscoveredServer] = []
    var discoveryState: JellyfinLANDiscoveryState = .idle

    /// Display name derived from the URL host, falling back to the raw URL string.
    var derivedDisplayName: String {
        ServerEndpointNormalizer.openSubsonicBaseURL(from: serverURL)?.host ?? serverURL
    }

    /// True once the address looks like a URL with a host — reveals username / password.
    /// (Any non-empty string used to flip this and re-layout the Form on every keystroke while the
    /// keyboard was up, which spams UIKit `TUIPredictionViewCell` Autolayout warnings.)
    var hasEnteredServerURL: Bool {
        ServerEndpointNormalizer.openSubsonicBaseURL(from: serverURL) != nil
    }

    var supportsQuickConnect: Bool {
        if case .available(_, _, true) = jellyfinStatus { return true }
        return false
    }

    var canSubmit: Bool {
        guard hasEnteredServerURL, !password.isEmpty else { return false }
        return !username.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var isHTTP: Bool {
        ServerEndpointNormalizer.openSubsonicBaseURL(from: serverURL)?.scheme == "http"
    }

    private var quickConnectGeneration = 0
    private let serverService: any ServerServiceProtocol
    private let jellyfinService: JellyfinService?
    private let jellyfinDiscoveryService: JellyfinLANDiscoveryService?
    private let quickConnect: QuickConnectCoordinator?

    init(
        serverService: any ServerServiceProtocol,
        jellyfinService: JellyfinService? = nil,
        jellyfinDiscoveryService: JellyfinLANDiscoveryService? = nil,
        quickConnect: QuickConnectCoordinator? = nil
    ) {
        self.serverService = serverService
        self.jellyfinService = jellyfinService
        self.jellyfinDiscoveryService = jellyfinDiscoveryService
        self.quickConnect = quickConnect
        quickConnect?.addStateObserver(self) { [weak self] state in
            self?.applyQuickConnectState(state)
        }
    }

    /// Production uses the view-independent coordinator. Tests and previews
    /// without a coordinator keep the legacy in-task path.
    var usesDetachedQuickConnect: Bool { quickConnect != nil }

    var hasPendingQuickConnect: Bool { quickConnect?.hasPendingSession == true }

    func applyQuickConnectState(_ coordinatorState: QuickConnectCoordinatorState) {
        switch coordinatorState {
        case .idle:
            quickConnectState = .idle
            isLoading = false
        case .preparing:
            quickConnectState = .starting
            isLoading = true
        case .awaitingApproval(let code, _):
            quickConnectState = .awaitingApproval(code: code)
            isLoading = true
        case .authenticating:
            quickConnectState = .completing
            isLoading = true
        case .authenticated(let username):
            if self.username.isEmpty { self.username = username }
            quickConnectState = .authenticated
            isLoading = false
        case .suspended:
            quickConnectState = .suspended
            isLoading = false
        case .expired:
            quickConnectState = .expired
            isLoading = false
        case .cancelled:
            quickConnectState = .cancelled
            isLoading = false
        case .failed(let message):
            quickConnectState = .failed(message: message)
            isLoading = false
        }
    }

    func resumeQuickConnect() {
        guard let quickConnect, quickConnect.hasPendingSession else { return }
        if let serverURL = quickConnect.pendingServerURL {
            self.serverURL = serverURL.absoluteString
        }
        applyQuickConnectState(quickConnect.state)
        quickConnect.resume()
    }

    var jellyfinProbeKey: Int {
        var hasher = Hasher()
        hasher.combine(serverURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        for header in customHeaders.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            hasher.combine(header.key)
            hasher.combine(header.value)
        }
        return hasher.finalize()
    }

    func probeJellyfin() async {
        guard let jellyfinService,
              let baseURL = ServerEndpointNormalizer.openSubsonicBaseURL(from: serverURL) else {
            jellyfinStatus = .idle
            jellyfinPublicUsers = []
            return
        }
        let probeKey = jellyfinProbeKey
        jellyfinStatus = .checking
        do {
            try await Task.sleep(for: .milliseconds(450))
            if Task.isCancelled { throw CancellationError() }
            let capability = try await jellyfinService.probeLoginEndpoint(serverBaseURL: baseURL, customHeaders: namedHeaders())
            if Task.isCancelled { throw CancellationError() }
            guard probeKey == jellyfinProbeKey else { return }
            jellyfinStatus = .available(
                serverName: capability.serverName,
                version: capability.version,
                quickConnectEnabled: capability.quickConnectEnabled
            )
            jellyfinPublicUsers = capability.publicUsers
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, probeKey == jellyfinProbeKey else { return }
            jellyfinStatus = .unavailable
            jellyfinPublicUsers = []
        }
    }

    /// Finds compatible servers on the local network.
    ///
    /// Always on — there is no user-facing switch for it. The sign-in surface searches as soon as it
    /// appears and the options sheet offers a retry, so a toggle would only ever be left on.
    func discoverLANServers() async {
        guard let jellyfinDiscoveryService else {
            discoveryState = .failed
            return
        }
        guard discoveryState != .searching else { return }
        discoveryState = .searching
        do {
            let servers = try await jellyfinDiscoveryService.discover()
            if Task.isCancelled { throw CancellationError() }
            discoveredServers = servers
            discoveryState = .finished
        } catch is CancellationError {
            discoveryState = .idle
            return
        } catch JellyfinLANDiscoveryError.permissionDenied {
            // Every probe was refused: the message must point at the permission, not at the server.
            discoveredServers = []
            discoveryState = .permissionDenied
        } catch {
            discoveredServers = []
            discoveryState = .failed
        }
    }

    func useDiscoveredServer(_ server: JellyfinDiscoveredServer) {
        serverURL = server.address
    }

    @discardableResult
    func signInWithQuickConnect() async -> Bool {
        if let quickConnect {
            guard !isLoading,
                  let normalizedAddress = ServerEndpointNormalizer.normalizedOpenSubsonicAddress(from: serverURL),
                  let baseURL = URL(string: normalizedAddress) else { return false }
            beginAttempt(startingQuickConnect: true)
            quickConnectGeneration += 1
            let generation = quickConnectGeneration
            let started = await quickConnect.start(
                serverURL: baseURL,
                displayName: jellyfinServerDisplayName(fallback: normalizedAddress),
                customHeaders: namedHeaders()
            )
            // Reset or retried while waiting: this result is no longer shown.
            guard generation == quickConnectGeneration else { return false }
            if !started {
                isLoading = false
                if case .failed = quickConnectState {} else {
                    quickConnectState = .failed(
                        message: String(localized: "The server did not return a Quick Connect code. Try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                    )
                }
            }
            return started
        }

        let state = serverService.state
        guard !isLoading, let jellyfinService,
              let normalizedAddress = ServerEndpointNormalizer.normalizedOpenSubsonicAddress(from: serverURL),
              let baseURL = URL(string: normalizedAddress) else { return false }
        guard state.beginSignIn() else {
            quickConnectState = .failed(
                message: String(localized: "Quick Connect could not be completed.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )
            return false
        }
        defer { state.finishSignIn() }
        quickConnectGeneration += 1
        let generation = quickConnectGeneration
        let probeKey = jellyfinProbeKey
        beginAttempt(startingQuickConnect: true)
        defer { if generation == quickConnectGeneration { isLoading = false } }
        func checkCurrentAttempt() throws {
            guard !Task.isCancelled, state.canPersistServer, generation == quickConnectGeneration, probeKey == jellyfinProbeKey else {
                throw CancellationError()
            }
        }

        let quickConnectHeaders = namedHeaders()
        do {
            let session = try await jellyfinService.initiateQuickConnect(serverBaseURL: baseURL, customHeaders: quickConnectHeaders)
            try checkCurrentAttempt()
            quickConnectState = .awaitingApproval(code: session.code)
            let result = try await jellyfinService.waitForQuickConnect(session)
            try checkCurrentAttempt()
            quickConnectState = .completing
            guard let approvedName = result.user?.name, !approvedName.isEmpty else {
                throw JellyfinClientError.missingAuthenticatedUser
            }
            username = approvedName
            try await serverService.addServerWithJellyfinToken(
                displayName: jellyfinServerDisplayName(fallback: normalizedAddress),
                baseURL: normalizedAddress,
                username: approvedName,
                jellyfinAccessToken: result.accessToken,
                customHeaders: quickConnectHeaders
            )
            guard let server = state.activeServer, server.baseURL == normalizedAddress, server.username == approvedName else { throw LumaError.serverNotConfigured }
            let identity = try state.requestIdentity(for: server.id)
            try? await jellyfinService.storeLoginToken(result.accessToken, serverID: server.id)
            return state.requestIsCurrent(identity)
        } catch {
            guard generation == quickConnectGeneration else { return false }
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                quickConnectState = .idle
            } else {
                quickConnectState = .failed(message: quickConnectErrorMessage(error))
            }
            return false
        }
    }

    func resetQuickConnect() {
        if quickConnectState != .idle { isLoading = false }
        quickConnectGeneration += 1
        quickConnectState = .idle
        if let quickConnect {
            Task { await quickConnect.cancel(clearState: false) }
        }
    }

    /// Stops an initialization that never returned from the network.
    func failQuickConnect(message: String) {
        isLoading = false
        quickConnectState = .failed(message: message)
        if let quickConnect {
            Task { await quickConnect.cancel(clearState: false) }
        }
    }

    func testConnection() async {
        if isLoading { return }
        beginAttempt()
        defer { isLoading = false }

        guard let normalizedURL = ServerEndpointNormalizer.normalizedOpenSubsonicAddress(from: serverURL) else {
            connectionError = .invalidURL
            return
        }

        do {
            try await serverService.testConnection(url: normalizedURL, username: username, password: password, customHeaders: namedHeaders())
        } catch {
            recordConnectionFailure(error)
        }
    }

    /// Validates, tests, and persists the server in a single flow.
    /// Return success only after the server is persisted and active. A duplicate
    /// submit while the first request is running must not advance onboarding.
    @discardableResult
    func addServer() async -> Bool {
        let state = serverService.state
        guard !isLoading, canSubmit, state.beginSignIn() else { return false }
        defer { state.finishSignIn() }
        beginAttempt()
        defer { isLoading = false }

        guard let trimmedURL = ServerEndpointNormalizer.normalizedOpenSubsonicAddress(from: serverURL) else {
            connectionError = .invalidURL
            return false
        }
        let signInHeaders = namedHeaders()

        do {
            try await serverService.testConnection(url: trimmedURL, username: username, password: password, customHeaders: signInHeaders)
        } catch {
            // A sign-out or cancellation while the test ran leaves the screen untouched.
            guard state.canPersistServer, !Task.isCancelled else { return false }
            recordConnectionFailure(error)
            return false
        }

        do {
            guard state.canPersistServer, !Task.isCancelled else { return false }
            try await serverService.addServer(displayName: derivedDisplayName, baseURL: trimmedURL,
                username: username, password: password, customHeaders: signInHeaders)
            guard let server = state.activeServer else {
                if state.canPersistServer { throw LumaError.serverNotConfigured }
                return false
            }
            let identity = try state.requestIdentity(for: server.id)
            await configureJellyfinIfAvailable(at: trimmedURL, user: username, secret: password, headers: signInHeaders)
            return state.requestIsCurrent(identity)
        } catch is CancellationError {
            return false
        } catch {
            recordUnexpectedFailure(error)
            return false
        }
    }

    func addCustomHeader() {
        customHeaders += [CustomHeaderEntry()]
    }

    func removeCustomHeader(id rowID: UUID) {
        customHeaders.removeAll(where: { $0.id == rowID })
    }

    // MARK: - Private

    /// Clears the previous failure and marks the screen busy before a network attempt.
    private func beginAttempt(startingQuickConnect: Bool = false) {
        connectionError = nil
        if startingQuickConnect { quickConnectState = .starting }
        isLoading = true
    }

    /// Shows a failed connection test: typed failures as they are, anything else by domain and code.
    private func recordConnectionFailure(_ error: any Error) {
        guard let typed = error as? ConnectionTestError else {
            recordUnexpectedFailure(error)
            return
        }
        connectionError = typed
    }

    /// Keeps only the domain and code of an error that has no connection-test meaning.
    private func recordUnexpectedFailure(_ error: any Error) {
        let bridged = error as NSError
        connectionError = .unknown(domain: bridged.domain, code: bridged.code)
    }

    /// Header rows that have a name, as a dictionary; a later row wins when two share a name.
    private func namedHeaders() -> [String: String] {
        customHeaders.reduce(into: [:]) { result, row in
            if !row.key.isEmpty { result[row.key] = row.value }
        }
    }

    private func configureJellyfinIfAvailable(at baseURL: String, user username: String, secret password: String, headers: [String: String]) async {
        guard let jellyfinService,
              let url = URL(string: baseURL),
              let server = serverService.state.servers.last(where: {
                  $0.baseURL == baseURL && $0.username == username
              }) else { return }
        do {
            let capability = try await jellyfinService.probeLoginEndpoint(serverBaseURL: url, customHeaders: headers)
            _ = try await jellyfinService.authenticateLogin(server: server, password: password, customHeaders: headers)
            jellyfinStatus = .available(
                serverName: capability.serverName,
                version: capability.version,
                quickConnectEnabled: capability.quickConnectEnabled
            )
            jellyfinPublicUsers = capability.publicUsers
        } catch {
            // Jellyfin is optional. OpenSubsonic authentication has already succeeded, so an
            // unavailable/partial Jellyfin layer must never reject the user's server login.
        }
    }

    private func jellyfinServerDisplayName(fallback: String) -> String {
        if case let .available(serverName, _, _) = jellyfinStatus,
           let serverName, !serverName.isEmpty {
            return serverName
        }
        return URL(string: fallback)?.host ?? fallback
    }

    private func quickConnectErrorMessage(_ failure: any Error) -> String {
        switch failure {
        case JellyfinClientError.quickConnectDisabled:
            return String(localized: "Quick Connect is disabled on this server.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case JellyfinClientError.quickConnectTimedOut:
            return String(localized: "The Quick Connect code expired. Try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case JellyfinClientError.unavailable(statusCode: 401), JellyfinClientError.unavailable(statusCode: 403), JellyfinClientError.authenticationRequired:
            return String(localized: "The server rejected the approved sign-in. Request a new code and try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case is URLError:
            return String(localized: "Could not reach your server. Check the connection and try again.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case JellyfinClientError.missingAuthenticatedUser:
            return String(localized: "The server did not return an authenticated user.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        default:
            return String(localized: "Quick Connect could not be completed.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }
}
