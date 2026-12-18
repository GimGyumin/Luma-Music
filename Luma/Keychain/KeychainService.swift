// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Security
import OSLog

/// Writes a Keychain item by trying an in-place update first and only inserting when nothing
/// exists yet, so a failed write never removes a credential that was already stored.
nonisolated enum KeychainUpsert {
    static func perform(update: () -> OSStatus, add: () -> OSStatus) -> OSStatus {
        let firstAttempt = update()
        guard firstAttempt == errSecItemNotFound else { return firstAttempt }
        let insertion = add()
        guard insertion == errSecDuplicateItem else { return insertion }
        // Someone else created the item after our update missed it; update that copy instead.
        return update()
    }
}

actor KeychainService: KeychainServiceProtocol {
    /// Shared `kSecAttrService` value: every Luma credential lives under it, which keeps
    /// lookups and cleanup scoped to this app's items.
    private let service = "app.luma.server-credentials"

    func store<T: Codable & Sendable>(_ value: T, forKey key: String) async throws {
        let payload = try JSONEncoder().encode(value)
        let lookup = itemQuery(account: key)
        let changes: [String: Any] = [
            kSecValueData as String: payload,
            // Readable after the first unlock so that track changes on the lock screen can
            // still fetch credentials. Writing it on update also moves older items that were
            // stored with the stricter WhenUnlocked class over to this one.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let insertion = lookup.merging(changes) { _, replacement in replacement }

        let outcome = KeychainUpsert.perform(
            update: { SecItemUpdate(lookup as CFDictionary, changes as CFDictionary) },
            add: { SecItemAdd(insertion as CFDictionary, nil) }
        )
        if outcome != errSecSuccess {
            // The encoded payload can hold secrets, so only the key and status are logged.
            logFailure("write", key: key, status: outcome)
            throw LumaError.keychainWriteFailed(outcome)
        }
    }

    func retrieve<T: Codable & Sendable>(_ type: T.Type, forKey key: String) async throws -> T? {
        var lookup = itemQuery(account: key)
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne

        var found: AnyObject?
        let outcome = SecItemCopyMatching(lookup as CFDictionary, &found)

        switch outcome {
        case errSecSuccess:
            guard let encoded = found as? Data else { return nil }
            return try JSONDecoder().decode(type, from: encoded)
        case errSecItemNotFound:
            return nil
        default:
            logFailure("read", key: key, status: outcome)
            throw LumaError.keychainReadFailed(outcome)
        }
    }

    func delete(forKey key: String) async throws {
        let outcome = SecItemDelete(itemQuery(account: key) as CFDictionary)
        switch outcome {
        case errSecSuccess, errSecItemNotFound:
            return
        default:
            logFailure("delete", key: key, status: outcome)
            throw LumaError.keychainDeleteFailed(outcome)
        }
    }

    // MARK: - Helpers

    /// Identifies one generic-password item of this app by its account name.
    private func itemQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private func logFailure(_ operation: String, key: String, status: OSStatus) {
        Logger.keychain.error("Keychain \(operation, privacy: .public) failed for key '\(key, privacy: .public)' — OSStatus \(status)")
    }
}
