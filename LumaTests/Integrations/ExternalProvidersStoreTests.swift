// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
@testable import Luma

@Suite("ExternalProvidersStore")
struct ExternalProvidersStoreTests {

    /// A defaults suite with a unique name, so no test sees another test's data.
    private func scratchDefaults(prefix: String) -> UserDefaults {
        UserDefaults(suiteName: prefix + UUID().uuidString)!
    }

    private func emptyStore() -> ExternalProvidersStore {
        ExternalProvidersStore(defaults: scratchDefaults(prefix: "test.providers."))
    }

    /// A new Bandcamp provider with a fresh id on every call.
    private func bandcamp() -> ExternalReleaseProvider {
        ExternalReleaseProvider(
            id: UUID(),
            name: "Bandcamp",
            urlTemplate: "https://bandcamp.com/search?q=%s"
        )
    }

    @Test("A store that was never written to loads nothing")
    func freshStoreIsEmpty() {
        #expect(emptyStore().load().isEmpty)
    }

    @Test("Saving then loading gives back an identical provider")
    func savedProvidersComeBackUnchanged() {
        let providers = emptyStore()
        let provider = bandcamp()

        providers.save([provider])

        #expect(providers.load() == [provider])
    }

    @Test("Adding providers keeps them in insertion order")
    func addKeepsInsertionOrder() {
        let providers = emptyStore()
        let first = bandcamp()
        let second = ExternalReleaseProvider(name: "Beatport", urlTemplate: "https://beatport.com/search?q=%s")

        providers.add(first)
        providers.add(second)

        let stored = providers.load()
        #expect(stored.count == 2)
        #expect(stored.first == first)
        #expect(stored.last == second)
    }

    @Test("Removing by id drops that provider")
    func removeDropsMatchingProvider() {
        let providers = emptyStore()
        let provider = bandcamp()
        providers.add(provider)

        providers.remove(id: provider.id)

        #expect(providers.load().isEmpty)
    }

    @Test("Removing an id that is not stored changes nothing")
    func removeWithStrangerIdIsHarmless() {
        let providers = emptyStore()
        providers.add(bandcamp())

        providers.remove(id: UUID())

        #expect(providers.load().count == 1)
    }

    @Test("Updating swaps in the edited provider under the same id")
    func updateSwapsMatchingProvider() {
        let providers = emptyStore()
        let original = bandcamp()
        providers.add(original)

        var renamed = original
        renamed.name = "Bandcamp Pro"
        providers.update(renamed)

        let stored = providers.load()
        #expect(stored.count == 1)
        #expect(stored.first?.id == original.id)
        #expect(stored.first?.name == "Bandcamp Pro")
    }

    @Test("Unreadable stored data loads as an empty list instead of crashing")
    func garbageInDefaultsLoadsAsEmpty() {
        let defaults = scratchDefaults(prefix: "test.corrupt.")
        // Same key the store persists under.
        let storageKey = "app.luma.integrations.external-providers"
        defaults.set(Data("not-valid-json".utf8), forKey: storageKey)

        let providers = ExternalProvidersStore(defaults: defaults)

        #expect(providers.load().isEmpty)
    }
}
