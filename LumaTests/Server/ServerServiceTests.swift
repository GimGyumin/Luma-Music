// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftData
@testable import Luma

// MARK: - Mock

/// Dictionary-backed keychain shared by several suites. Values are JSON-encoded the
/// way the real keychain wrapper stores them.
@MainActor
final class MockKeychain: KeychainServiceProtocol {
    private var entries: [String: Data] = [:]
    private var rejectsWrites = false
    /// Awaited at the start of every `retrieve`, with the key being read.
    var retrieveOperation: ((String) async -> Void)?

    func setShouldFailOnStore(_ value: Bool) { rejectsWrites = value }

    func store<T: Codable & Sendable>(_ value: T, forKey key: String) async throws {
        guard !rejectsWrites else {
            throw LumaError.keychainWriteFailed(-1)
        }
        entries[key] = try JSONEncoder().encode(value)
    }

    func retrieve<T: Codable & Sendable>(_ type: T.Type, forKey key: String) async throws -> T? {
        if let hook = retrieveOperation {
            await hook(key)
        }
        return try entries[key].map { try JSONDecoder().decode(T.self, from: $0) }
    }

    func delete(forKey key: String) async throws {
        entries[key] = nil
    }
}

/// Raised by `MockCacheService` whenever a caller tries to put audio into it.
private struct CacheFakeRejectsWrites: Error {}

/// Empty cache shared by several suites: it reports nothing stored, refuses writes,
/// and answers lookups with `cachedFileURL`.
@MainActor
final class MockCacheService: CacheServiceProtocol {
    var cachedFileURL: URL?

    var usedBytes: Int64 {
        get async { 0 }
    }
    var trackCount: Int {
        get async { 0 }
    }
    var lyricsUsedBytes: Int64 {
        get async { 0 }
    }
    var lyricsCount: Int {
        get async { 0 }
    }

    func cachedURL(forSongId songId: String, serverId: UUID) async -> URL? { cachedFileURL }

    func store(data _: Data, forSongId _: String, serverId _: UUID, mimeType _: String) async throws -> URL {
        throw CacheFakeRejectsWrites()
    }

    func store(fileAt sourceURL: URL, forSongId songId: String, serverId: UUID, mimeType: String) async throws -> URL {
        throw CacheFakeRejectsWrites()
    }

    func touch(songId _: String, serverId _: UUID) async {}
    func setMaxBytes(_ value: Int64) async {}
    func invalidate(songId _: String, serverId _: UUID) async {}
    func clearAll() async {}
    func clearAudioTracksOnly() async {}
    func clearLyricsCache() async {}
    func clearAllForServer(_: UUID) async {}
}

// MARK: - Suite

@Suite("ServerService")
@MainActor
struct ServerServiceTests {

    /// A `ServerService` over an in-memory store. Pass `store` to share persistence
    /// between two services (an app relaunch); the mocks are created here rather than
    /// in default arguments so they are built on the main actor.
    private func makeSubject(
        keychain: MockKeychain? = nil,
        store: ModelContainer? = nil
    ) throws -> (service: ServerService, state: ServerState) {
        let persistence = try store ?? ModelContainer.luma(inMemory: true)
        let serverState = ServerState()
        let subject = ServerService(
            state: serverState, keychain: keychain ?? MockKeychain(),
            modelContainer: persistence, cacheService: MockCacheService()
        )
        return (service: subject, state: serverState)
    }

    /// Adds an account with no custom headers.
    private func addAccount(
        to service: ServerService,
        named displayName: String,
        at baseURL: String,
        user username: String,
        password: String
    ) async throws {
        try await service.addServer(displayName: displayName, baseURL: baseURL, username: username, password: password, customHeaders: [:])
    }

    // MARK: addServer

    @Test func passwordRecoveryCannotContinueAfterLogout() async throws {
        let vault = MockKeychain()
        let (subject, accounts) = try makeSubject(keychain: vault)
        try await subject.addServer(displayName: "Saved Music", baseURL: "not-a-url",
                                    username: "listener", password: "", customHeaders: ["X-Test": "fixture"])
        let saved = try #require(accounts.activeServer)
        let secretKey = ServerCredentials.keychainKey(for: saved.id)

        // Sign out (and straight back) the moment the recovery flow reads the stored secret.
        vault.retrieveOperation = { key in
            if key == secretKey {
                accounts.isSigningOut = true
                accounts.isSigningOut = false
            }
        }

        await #expect(throws: CancellationError.self) {
            try await subject.restorePassword("new-password", for: saved)
        }

