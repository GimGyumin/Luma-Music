// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import Testing
@testable import Luma

@MainActor
struct LocalStoreMigrationTests {
    @Test(arguments: ["fresh", "completed", "pendingWelcome"])
    func onlyAnEstablishedInstallationImportsTheLegacyServer(_ installation: String) throws {
        let id = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let defaults = try #require(UserDefaults(suiteName: "LumaStoreMigrationTests.\(id)"))
        defer { defaults.removePersistentDomain(forName: "LumaStoreMigrationTests.\(id)") }
        // Merely seeing the splash on a reinstallation must never unlock the old group store.
        defaults.set("seen", forKey: AppIntroductionVersion.storageKey)
        defaults.set(installation == "completed", forKey: "onboardingComplete")
        defaults.set(installation == "pendingWelcome", forKey: "luma.onboarding.pendingWelcome")

        let legacyURL = directory.appendingPathComponent("shared.store")
        let localURL = directory.appendingPathComponent("local.store")
        let legacy = try makeContainer("default", at: legacyURL)
        let serverID = UUID()
        legacy.mainContext.insert(ServerConfig(
            id: serverID, displayName: "Previous Library", baseURL: "https://fixture.invalid",
            username: "previous-listener", isActive: true
        ))
        try legacy.mainContext.save()

        try ModelContainer.migrateLegacyLocalStoreIfNeeded(from: [legacyURL], to: localURL, defaults: defaults)
        let local = try makeContainer("luma-local", at: localURL)
        let adoptedServers = try local.mainContext.fetch(FetchDescriptor<ServerConfig>())
        #expect(adoptedServers.map(\.id) == (installation == "fresh" ? [] : [serverID]))
        #expect(try legacy.mainContext.fetchCount(FetchDescriptor<ServerConfig>()) == 1)
    }

    @Test func sharedStoresMergeIntoTheSandboxOnce() throws {
        let id = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = try #require(UserDefaults(suiteName: "LumaSharedStoreTests.\(id)"))
        defer { defaults.removePersistentDomain(forName: "LumaSharedStoreTests.\(id)") }

        let url = directory.appendingPathComponent("luma-session.store")
        let shared = try ModelContainer(for: PlaybackSession.self,
            configurations: ModelConfiguration("luma-session", url: url, cloudKitDatabase: .none))
        let newer = PlaybackSession(currentPosition: 42)
        newer.lastUpdated = Date(timeIntervalSince1970: 200)
        shared.mainContext.insert(newer)
        try shared.mainContext.save()

        let local = try ModelContainer.session(inMemory: true)
        let older = PlaybackSession(currentPosition: 7)
        older.lastUpdated = Date(timeIntervalSince1970: 100)
        local.mainContext.insert(older)
        try local.mainContext.save()

        ModelContainer.mergeSharedSessionStore(into: local, from: url, defaults: defaults)
        ModelContainer.mergeSharedSessionStore(into: local, from: url, defaults: defaults)

        let sessions = try ModelContext(local).fetch(FetchDescriptor<PlaybackSession>())
        #expect(sessions.map(\.currentPosition) == [42])
        #expect(try shared.mainContext.fetchCount(FetchDescriptor<PlaybackSession>()) == 1)
    }

    @Test func aRemovedAccountKeepsItsIdentifier() throws {
        let suite = "LumaAccountMemoryTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        AccountIdentifierMemory.remember(id, baseURL: "https://fixture.invalid", username: "a", defaults: defaults)
        #expect(AccountIdentifierMemory.id(baseURL: "https://fixture.invalid", username: "a", defaults: defaults) == id)
        #expect(AccountIdentifierMemory.id(baseURL: "https://fixture.invalid", username: "b", defaults: defaults) == nil)
    }

    private func makeContainer(_ name: String, at url: URL) throws -> ModelContainer {
        let configuration = ModelConfiguration(name, url: url, cloudKitDatabase: .none)
        return try ModelContainer(for: ServerConfig.self, configurations: configuration)
    }
}
