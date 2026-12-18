// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation
import OSLog
import UIKit

nonisolated enum QuickConnectCoordinatorState: Equatable, Sendable {
    case idle
    case preparing
    case awaitingApproval(code: String, expiresAt: Date)
    case authenticating
    case authenticated(username: String)
    case suspended
    case expired
    case cancelled
    case failed(message: String)

    var isBusy: Bool {
        switch self {
        case .preparing, .awaitingApproval, .authenticating, .suspended: return true
        case .idle, .authenticated, .expired, .cancelled, .failed: return false
        }
    }

    var isTerminal: Bool {
        switch self {
        case .idle, .authenticated, .expired, .cancelled, .failed: return true
        case .preparing, .awaitingApproval, .authenticating, .suspended: return false
        }
    }

    /// Safe for logs: never includes the code or server secret.
    var logName: String {
        switch self {
        case .idle: return "idle"
        case .preparing: return "preparing"
        case .awaitingApproval: return "awaitingApproval"
        case .authenticating: return "authenticating"
        case .authenticated: return "authenticated"
        case .suspended: return "suspended"
        case .expired: return "expired"
        case .cancelled: return "cancelled"
        case .failed: return "failed"
        }
    }
}

nonisolated struct QuickConnectSession: Codable, Sendable, Equatable {
    let id: String
    let code: String
    let secret: String
    let serverBaseURL: URL
    let displayName: String
    let customHeaders: [String: String]
    let createdAt: Date
    let expiresAt: Date

    var isExpired: Bool { expiresAt <= Date() }
}

/// Owns the Quick Connect request independently of any SwiftUI view.
///
/// The server code, secret and pending state survive view teardown, scene
/// changes and short background suspensions. Only an explicit cancel, a
/// server expiry or a terminal authentication failure clears the session.
@MainActor
@Observable
final class QuickConnectCoordinator {
    private static let sessionKey = "luma.quickConnect.session"
    private static let fallbackLifetime: TimeInterval = 600
    /// Codes issued automatically after one expires or is refused, per request.
    private static let maximumRenewals = 3

    private(set) var state: QuickConnectCoordinatorState = .idle
    private(set) var session: QuickConnectSession?
    /// Set by a Live Activity tap or a `luma://quick-connect` URL.
    var presentationRequested = false

    /// Why the code is not on the Lock Screen, if a Live Activity can't show it.
    private(set) var liveActivityProblem: QuickConnectLiveActivityProblem?

    /// View models mirror state into their own observable state. Every live
    /// owner is told: SwiftUI creates and discards view models whenever it
    /// rebuilds the sign-in sheet, and a single callback was taken over by one
    /// of those, leaving the visible screen on "Preparing" for good.
    private struct StateObserver {
        weak var owner: AnyObject?
        let handler: (QuickConnectCoordinatorState) -> Void
    }
    @ObservationIgnored private var observers: [StateObserver] = []

    private let serverState: ServerState
    private let serverService: any ServerServiceProtocol
    private let jellyfinService: JellyfinService
    private let keychain: any KeychainServiceProtocol
    private let liveActivity: QuickConnectLiveActivityController

    private var pollingTask: Task<Void, Never>?
    private var keychainCleanupTask: Task<Void, Never>?
    private var didBeginSignIn = false
    private var isCancelling = false
    private var renewalsLeft = 0
    private var isRenewing = false
    private var codeWasRenewed = false
    /// Bumped by every request, renewal and cancel so a late reply is dropped.
    private var requestGeneration = 0
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init(
        serverState: ServerState,
        serverService: any ServerServiceProtocol,
        jellyfinService: JellyfinService,
        keychain: any KeychainServiceProtocol,
        liveActivity: QuickConnectLiveActivityController
    ) {
        self.serverState = serverState
        self.serverService = serverService
        self.jellyfinService = jellyfinService
        self.keychain = keychain
        self.liveActivity = liveActivity
    }

