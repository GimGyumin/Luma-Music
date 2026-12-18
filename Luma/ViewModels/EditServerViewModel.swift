// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

/// State for editing a saved server: the editable fields, the values they started from (to
/// detect unsaved edits), and saving, which only happens after a successful connection test.
@Observable
@MainActor
final class EditServerViewModel {
    var serverURL: String
    var username: String
    var password = ""
    var customHeaders = [CustomHeaderEntry]()

    var isSaving = false
    var isLoadingCredentials = true
    var connectionError: ConnectionTestError?
    var saveError: String?

    var hasUnsavedChanges: Bool {
        let matchesBaseline = serverURL == baseline.url
            && username == baseline.user
            && password == baseline.password
            && Self.sameHeaders(customHeaders, baseline.headers)
        return !matchesBaseline
    }

    var canSave: Bool {
        guard !username.isEmpty, !password.isEmpty else { return false }
        return !serverURL.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var isHTTP: Bool {
        let lowered = serverURL.lowercased()
        return lowered.hasPrefix("http://")
    }

    /// Last values known to be stored for the server.
    private struct Baseline {
        var url: String
        var user: String
        var password = ""
        var headers: [CustomHeaderEntry] = []
    }

    private let editedServerID: UUID
    private var baseline: Baseline
    private let serverService: any ServerServiceProtocol

    init(server: ServerSnapshot, serverService service: any ServerServiceProtocol) {
        editedServerID = server.id
        serverURL = server.baseURL
        username = server.username
        baseline = Baseline(url: server.baseURL, user: server.username)
        serverService = service
    }

    func loadCredentials() async {
        isLoadingCredentials = true
        defer { isLoadingCredentials = false }
        do {
            let stored = try await serverService.activeCredentials()
            let rows = stored.customHeaders
                .sorted(by: { $0.key < $1.key })
                .map { header in CustomHeaderEntry(key: header.key, value: header.value) }
            password = stored.password
            baseline.password = stored.password
            customHeaders = rows
            baseline.headers = rows
        } catch LumaError.credentialsMissing {
            // The Keychain item is gone (a bundle ID change can cause this). Leave the password
            // empty so the user can type it again.
            password = ""
            baseline.password = ""
            saveError = String(localized: "Enter your server password again to reconnect.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        } catch {
            showFailure(error)
        }
    }

    func save() async {
        guard !isSaving else { return }
        (connectionError, saveError) = (nil, nil)
        isSaving = true
        defer { isSaving = false }

        let address = serverURL.trimmingCharacters(in: .whitespaces)
        let headerMap = headerDictionary()

        guard await passesConnectionTest(url: address, headers: headerMap) else { return }

        let hostLabel = URL(string: address)?.host ?? address
        do {
            try await serverService.updateServer(
                id: editedServerID, displayName: hostLabel, baseURL: address,
                username: username, password: password, customHeaders: headerMap
            )
            baseline = Baseline(url: address, user: username, password: password, headers: customHeaders)
        } catch {
            showFailure(error)
        }
    }

    func addCustomHeader() {
        customHeaders += [CustomHeaderEntry()]
    }

    func removeCustomHeader(id rowID: UUID) {
        customHeaders.removeAll(where: { $0.id == rowID })
    }

    // MARK: - Private

    /// Runs the connection test, storing a failure in `connectionError` and returning false.
    private func passesConnectionTest(url: String, headers: [String: String]) async -> Bool {
        do {
            try await serverService.testConnection(url: url, username: username, password: password, customHeaders: headers)
            return true
        } catch let failure as ConnectionTestError {
            connectionError = failure
        } catch {
            let bridged = error as NSError
            connectionError = .unknown(domain: bridged.domain, code: bridged.code)
        }
        return false
    }

    /// Rows with a name, as a dictionary; a later row wins when two share a name.
    private func headerDictionary() -> [String: String] {
        customHeaders.reduce(into: [:]) { headers, row in
            guard !row.key.isEmpty else { return }
            headers[row.key] = row.value
        }
    }

    /// Puts a failure's description where the screen shows save problems.
    private func showFailure(_ error: any Error) {
        saveError = error.localizedDescription
    }

    private static func sameHeaders(_ lhs: [CustomHeaderEntry], _ rhs: [CustomHeaderEntry]) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { left, right in
            left.key == right.key && left.value == right.value
        }
    }
}
