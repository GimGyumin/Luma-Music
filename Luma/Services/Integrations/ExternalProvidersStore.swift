// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// Keeps the user's external release providers as a JSON array in UserDefaults.
/// Access is synchronous and happens on the main actor (the module's default isolation),
/// so the store needs no locking of its own.
final class ExternalProvidersStore {
    private static let storageKey = "app.luma.integrations.external-providers"
    private let storage: UserDefaults

    init(defaults: UserDefaults = .standard) {
        storage = defaults
    }

    /// Stored providers in saved order; empty when nothing is stored or the data is unreadable.
    func load() -> [ExternalReleaseProvider] {
        guard let stored = storage.data(forKey: Self.storageKey),
              let providers = try? JSONDecoder().decode([ExternalReleaseProvider].self, from: stored)
        else { return [] }
        return providers
    }

    func save(_ providers: [ExternalReleaseProvider]) {
        do {
            let encoded = try JSONEncoder().encode(providers)
            storage.set(encoded, forKey: Self.storageKey)
        } catch {
            Logger.integrations.error("ExternalProvidersStore: JSON encoding failed")
        }
    }

    func add(_ provider: ExternalReleaseProvider) {
        rewrite { providers in providers.append(provider) }
    }

    func remove(id: UUID) {
        rewrite { providers in providers.removeAll { $0.id == id } }
    }

    /// Replaces the provider with the same id; the list is written back even when none matches.
    func update(_ provider: ExternalReleaseProvider) {
        rewrite { providers in
            guard let slot = providers.firstIndex(where: { $0.id == provider.id }) else { return }
            providers[slot] = provider
        }
    }

    private func rewrite(_ change: (inout [ExternalReleaseProvider]) -> Void) {
        var providers = load()
        change(&providers)
        save(providers)
    }
}