    func addStateObserver(_ owner: AnyObject, handler: @escaping (QuickConnectCoordinatorState) -> Void) {
        observers.removeAll { $0.owner == nil || $0.owner === owner }
        observers.append(StateObserver(owner: owner, handler: handler))
    }

    var hasPendingSession: Bool {
        // Closing the sign-in sheet during a renewal must still cancel it.
        if isRenewing { return true }
        guard let session else { return false }
        return !session.isExpired && !state.isTerminal
    }

    var pendingServerURL: URL? { session?.serverBaseURL }

    func requestPresentation() {
        presentationRequested = true
    }

    func clearPresentationRequest() {
        presentationRequested = false
    }

    /// Restores a persisted code without starting a network request. The
    /// sign-in surface or scene activation calls `resume()` when appropriate.
    func restorePersistedSession() async {
        guard session == nil else { return }
        await keychainCleanupTask?.value
        do {
            guard let stored = try await keychain.retrieve(QuickConnectSession.self, forKey: Self.sessionKey) else {
                liveActivity.reconcile(sessionID: nil)
                return
            }
            guard !stored.isExpired else {
                try? await keychain.delete(forKey: Self.sessionKey)
                liveActivity.reconcile(sessionID: nil)
                return
            }
            session = stored
            renewalsLeft = Self.maximumRenewals
            setState(.awaitingApproval(code: stored.code, expiresAt: stored.expiresAt))
            liveActivity.reconcile(sessionID: stored.id)
            updateActivity(.waiting, detailKey: "Approve this code on your server.")
        } catch {
            Logger.quickConnect.debug("restore failed: \(error.logSummary, privacy: .public)")
            liveActivity.reconcile(sessionID: nil)
        }
    }