        vault.retrieveOperation = nil
        let stored = try await vault.retrieve(ServerCredentials.self, forKey: secretKey)
        #expect(stored?.password == "")
        #expect(stored?.customHeaders == ["X-Test": "fixture"])
        #expect(accounts.needsCredentialReentry)
    }

    @Test func quickConnectVerificationStateTracksCredentials() async throws {
        let vault = MockKeychain()
        let (subject, accounts) = try makeSubject(keychain: vault)
        try await addAccount(to: subject, named: "Music", at: "https://music.example.com", user: "listener", password: "")
        let accountID = try #require(accounts.activeServer?.id)

        // Replace the stored secret with a Quick Connect token and no password.
        let tokenOnly = ServerCredentials(password: "", customHeaders: [:], jellyfinAccessToken: "quick-connect-token")
        try await vault.store(tokenOnly, forKey: ServerCredentials.keychainKey(for: accountID))
        await subject.refreshCredentialAvailability()
        #expect(accounts.needsSubsonicVerification)
        #expect(accounts.needsCredentialReentry == false)

        try await subject.updateServer(id: accountID, displayName: "Music", baseURL: "https://music.example.com",
                                       username: "listener", password: "verified-password", customHeaders: [:])
        #expect(accounts.needsSubsonicVerification == false)

        let active = try await subject.activeCredentials()
        #expect(active.password == "verified-password")
        #expect(active.jellyfinAccessToken == nil)

        await subject.loadPersistedState()
        #expect(accounts.needsSubsonicVerification == false)
    }

    @Test func firstAddedAccountBecomesActive() async throws {
        let (subject, accounts) = try makeSubject()

        try await addAccount(to: subject, named: "My Server", at: "https://music.example.com", user: "admin", password: "secret")

        #expect(accounts.servers.count == 1)
        let active = accounts.activeServer
        #expect(active?.username == "admin")
        #expect(active?.displayName == "My Server")
    }

    @Test func secondAccountLeavesFirstOneActive() async throws {
        let (subject, accounts) = try makeSubject()

        try await addAccount(to: subject, named: "S1", at: "https://s1.example.com", user: "user1", password: "pass")
        try await addAccount(to: subject, named: "S2", at: "https://s2.example.com", user: "user2", password: "pass")

        #expect(accounts.servers.count == 2)
        #expect(accounts.activeServer?.username == "user1")
    }

    @Test func addServer_afterActiveServerRemoved_activatesAndPersistsNewServer() async throws {
        let (subject, accounts) = try makeSubject()
        try await addAccount(to: subject, named: "Active", at: "https://first.example.com", user: "first", password: "secret")
        let removedID = try #require(accounts.activeServer?.id)
        try await addAccount(to: subject, named: "Inactive", at: "https://second.example.com", user: "second", password: "secret")

        try await subject.removeServer(id: removedID)
        #expect(accounts.activeServer == nil)
        #expect(accounts.servers.count == 1)

        try await addAccount(to: subject, named: "New login", at: "https://third.example.com", user: "third", password: "secret")
        let replacementID = try #require(accounts.activeServer?.id)
        #expect(accounts.activeServer?.username == "third")
        #expect(accounts.servers.count == 2)

        // The new active choice must survive a reload from disk.
        await subject.loadPersistedState()
        #expect(accounts.activeServer?.id == replacementID)
    }

    @Test func malformedHeaderNameIsRejected() async throws {
        let (subject, _) = try makeSubject()

        await #expect(throws: LumaError.self) {
            try await subject.addServer(displayName: "S", baseURL: "https://s.example.com", username: "u", password: "p", customHeaders: ["Bad Header": "value"])
        }
    }

    @Test func failedKeychainWriteLeavesNoAccount() async throws {
        let vault = MockKeychain()
        vault.setShouldFailOnStore(true)
        let (subject, accounts) = try makeSubject(keychain: vault)

        // The failure itself is expected; only the resulting state matters here.
        try? await addAccount(to: subject, named: "S", at: "https://s.example.com", user: "u", password: "p")

        #expect(accounts.servers.isEmpty)
        #expect(accounts.activeServer == nil)
    }

    // MARK: removeServer

    @Test func removingOnlyAccountClearsActiveState() async throws {
        let (subject, accounts) = try makeSubject()
        try await addAccount(to: subject, named: "S", at: "https://s.example.com", user: "u", password: "p")

        let onlyAccount = try #require(accounts.servers.first)
        try await subject.removeServer(id: onlyAccount.id)

        #expect(accounts.servers.isEmpty)
        #expect(accounts.activeServer == nil)
        #expect(accounts.isConnected == false)
    }

    @Test func removingUnknownAccountThrows() async throws {
        let (subject, _) = try makeSubject()

        await #expect(throws: LumaError.self) {
            try await subject.removeServer(id: UUID())
        }
    }

    // MARK: setActiveServer

    @Test func switchingAccountChangesActiveServer() async throws {
        let (subject, accounts) = try makeSubject()
        try await addAccount(to: subject, named: "S1", at: "https://s1.example.com", user: "user1", password: "pass")
        try await addAccount(to: subject, named: "S2", at: "https://s2.example.com", user: "user2", password: "pass")

        let second = try #require(accounts.servers.first(where: { $0.username == "user2" }))
        try await subject.setActiveServer(id: second.id)

        #expect(accounts.activeServer?.username == "user2")
        #expect(accounts.isConnected == false)
    }

    @Test func switchingToUnknownAccountThrows() async throws {
        let (subject, _) = try makeSubject()

        await #expect(throws: LumaError.self) {
            try await subject.setActiveServer(id: UUID())
        }
    }

    // MARK: loadPersistedState

    @Test func relaunchRestoresSavedAccounts() async throws {
        let vault = MockKeychain()
        let sharedStore = try ModelContainer.luma(inMemory: true)

        let firstLaunch = try makeSubject(keychain: vault, store: sharedStore)
        try await addAccount(to: firstLaunch.service, named: "Persisted", at: "https://s.example.com", user: "user", password: "pass")

        // A relaunch: fresh state and service, same keychain and store.
        let relaunch = try makeSubject(keychain: vault, store: sharedStore)
        #expect(relaunch.state.servers.isEmpty)

        await relaunch.service.loadPersistedState()

        #expect(relaunch.state.servers.count == 1)
        #expect(relaunch.state.activeServer?.username == "user")
        #expect(relaunch.state.isLoadingPersistedState == false)
    }
}
