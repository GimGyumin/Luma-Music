// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

nonisolated enum ScrobblingConnectionState: Sendable, Equatable {
    case idle
    case validating
    case connected(username: String?)
    case failed(message: String)
}

/// Drives the ListenBrainz settings screen: the username used for recommendations and the
/// token used for scrobbling. All changes go through `ListenBrainzService`; this type mirrors
/// the service's snapshots and turns its errors into messages for the user.
@Observable
@MainActor
final class ListenBrainzSettingsViewModel {

    // MARK: - Recommendations state

    var snapshot = ListenBrainzSnapshot(isEnabled: false, username: nil, validationStatus: .unknown)
    var usernameInput = ""
    var isProcessing = false
    var userFacingError: String?
    var usernameInputValidationError: String?

    // MARK: - Scrobbling state

    var scrobblingSnapshot = ScrobblingSnapshot(isEnabled: false, username: nil, serverRootURL: ListenBrainzService.defaultScrobblingServerURL, validationStatus: .unknown)
    var isScrobblingToggleOn = false
    var tokenInput = ""
    var serverURLInput = ListenBrainzService.defaultScrobblingServerURL
    var scrobblingConnectionState = ScrobblingConnectionState.idle
    var isScrobblingProcessing = false

    private let listenBrainz: ListenBrainzService

    init(service: ListenBrainzService) {
        listenBrainz = service
    }

    // MARK: - Recommendations actions

    func refreshSnapshot() async {
        snapshot = await listenBrainz.currentSnapshot()
    }

    /// Checks the username field as the user types, without any network request.
    /// An empty field is not reported as an error.
    func validateUsernameInputLocally() {
        let acceptable = usernameInput.isEmpty || ListenBrainzUsernameRule.accepts(usernameInput)
        usernameInputValidationError = acceptable
            ? nil
            : "Username contains invalid characters. Use letters, numbers, dashes, or underscores."
    }

    func connect() async {
        await runExclusively {
            try await self.listenBrainz.enable(username: self.usernameInput)
        }
    }

    func disconnect() async {
        await withProcessingFlag {
            await self.listenBrainz.disable()
        }
    }

    func revalidate() async {
        await runExclusively {
            try await self.listenBrainz.revalidate()
        }
    }

    func resetCredentials() async {
        usernameInput.removeAll()
        userFacingError = nil
        await withProcessingFlag {
            await self.listenBrainz.clearCredentials()
        }
    }

    /// Runs a recommendations call unless another one is still going. Any earlier error is
    /// cleared before it starts, a thrown error is turned into `userFacingError`, and the
    /// snapshot is fetched again whether the call worked or not.
    private func runExclusively(_ operation: @MainActor () async throws -> Void) async {
        if isProcessing { return }
        userFacingError = nil
        isProcessing = true
        defer { isProcessing = false }
        do {
            try await operation()
        } catch {
            userFacingError = recommendationsFailureText(error)
        }
        await refreshSnapshot()
    }

    /// Raises `isProcessing` for as long as `work` and the snapshot reload that follows it take.
    private func withProcessingFlag(_ work: @MainActor () async -> Void) async {
        isProcessing = true
        defer { isProcessing = false }
        await work()
        await refreshSnapshot()
    }

    // MARK: - Scrobbling actions

    func refreshScrobblingSnapshot() async {
        let latest = await listenBrainz.scrobblingSnapshot()
        scrobblingSnapshot = latest
        serverURLInput = latest.serverRootURL
        isScrobblingToggleOn = latest.isEnabled
        if let account = latest.username {
            scrobblingConnectionState = .connected(username: account)
        }
    }

    func toggleScrobbling(_ on: Bool) async {
        isScrobblingToggleOn = on
        switch (on, scrobblingConnectionState) {
        case (false, _):
            await listenBrainz.disableScrobbling()
        case (true, .connected):
            await listenBrainz.enableScrobbling()
        default:
            // No token yet: the view shows the token form, and nothing is stored until the check passes.
            return
        }
        await reloadScrobblingSnapshot()
    }

    func validateScrobblingToken() async {
        guard !isScrobblingProcessing, !tokenInput.isEmpty else { return }
        await withScrobblingFlag {
            self.scrobblingConnectionState = .validating
            self.scrobblingConnectionState = await self.connectionStateAfterTokenCheck()
        }
    }

    func startTokenReplacement() {
        resetTokenForm(keepToggleOn: true)
    }