    /// Starts a new request. Returns once the code has been issued; the
    /// coordinator continues polling after the caller's task ends.
    @discardableResult
    func start(
        serverURL: URL,
        displayName: String,
        customHeaders: [String: String]
    ) async -> Bool {
        if let session, !session.isExpired, session.serverBaseURL == serverURL, !state.isTerminal {
            resume()
            // `resume()` is silent when polling already runs, but the caller is
            // showing "Preparing" and needs the current state.
            setState(state)
            return true
        }
        if session != nil || isRenewing { await cancel(clearState: false) }
        // A reservation left by an expired request would refuse this one.
        finishSignInIfNeeded()

        // Quick Connect is also the re-authentication path for an already
        // configured server. Reserve the first-server sign-in only when there
        // is no active server; otherwise `beginSignIn()` rejects the request
        // and the surface can look stuck.
        let needsSignInReservation = serverState.activeServer == nil
        if needsSignInReservation {
            guard serverState.beginSignIn() else {
                setState(.failed(message: localized("Quick Connect could not be completed.")))
                return false
            }
            didBeginSignIn = true
        } else {
            guard !serverState.isSigningIn, !serverState.isSigningOut else {
                setState(.failed(message: localized("Quick Connect could not be completed.")))
                return false
            }
        }
        isCancelling = false
        isRenewing = false
        codeWasRenewed = false
        renewalsLeft = Self.maximumRenewals
        requestGeneration &+= 1
        let generation = requestGeneration
        liveActivityProblem = nil
        setState(.preparing)
        Logger.quickConnect.notice("[QC] init start")

        do {
            try await issueCode(serverURL: serverURL, displayName: displayName, customHeaders: customHeaders)
            return true
        } catch {
            // Cancelled or replaced by a newer attempt: its outcome must not
            // overwrite that attempt's state or release its sign-in.
            guard generation == requestGeneration else { return false }
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                setState(.cancelled)
                finishSignInIfNeeded()
                return false
            }
            let message = message(for: error)
            setState(.failed(message: message))
            clearSession()
            finishSignInIfNeeded()
            endActivity(.failed, detail: nil, dismissal: .after(6))
            return false
        }
    }

    /// Requests a code, shows it (screen and Live Activity), starts polling and
    /// persists it.
    private func issueCode(serverURL: URL, displayName: String, customHeaders: [String: String]) async throws {
        let generation = requestGeneration
        let startedAt = Date()
        let service = jellyfinService
        let issued = try await withTimeout(seconds: 30) {
            try await service.initiateQuickConnect(serverBaseURL: serverURL, customHeaders: customHeaders)
        }
        Logger.quickConnect.notice(
            "[QC] init ok code_length=\(issued.code.count, privacy: .public) elapsed_ms=\(Int(Date().timeIntervalSince(startedAt) * 1000), privacy: .public)"
        )
        guard generation == requestGeneration, !isCancelling else { throw CancellationError() }
        let expiresAt = Date().addingTimeInterval(Self.fallbackLifetime)
        let stored = QuickConnectSession(
            id: UUID().uuidString,
            code: issued.code,
            secret: issued.secret,
            serverBaseURL: serverURL,
            displayName: displayName,
            customHeaders: customHeaders,
            createdAt: Date(),
            expiresAt: expiresAt
        )
        session = stored
        isRenewing = false
        // Show the code and start polling before the Keychain write. A slow
        // or unavailable Keychain must never leave the UI on "Preparing".
        setState(.awaitingApproval(code: stored.code, expiresAt: expiresAt))
        beginPolling()
        updateActivity(.waiting, detailKey: waitingDetailKey)
        await keychainCleanupTask?.value
        // Polling can finish before the persistence write on a server that
        // approved immediately; never resurrect a cleared session.
        guard session?.id == stored.id else { return }
        do {
            try await keychain.store(stored, forKey: Self.sessionKey)
            if session?.id != stored.id {
                try? await keychain.delete(forKey: Self.sessionKey)
            }
        } catch {
            // In-memory auth can continue; only cross-launch recovery is lost.
            Logger.quickConnect.error("[QC] session persist failed: \(error.logSummary, privacy: .public)")
        }
    }

    /// Replaces a code that expired or was refused, so the screen and the Live
    /// Activity always show a usable code.
    private func renew(replacing old: QuickConnectSession) {
        guard renewalsLeft > 0, !isRenewing else { return }
        renewalsLeft -= 1
        isRenewing = true
        codeWasRenewed = true
        pollingTask?.cancel()
        pollingTask = nil
        requestGeneration &+= 1
        let generation = requestGeneration
        setState(.preparing)
        Logger.quickConnect.notice("[QC] renewing code remaining=\(self.renewalsLeft, privacy: .public)")
        Task { [weak self] in
            guard let self else { return }
            do {
                try await issueCode(serverURL: old.serverBaseURL, displayName: old.displayName,
                                    customHeaders: old.customHeaders)
            } catch {
                guard generation == requestGeneration, !isCancelling else { return }
                isRenewing = false
                if isTransientNetworkError(error) {
                    setState(.suspended)
                    updateActivity(.waiting, detailKey: "Connection Required")
                } else {
                    renewalsLeft = 0
                    fail(message: message(for: error))
                }
            }
        }
    }

    /// Errors that mean this code can never be approved, but a new one might.
    nonisolated static func isCodeUnusable(_ error: Error) -> Bool {
        switch error {
        case JellyfinClientError.quickConnectTimedOut, JellyfinClientError.authenticationRequired:
            return true
        case JellyfinClientError.unavailable(let status):
            return [400, 401, 403, 404, 410].contains(status)
        default:
            return false
        }
    }

    private var waitingDetailKey: String {
        codeWasRenewed ? "The previous code expired. Approve this new code." : "Approve this code on your server."
    }

    /// Called when the scene becomes active or the Quick Connect surface
    /// appears. Reuses the same secret; it never issues a second code.
    func resume() {
        guard !isRenewing else { return }
        guard let session, !session.isExpired else {
            if session != nil { expire() }
            return
        }
        guard pollingTask == nil else { return }
        guard !state.isTerminal || state == .suspended else { return }

        setState(.awaitingApproval(code: session.code, expiresAt: session.expiresAt))
        beginPolling()
        updateActivity(.waiting, detailKey: waitingDetailKey)
    }

    func appDidEnterBackground() {
        Logger.quickConnect.notice("[QC] app background pending=\(self.session != nil, privacy: .public)")
        guard session != nil, pollingTask != nil,
              backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Luma Quick Connect") { [weak self] in
            Task { @MainActor in self?.backgroundTimeExpired() }
        }
        Logger.quickConnect.notice("[QC] background task=\(self.backgroundTask.rawValue, privacy: .public)")
    }

    func appDidBecomeActive() {
        Logger.quickConnect.notice("[QC] app active pending=\(self.session != nil, privacy: .public)")
        endBackgroundTask()
        resume()
        // Creates the activity if it could not start earlier (the app was not
        // active when the code arrived); otherwise refreshes its text.
        if case .awaitingApproval = state {
            updateActivity(.waiting, detailKey: waitingDetailKey)
        }
    }

    /// Explicit user cancel. This is the only path that ends the request
    /// without waiting for the server.
    func cancel(clearState: Bool = true) async {
        isCancelling = true
        isRenewing = false
        renewalsLeft = 0
        requestGeneration &+= 1
        pollingTask?.cancel()
        pollingTask = nil
        liveActivity.end(dismissal: .immediate)
        clearSession()
        finishSignInIfNeeded()
        if clearState { setState(.cancelled) }
    }

    // MARK: - Polling

    private func beginPolling() {
        guard let session else { return }
        Logger.quickConnect.notice("[QC] polling start remaining_s=\(Int(max(0, session.expiresAt.timeIntervalSinceNow)), privacy: .public)")
        pollingTask?.cancel()
        let serviceSession = JellyfinQuickConnectSession(
            code: session.code,
            secret: session.secret,
            serverBaseURL: session.serverBaseURL,
            customHeaders: session.customHeaders
        )
        let remaining = max(1, session.expiresAt.timeIntervalSinceNow)
        let sessionID = session.id

        pollingTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await jellyfinService.waitForQuickConnect(
                    serviceSession,
                    timeout: .seconds(remaining)
                ) { progress in
                    await MainActor.run {
                        guard self.session?.id == sessionID else { return }
                        if progress == .authenticating {
                            self.setState(.authenticating)
                            self.updateActivity(.verifying, detailKey: nil)
                        }
                    }
                }
                await self.complete(result, sessionID: sessionID)
            } catch is CancellationError {
                Logger.quickConnect.notice("[QC] polling cancelled")
                await self.handleCancellation(sessionID: sessionID)
            } catch {
                Logger.quickConnect.error("[QC] polling failed: \(error.logSummary, privacy: .public)")
                await self.handlePollingFailure(error, sessionID: sessionID)
            }
        }
    }

    private func complete(_ result: JellyfinAuthenticationResult, sessionID: String) async {
        guard let session, session.id == sessionID else { return }
        guard !session.isExpired else { expire(); return }
        guard let username = result.user?.name, !username.isEmpty else {
            fail(message: localized("The server did not return an authenticated user."))
            return
        }

        setState(.authenticating)
        updateActivity(.signingIn, detailKey: nil)

        do {
            if serverState.canPersistServer {
                let normalized = session.serverBaseURL.absoluteString
                let existing = serverState.servers.first {
                    $0.baseURL == normalized && $0.username == username
                }
                if existing == nil {
                    try await serverService.addServerWithJellyfinToken(
                        displayName: session.displayName,
                        baseURL: normalized,
                        username: username,
                        jellyfinAccessToken: result.accessToken,
                        customHeaders: session.customHeaders
                    )
                }
            }

            guard let active = serverState.activeServer,
                  active.username == username,
                  URL(string: active.baseURL)?.host == session.serverBaseURL.host else {
                throw LumaError.serverNotConfigured
            }
            let identity = try serverState.requestIdentity(for: active.id)
            try? await jellyfinService.storeLoginToken(result.accessToken, serverID: active.id)
            guard serverState.requestIsCurrent(identity) else { throw CancellationError() }

            pollingTask = nil
            setState(.authenticated(username: username))
            // Approved: the code is no longer needed, so remove the activity now.
            updateActivity(.signedIn, detailKey: nil, dismissal: .immediate)
            clearSession()
            finishSignInIfNeeded()
        } catch is CancellationError {
            await handleCancellation(sessionID: sessionID)
        } catch {
            if isTransientNetworkError(error) {
                pollingTask = nil
                setState(.suspended)
                updateActivity(.waiting, detailKey: "Connection Required")
            } else {
                fail(message: message(for: error))
            }
        }
    }

    private func handleCancellation(sessionID: String) async {
        guard session?.id == sessionID else { return }
        // A renewal or the end of background time already set the state.
        if isCancelling || isRenewing || state == .suspended { return }
        pollingTask = nil
        if session?.isExpired == true {
            expire()
        } else {
            // Background execution ending and view teardown are not failures.
            setState(.suspended)
            updateActivity(.waiting, detailKey: waitingDetailKey)
        }
    }

    private func handlePollingFailure(_ error: Error, sessionID: String) async {
        guard session?.id == sessionID else { return }
        pollingTask = nil

        if isTransientNetworkError(error) {
            setState(.suspended)
            updateActivity(.waiting, detailKey: "Connection Required")
            return
        }

        if Self.isCodeUnusable(error), renewalsLeft > 0, let current = session {
            renew(replacing: current)
            return
        }
        if case JellyfinClientError.quickConnectTimedOut = error {
            expire()
            return
        }
        fail(message: message(for: error))
    }

    private func expire() {
        guard !isRenewing else { return }
        if renewalsLeft > 0, !isCancelling, let current = session {
            renew(replacing: current)
            return
        }
        pollingTask?.cancel()
        pollingTask = nil
        setState(.expired)
        updateActivity(.expired, detailKey: nil, dismissal: .after(5))
        finishSignInIfNeeded()
        clearSession()
    }

    private func fail(message: String) {
        pollingTask?.cancel()
        pollingTask = nil
        setState(.failed(message: message))
        endActivity(.failed, detail: nil, dismissal: .after(6))
        finishSignInIfNeeded()
        clearSession()
    }

    // MARK: - Live Activity

    private func updateActivity(
        _ phase: QuickConnectActivityPhase,
        detailKey: String?,
        dismissal: QuickConnectLiveActivityDismissal = .default
    ) {
        guard let session else { return }
        let code = session.code
        let status = statusText(for: phase)
        let detail = detailKey.map { localized($0) }
        let snapshot = QuickConnectActivitySnapshot(
            code: code,
            phase: phase,
            status: status,
            detail: detail,
            codeAccessibilityLabel: localized("Quick Connect code"),
            expiresAt: phase.isTerminal ? nil : session.expiresAt,
            sessionID: session.id,
            staleDetail: phase.isTerminal ? nil : localized("Open Luma to get a new code.")
        )
        liveActivity.update(
            serverName: session.displayName,
            state: snapshot,
            dismissal: dismissal
        )
        liveActivityProblem = liveActivity.problem
    }

    private func endActivity(
        _ phase: QuickConnectActivityPhase,
        detail: String?,
        dismissal: QuickConnectLiveActivityDismissal
    ) {
        let snapshot = QuickConnectActivitySnapshot(
            code: session?.code ?? "",
            phase: phase,
            status: statusText(for: phase),
            detail: detail,
            codeAccessibilityLabel: localized("Quick Connect code"),
            expiresAt: nil
        )
        liveActivity.end(state: snapshot, dismissal: dismissal)
    }

    private func statusText(for phase: QuickConnectActivityPhase) -> String {
        switch phase {
        case .waiting: return localized("Waiting for approval…")
        case .verifying: return localized("Verifying Account…")
        case .signingIn: return localized("Signing In…")
        case .signedIn: return localized("Signed In")
        case .expired: return localized("Code Expired")
        case .failed: return localized("Quick Connect Failed")
        }
    }

    // MARK: - State helpers

    private func setState(_ next: QuickConnectCoordinatorState) {
        state = next
        Logger.quickConnect.notice("[QC] state=\(next.logName, privacy: .public)")
        observers.removeAll { $0.owner == nil }
        for observer in observers { observer.handler(next) }
        // Polling has nothing left to do: hand the background time back now instead of
        // keeping the app awake until iOS expires the assertion.
        if next.isTerminal || (next == .suspended && pollingTask == nil) {
            releaseBackgroundTimeWhenSettled()
        }
    }

    /// Runs after the caller's own Live Activity update (enqueued synchronously after
    /// `setState`), so the final frame still reaches the system before the app may suspend.
    private func releaseBackgroundTimeWhenSettled() {
        guard backgroundTask != .invalid else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.liveActivity.settle()
            // A new request may have started polling again while the update settled.
            guard self.pollingTask == nil || self.state.isTerminal else { return }
            self.endBackgroundTask()
        }
    }

    private func clearSession() {
        session = nil
        let keychain = self.keychain
        keychainCleanupTask = Task {
            try? await keychain.delete(forKey: Self.sessionKey)
        }
    }

    private func finishSignInIfNeeded() {
        guard didBeginSignIn else { return }
        didBeginSignIn = false
        serverState.finishSignIn()
    }

    private func withTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw JellyfinClientError.quickConnectInitializationTimedOut
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else {
                throw JellyfinClientError.quickConnectInitializationTimedOut
            }
            return result
        }
    }

    private func isTransientNetworkError(_ error: Error) -> Bool {
        if let error = error as? URLError {
            switch error.code {
            case .timedOut, .networkConnectionLost, .notConnectedToInternet,
                 .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                 .resourceUnavailable, .internationalRoamingOff,
                 .callIsActive, .dataNotAllowed:
                return true
            default:
                return false
            }
        }
        if case JellyfinClientError.unavailable(let code) = error, code >= 500 {
            return true
        }
        return false
    }

    private func message(for error: Error) -> String {
        switch error {
        case JellyfinClientError.quickConnectDisabled:
            return localized("Quick Connect is disabled on this server.")
        case JellyfinClientError.quickConnectInitializationTimedOut:
            return localized("The server did not return a Quick Connect code. Try again.")
        case JellyfinClientError.quickConnectTimedOut:
            return localized("The Quick Connect code expired. Try again.")
        case JellyfinClientError.unavailable(let code) where code == 401 || code == 403:
            return localized("The server rejected the approved sign-in. Request a new code and try again.")
        case JellyfinClientError.authenticationRequired:
            return localized("The server rejected the approved sign-in. Request a new code and try again.")
        case is URLError:
            return localized("Could not reach your server. Check the connection and try again.")
        case JellyfinClientError.missingAuthenticatedUser:
            return localized("The server did not return an authenticated user.")
        default:
            return localized("Quick Connect could not be completed.")
        }
    }

    private func localized(_ key: String) -> String {
        NSLocalizedString(key, bundle: AppUILanguage.localizationBundle, comment: "")
    }

    private func backgroundTimeExpired() {
        pollingTask?.cancel()
        pollingTask = nil
        guard session != nil, !state.isTerminal else {
            endBackgroundTask()
            return
        }
        setState(.suspended)
        // Luma stops checking now, so say what completes the sign-in. Keep the
        // background task until the update has reached the system.
        updateActivity(.waiting, detailKey: "After approving, open Luma to finish signing in.")
        Task {
            await liveActivity.settle()
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
