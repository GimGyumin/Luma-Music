// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Security

/// Asks the iPhone first, and the music server itself when the iPhone is out of reach.
@MainActor
final class StandaloneTransport: WatchTransport {
    var onState: ((WatchState) -> Void)? {
        get { phone.onState }
        set { phone.onState = newValue }
    }
    var onReachabilityChange: ((Bool) -> Void)? {
        get { phone.onReachabilityChange }
        set { phone.onReachabilityChange = newValue }
    }
    var onDownloadOrder: ((WatchDownloadOrder) -> Void)? {
        get { phone.onDownloadOrder }
        set { phone.onDownloadOrder = newValue }
    }

    private let phone: any WatchTransport
    private var server: WatchServer?
    private(set) var library: String?

    init(phone: any WatchTransport, account: WatchAccount? = WatchAccountStore.load()) {
        self.phone = phone
        server = account.map(WatchServer.init)
        library = account?.library
    }

    func activate() { phone.activate() }

    func send(_ request: WatchRequest) async throws -> WatchReply {
        do {
            return try await phone.send(request)
        } catch is WatchUnreachableError {
            guard let server, let reply = await server.reply(to: request) else { throw WatchUnreachableError() }
            return reply
        }
    }

    /// Takes the iPhone's current ticket; signing out there removes it here.
    func refreshAccount() async {
        switch try? await phone.send(.account) {
        case .account(let account):
            WatchAccountStore.save(account)
            server = WatchServer(account: account)
            library = account.library
        case .noTicket(let other):
            // The ticket held is for an account the iPhone has left.
            WatchAccountStore.delete()
            server = nil
            library = other
        case .failure(.signedOut):
            WatchAccountStore.delete()
            server = nil
            library = ""
        default:
            break
        }
    }
}

/// The ticket is kept in the watch's Keychain and nowhere else.
nonisolated enum WatchAccountStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.luma.watch.account",
         kSecAttrAccount as String: "active"]
    }

    static func load() -> WatchAccount? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(WatchAccount.self, from: data)
    }

    static func save(_ account: WatchAccount) {
        guard account != load(), let data = try? JSONEncoder().encode(account) else { return }
        delete()
        var item = query
        item[kSecValueData as String] = data
        // Downloads resume with the wrist down, and the ticket never leaves this watch.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