    func resetScrobblingToken() async {
        await withScrobblingFlag {
            await self.listenBrainz.clearScrobblingToken()
            await self.reloadScrobblingSnapshot()
            self.serverURLInput = ListenBrainzService.defaultScrobblingServerURL
            self.resetTokenForm(keepToggleOn: false)
        }
    }

    /// Checks the token from the form against the entered server and describes the result.
    /// When the token is accepted, the scrobbling snapshot is refreshed and the field is emptied.
    private func connectionStateAfterTokenCheck() async -> ScrobblingConnectionState {
        guard let rootURL = enteredServerURL() else {
            return .failed(message: localizedText("Enter a full server URL, such as https://api.listenbrainz.org."))
        }
        do {
            try await listenBrainz.validateAndSaveScrobblingToken(tokenInput, rootURL: rootURL)
        } catch let failure as ListenBrainzError {
            return .failed(message: scrobblingMessage(for: failure))
        } catch {
            return .failed(message: localizedText("Couldn’t check the token. Try again."))
        }
        let saved = await listenBrainz.scrobblingSnapshot()
        scrobblingSnapshot = saved
        tokenInput.removeAll()
        return .connected(username: saved.username)
    }

    /// Raises `isScrobblingProcessing` for as long as `work` takes.
    private func withScrobblingFlag(_ work: @MainActor () async -> Void) async {
        isScrobblingProcessing = true
        defer { isScrobblingProcessing = false }
        await work()
    }

    private func reloadScrobblingSnapshot() async {
        scrobblingSnapshot = await listenBrainz.scrobblingSnapshot()
    }

    /// The server URL from the form (or the default when the field is empty), normalized.
    /// `nil` when the result is not an absolute URL.
    private func enteredServerURL() -> URL? {
        let typed = serverURLInput.isEmpty ? ListenBrainzService.defaultScrobblingServerURL : serverURLInput
        guard let parsed = URL(string: ListenBrainzService.normalizeServerURL(typed)), parsed.scheme != nil else {
            return nil
        }
        return parsed
    }

    private func resetTokenForm(keepToggleOn: Bool) {
        tokenInput.removeAll()
        isScrobblingToggleOn = keepToggleOn
        scrobblingConnectionState = .idle
    }

    // MARK: - Messages

    /// Looks `key` up in the string catalog for the selected UI language and fills in any
    /// format arguments.
    private func localizedText(_ key: String, _ arguments: CVarArg...) -> String {
        let catalogKey = String.LocalizationValue(key)
        let template = String(localized: catalogKey, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        return String(format: template, arguments: arguments)
    }

    private func rateLimitMessage(retryAfter: TimeInterval?) -> String {
        guard let retryAfter else {
            return localizedText("Too many requests. Try again in a moment.")
        }
        return localizedText("Too many requests. Try again in %lld seconds.", Int(retryAfter))
    }

    private func recommendationsFailureText(_ error: any Error) -> String {
        guard let failure = error as? ListenBrainzError else {
            return localizedText("Couldn’t reach ListenBrainz. Check the connection and try again.")
        }
        return recommendationsMessage(for: failure)
    }

    /// Message for a failed recommendations call. Cases with a value to show format it here;
    /// every other case only picks the catalog key.
    private func recommendationsMessage(for failure: ListenBrainzError) -> String {
        let key: String
        switch failure {
        case .rateLimited(let wait):
            return rateLimitMessage(retryAfter: wait)
        case .httpError(let code):
            return localizedText("ListenBrainz returned an error (%lld). Try again.", code)
        case .invalidUsername: key = "Use letters, numbers, dashes, or underscores in the username."
        case .userNotFound: key = "No ListenBrainz account uses this username."
        case .network: key = "Couldn’t reach ListenBrainz. Check the connection and try again."
        case .unauthorized: key = "ListenBrainz rejected the request. Check the account settings."
        case .decoding: key = "Couldn’t read the response from ListenBrainz."
        }
        return localizedText(key)
    }

    /// Message for a failed token check, built the same way as `recommendationsMessage(for:)`.
    private func scrobblingMessage(for failure: ListenBrainzError) -> String {
        let key: String
        switch failure {
        case .rateLimited(let wait):
            return rateLimitMessage(retryAfter: wait)
        case .httpError(let code):
            return localizedText("The server returned an error (%lld). Try again.", code)
        case .unauthorized: key = "The token is invalid or was revoked. Check the ListenBrainz account settings."
        case .network: key = "Couldn’t reach the server. Check the connection and URL."
        case .decoding: key = "Couldn’t read the server response."
        case .invalidUsername, .userNotFound: key = "Couldn’t validate the token. Check the token and URL."
        }
        return localizedText(key)
    }
}
