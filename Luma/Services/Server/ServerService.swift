// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import CryptoKit
import Foundation
import SwiftData
import SwiftSonic
import OSLog

actor ServerService: ServerServiceProtocol {
    nonisolated let state: ServerState

    private let jellyfinSession: URLSession
    /// Where each account's password, Quick Connect token and custom headers live.
    private let credentialStore: any KeychainServiceProtocol
    private let modelContainer: ModelContainer
    private let cacheService: any CacheServiceProtocol
    /// Joins concurrent Keychain+URLSession client builds — cold start used to stampede this.
    private var clientGeneration: UInt64 = 0
    private var clientInFlight: Task<SwiftSonicClient, Error>?
    private var clientInFlightIdentity: ServerRequestIdentity?
    private var cachedClientIdentity: ServerRequestIdentity?
    /// Reused client for the current active server, so playback state transitions and
    /// periodic reports do not rebuild Keychain + URLSession every time.
    private var reusableClient: SwiftSonicClient?
    private var cachedClientServerID: UUID?

    init(state sharedState: ServerState, keychain: any KeychainServiceProtocol, modelContainer: ModelContainer, cacheService: any CacheServiceProtocol, jellyfinSession: URLSession = .shared) {
        self.jellyfinSession = jellyfinSession
        state = sharedState
        credentialStore = keychain
        self.modelContainer = modelContainer
        self.cacheService = cacheService
    }

    func addServer(displayName: String, baseURL: String, username: String, password: String, customHeaders: [String: String]) async throws {
        try ensureValidHeaders(customHeaders)
        try await storeNewAccount(
            named: displayName, at: baseURL, user: username,
            credentials: ServerCredentials(password: password, customHeaders: customHeaders)
        )
    }

    func addServerWithJellyfinToken(
        displayName: String, baseURL: String, username: String,
        jellyfinAccessToken: String, customHeaders: [String: String]
    ) async throws {
        try ensureValidHeaders(customHeaders)
        guard let serverURL = URL(string: baseURL) else { throw ConnectionTestError.invalidURL }
        let client = try await jellyfinClient(url: serverURL, token: jellyfinAccessToken, headers: customHeaders)
        let user = try await client.currentUser()
        guard user.name == username, !user.id.isEmpty else {
            throw JellyfinClientError.missingAuthenticatedUser
        }
        guard !Task.isCancelled else { throw CancellationError() }

        let tokenCredentials = ServerCredentials(password: "", customHeaders: customHeaders, jellyfinAccessToken: jellyfinAccessToken)
        try await storeNewAccount(named: displayName, at: baseURL, user: username, credentials: tokenCredentials)
    }

    /// Saves a newly signed-in account. The Keychain entry is written before the SwiftData
    /// record, so a failed record save only has to remove that one entry again.
    private func storeNewAccount(
        named displayName: String, at baseURL: String, user username: String,
        credentials: ServerCredentials
    ) async throws {
        let revision = try await MainActor.run {
            guard state.canPersistServer else { throw CancellationError() }
            return state.accountRevision
        }
        // The same account signing in again keeps its identifier, so its Replay
        // history and saved queue are found again.
        let configId = await MainActor.run {
            let context = ModelContext(modelContainer)
            guard let remembered = AccountIdentifierMemory.id(baseURL: baseURL, username: username),
                  (try? context.fetch(FetchDescriptor<ServerConfig>()))?.contains(where: { $0.id == remembered }) == false
            else { return UUID() }
            return remembered
        }
        let entryKey = ServerCredentials.keychainKey(for: configId)

        // Keychain first: if SwiftData save fails below, we can roll back with a single delete.
        try await credentialStore.store(credentials, forKey: entryKey)

        do {
            guard !Task.isCancelled else { throw CancellationError() }
            try await MainActor.run { [modelContainer] in
                guard !Task.isCancelled, state.canPersistServer, state.accountRevision == revision else {
                    throw CancellationError()
                }
                let context = ModelContext(modelContainer)
                let existing = try context.fetch(FetchDescriptor<ServerConfig>())
                // Deleting the active server can leave other, inactive records.
                // A successful new sign-in must restore an active server in that case.
                let shouldActivate = !existing.contains(where: \.isActive)
                let record = ServerConfig(
                    id: configId, displayName: displayName, baseURL: baseURL,
                    username: username, isActive: shouldActivate
                )
                context.insert(record)
                try context.save()
                let added = ServerSnapshot(from: record)
                state.servers = existing.map { ServerSnapshot(from: $0) } + [added]
                state.activeServer = shouldActivate
                    ? added
                    : existing.first(where: \.isActive).map { ServerSnapshot(from: $0) }
            }
        } catch {
            try? await credentialStore.delete(forKey: entryKey)
            throw error
        }
        await refreshCredentialAvailability()
    }

    func removeServer(id serverID: UUID) async throws {
        let entryKey = ServerCredentials.keychainKey(for: serverID)

        try await MainActor.run { [modelContainer] in
            let context = ModelContext(modelContainer)
            let matches = try context.fetch(FetchDescriptor<ServerConfig>(predicate: #Predicate { $0.id == serverID }))
            guard let record = matches.first else { throw LumaError.serverNotFound(id: serverID) }
            AccountIdentifierMemory.remember(record.id, baseURL: record.baseURL, username: record.username)
            context.delete(record)
            try context.save()
            state.servers.removeAll { $0.id == serverID }
            guard state.activeServer?.id == serverID else { return }
            state.activeServer = nil
            state.isConnected = false
        }

        await refreshCredentialAvailability()

        // Best-effort: an orphaned Keychain entry is harmless if this fails.
        try? await credentialStore.delete(forKey: entryKey)
    }

    func setActiveServer(id selectedID: UUID) async throws {
        let knownIDs = try await MainActor.run { [modelContainer] in
            let context = ModelContext(modelContainer)
            let records = try context.fetch(FetchDescriptor<ServerConfig>())
            guard let chosen = records.first(where: { $0.id == selectedID }) else {
                throw LumaError.serverNotFound(id: selectedID)
            }
            for record in records {
                record.isActive = record === chosen
            }
            try context.save()
            state.activeServer = ServerSnapshot(from: chosen)
            state.isConnected = false
            return records.map(\.id)
        }

        await refreshCredentialAvailability()

        // Best-effort: clear the audio cache for every server that is no longer active.
        let inactiveIDs = knownIDs.filter { $0 != selectedID }
        if inactiveIDs.isEmpty {
            Logger.server.debug("No other servers to clean cache for at switch.")
            return
        }
        for inactiveID in inactiveIDs {
            await cacheService.clearAllForServer(inactiveID)
        }
        let clearedCount = inactiveIDs.count
        Logger.server.info("Cleared cache for \(clearedCount) non-active server(s) at switch.")
    }

    func updateCustomHeaders(_ headers: [String: String], forServer serverID: UUID) async throws {
        discardCachedClient()
        try ensureValidHeaders(headers)
        let entryKey = ServerCredentials.keychainKey(for: serverID)
        let stored = try await credentialStore.retrieve(ServerCredentials.self, forKey: entryKey)
        guard let stored else { throw LumaError.serverNotFound(id: serverID) }
        let updated = ServerCredentials(
            password: stored.password,
            customHeaders: headers,
            jellyfinAccessToken: stored.jellyfinAccessToken
        )
        try await credentialStore.store(updated, forKey: entryKey)
    }

    func updateServer(
        id: UUID, displayName: String, baseURL: String, username: String,
        password: String, customHeaders: [String: String]
    ) async throws {
        try await applyServerEdits(
            to: id, displayName: displayName, baseURL: baseURL, username: username,
            password: password, customHeaders: customHeaders
        )
    }

    func restorePassword(_ password: String, for server: ServerSnapshot) async throws {
        let identity = try await MainActor.run {
            guard state.activeServer == server else { throw CancellationError() }
            return try state.requestIdentity(for: server.id)
        }
        let saved = try await credentialStore.retrieve(ServerCredentials.self, forKey: ServerCredentials.keychainKey(for: server.id))
        try await ensureStillCurrent(identity)

        let headers = saved?.customHeaders ?? [:]
        try await testConnection(url: server.baseURL, username: server.username, password: password, customHeaders: headers)
        try await applyServerEdits(
            to: server.id, displayName: server.displayName, baseURL: server.baseURL, username: server.username,
            password: password, customHeaders: headers, expectedIdentity: identity
        )
    }

    /// Throws `CancellationError` when the task is cancelled or `identity` no longer
    /// describes the signed-in account.
    private func ensureStillCurrent(_ identity: ServerRequestIdentity) async throws {
        guard !Task.isCancelled else { throw CancellationError() }
        guard await MainActor.run(body: { state.requestIsCurrent(identity) }) else { throw CancellationError() }
    }

    /// Forgets the reusable client and cancels a build in progress, so the next request
    /// builds a client from the newest stored settings.
    private func discardCachedClient() {
        clientGeneration &+= 1
        clientInFlight?.cancel()
        clientInFlight = nil
        reusableClient = nil
        cachedClientServerID = nil
    }

    private func applyServerEdits(
        to id: UUID, displayName: String, baseURL: String, username: String,
        password: String, customHeaders: [String: String], expectedIdentity: ServerRequestIdentity? = nil
    ) async throws {
        if let expectedIdentity { try await ensureStillCurrent(expectedIdentity) }
        discardCachedClient()
        try ensureValidHeaders(customHeaders)

        let entryKey = ServerCredentials.keychainKey(for: id)
        let replacement = ServerCredentials(password: password, customHeaders: customHeaders)
        let previousCredentials = try await credentialStore.retrieve(ServerCredentials.self, forKey: entryKey)
        if let expectedIdentity { try await ensureStillCurrent(expectedIdentity) }

        // Keychain first — mirrors addServer rollback strategy.
        try await credentialStore.store(replacement, forKey: entryKey)

        do {
            try await MainActor.run { [modelContainer] in
                if let expectedIdentity {
                    guard !Task.isCancelled, state.requestIsCurrent(expectedIdentity) else { throw CancellationError() }
                }
                let context = ModelContext(modelContainer)
                let matches = try context.fetch(FetchDescriptor<ServerConfig>(predicate: #Predicate { $0.id == id }))
                guard let record = matches.first else { throw LumaError.serverNotFound(id: id) }
                record.displayName = displayName
                record.baseURL = baseURL
                record.username = username
                try context.save()
                let refreshed = ServerSnapshot(from: record)
                if let position = state.servers.firstIndex(where: { $0.id == id }) {
                    state.servers[position] = refreshed
                }
                if state.activeServer?.id == id { state.activeServer = refreshed }
                state.needsCredentialReentry = false
                if state.activeServer?.id == id { state.needsSubsonicVerification = false }
            }
            discardCachedClient()
            await MainActor.run {
                NotificationCenter.default.post(name: .lumaServerCredentialsChanged, object: nil)
            }
        } catch {
            do {
                let canRestorePrevious = await MainActor.run {
                    expectedIdentity.map { state.requestIsCurrent($0) } ?? true
                }
                if let previousCredentials, canRestorePrevious {
                    try await credentialStore.store(previousCredentials, forKey: entryKey)
                } else {
                    try await credentialStore.delete(forKey: entryKey)
                }
            } catch {
                Logger.keychain.error(
                    "Failed to restore credentials after server update failure for \(id, privacy: .public): \(error.logSummary, privacy: .public)"
                )
            }
            throw error
        }
    }

    func loadPersistedState() async {
        let restoredIDs: [UUID]?
        do {
            // Opening/migrating the SwiftData store can take hundreds of milliseconds on the
            // first fetch. Keep that work off the main actor so launch does not hang while the
            // root view is becoming interactive.
            let (records, serverIDs) = try await Task.detached(priority: .userInitiated) { [modelContainer] in
                let context = ModelContext(modelContainer)
                let stored = try context.fetch(FetchDescriptor<ServerConfig>())
                return (stored.map { (snapshot: ServerSnapshot(from: $0), isActive: $0.isActive) },
                        stored.map(\.id))
            }.value
            await MainActor.run {
                state.servers = records.map { $0.snapshot }
                state.activeServer = records.first(where: { $0.isActive })?.snapshot
            }
            await refreshCredentialAvailability()
            restoredIDs = serverIDs
        } catch {
            restoredIDs = nil
        }
        await MainActor.run(body: { state.isLoadingPersistedState = false })
        if let restoredIDs {
            await rewriteCredentialsForBackgroundAccess(of: restoredIDs)
        }
    }

    /// Checks Keychain for the active server password and updates `needsCredentialReentry`.
    func refreshCredentialAvailability() async {
        let activeID = await MainActor.run { state.activeServer?.id }
        guard let activeID else {
            await MainActor.run {
                guard state.activeServer == nil else { return }
                state.needsCredentialReentry = false
                state.needsSubsonicVerification = false
            }
            return
        }
        let key = ServerCredentials.keychainKey(for: activeID)
        do {
            let creds = try await credentialStore.retrieve(ServerCredentials.self, forKey: key)
            let missing = creds == nil || (
                creds?.password.isEmpty == true && creds?.jellyfinAccessToken?.isEmpty != false
            )
            await MainActor.run {
                guard state.activeServer?.id == activeID else { return }
                state.needsCredentialReentry = missing
                state.needsSubsonicVerification = creds?.password.isEmpty == true && creds?.jellyfinAccessToken?.isEmpty == false
            }
            if missing {
                Logger.server.error(
                    "Active server \(activeID, privacy: .public) has no Keychain password — needsCredentialReentry=true"
                )
            }
        } catch {
            await MainActor.run {
                guard state.activeServer?.id == activeID else { return }
                state.needsCredentialReentry = true
                state.needsSubsonicVerification = false
            }
            Logger.server.error("Credential availability check failed: \(error.logSummary, privacy: .public)")
        }
    }

    /// One-time rewrite of every saved credential with AfterFirstUnlock accessibility, so
    /// lock-screen playback transitions can read them. Credentials saved later already get
    /// that accessibility, so the pass is skipped once its flag is set.
    private func rewriteCredentialsForBackgroundAccess(of serverIDs: [UUID]) async {
        let defaults = UserDefaults.standard
        let migrationKey = "luma.keychain.afterFirstUnlockMigration.v1"
        guard !defaults.bool(forKey: migrationKey) else { return }
        for serverID in serverIDs {
            let entryKey = ServerCredentials.keychainKey(for: serverID)
            do {
                if let stored = try await credentialStore.retrieve(ServerCredentials.self, forKey: entryKey) {
                    try await credentialStore.store(stored, forKey: entryKey)
                    Logger.server.info("Keychain migration: credential migrated for server id=\(serverID, privacy: .public)")
                } else {
                    Logger.server.warning("Keychain migration: no credential found for server id=\(serverID, privacy: .public), skipping")
                }
            } catch {
                Logger.server.warning("Keychain migration: skipped server id=\(serverID, privacy: .public) — \(error.logSummary, privacy: .public)")
            }
        }
        defaults.set(true, forKey: migrationKey)
    }

    func testConnection() async throws {
        let trace = DiagnosticsCenter.shared.begin(.serverConnect)
        do {
            try await makeSwiftSonicClient().ping()
            trace.finish(.success)
        } catch {
            trace.finish(DiagnosticsResult.classify(error))
            throw error
        }
    }

    func testConnection(url: String, username: String, password: String, customHeaders: [String: String]) async throws {
        let address = url.trimmingCharacters(in: .whitespaces)
        guard let serverURL = URL(string: address), serverURL.scheme != nil, serverURL.host != nil else {
            throw ConnectionTestError.invalidURL
        }
        let probe = SwiftSonicClient(
            configuration: ServerConfiguration(serverURL: serverURL, username: username, password: password),
            transport: CustomHeadersTransport(headers: customHeaders),
            retryPolicy: .none, logSubsystem: "app.luma.server"
        )

        // Stage 1: is anything answering at that address?
        let connectTrace = DiagnosticsCenter.shared.begin(.serverConnect)
        do {
            try await probe.ping()
        } catch {
            throw failedConnectionStep(connectTrace, error: error)
        }
        connectTrace.finish(.success)

        // Stage 2: does it accept these credentials?
        let authTrace = DiagnosticsCenter.shared.begin(.authentication)
        do {
            _ = try await probe.getUser(username: username)
        } catch {
            throw failedConnectionStep(authTrace, error: error)
        }
        authTrace.finish(.success)
    }

    /// Closes a connection-test trace with the failure's classification and returns the
    /// `ConnectionTestError` the caller should throw.
    private func failedConnectionStep(_ trace: PerformanceTrace, error: any Error) -> ConnectionTestError {
        trace.finish(DiagnosticsResult.classify(error))
        return mapToConnectionTestError(error)
    }

    func makeSwiftSonicClient() async throws -> SwiftSonicClient {
        let (snapshot, identity) = try await MainActor.run {
            guard let snapshot = state.activeServer else { throw LumaError.serverNotConfigured }
            return (snapshot, try state.requestIdentity(for: snapshot.id))
        }
        if let reusableClient, cachedClientIdentity == identity { return reusableClient }
        if let clientInFlight, clientInFlightIdentity == identity {
            let generation = clientGeneration
            let client = try await clientInFlight.value
            try await ensureStillCurrent(identity)
            guard generation == clientGeneration else { throw CancellationError() }
            return client
        }
        clientGeneration &+= 1
        clientInFlight?.cancel()
        let generation = clientGeneration
        let task = Task { try await self.buildSwiftSonicClient(snapshot: snapshot) }
        clientInFlight = task
        clientInFlightIdentity = identity
        do {
            let client = try await task.value
            try await ensureStillCurrent(identity)
            guard generation == clientGeneration else { throw CancellationError() }
            clientInFlight = nil
            clientInFlightIdentity = nil
            reusableClient = client
            cachedClientServerID = identity.serverID
            cachedClientIdentity = identity
            return client
        } catch {
            if generation == clientGeneration {
                clientInFlight = nil
                clientInFlightIdentity = nil
            }
            throw error
        }
    }

    func makeLyricsGenerationClient() async throws -> SwiftSonicClient {
        guard let snapshot = await MainActor.run(body: { state.activeServer }),
              let url = URL(string: snapshot.baseURL) else { throw LumaError.serverNotConfigured }
        let credentials = try await activeCredentials()
        guard !credentials.password.isEmpty else { throw LumaError.credentialsMissing }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 120
        configuration.httpMaximumConnectionsPerHost = 1
        let lyricsTransport = CustomHeadersTransport(
            base: URLSessionTransport(configuration: configuration), headers: credentials.customHeaders
        )
        let lyricsConfiguration = ServerConfiguration(
            serverURL: url,
            auth: .tokenAuth(username: snapshot.username, password: credentials.password, reusesSalt: false),
            clientName: "Luma", requestTimeout: 90, resourceTimeout: 120
        )
        return SwiftSonicClient(configuration: lyricsConfiguration, transport: lyricsTransport, retryPolicy: .none)
    }

    /// Warms Keychain + client construction so the first Home `getAlbumList2` isn't blocked on it.
    func preWarmClient() async {
        do {
            _ = try await makeSwiftSonicClient()
            Logger.server.debug("preWarmClient: ready")
        } catch {
            Logger.server.debug("preWarmClient: skipped — \(error.logSummary, privacy: .public)")
        }
    }

    private func buildSwiftSonicClient(snapshot: ServerSnapshot) async throws -> SwiftSonicClient {
        let creds = try await credentialStore.retrieve(ServerCredentials.self, forKey: ServerCredentials.keychainKey(for: snapshot.id))
        guard let creds,
              !creds.password.isEmpty || creds.jellyfinAccessToken?.isEmpty == false else {
            await MainActor.run { state.needsCredentialReentry = true }
            Logger.server.error(
                "makeSwiftSonicClient: Keychain password missing for \(snapshot.id, privacy: .public) → credentialsMissing"
            )
            throw LumaError.credentialsMissing
        }

        guard let url = URL(string: snapshot.baseURL) else { throw LumaError.invalidServerURL(snapshot.baseURL) }

        if creds.password.isEmpty, let token = creds.jellyfinAccessToken, !token.isEmpty {
            let client = try await jellyfinClient(url: url, token: token, headers: creds.customHeaders)
            let user = try await client.currentUser()
            return JellyfinMusicTransport(client: client, user: user).makeMusicClient(serverURL: url)
        }
        let headerTransport = CustomHeadersTransport(headers: creds.customHeaders)
        // No retries: a hung Subsonic response already costs the full request timeout;
        // retrying timeouts turns a ~15s cold-start stall into ~45s+.
        let auth: AuthMethod
        if !creds.password.isEmpty {
            auth = .tokenAuth(username: snapshot.username, password: creds.password, reusesSalt: false)

        } else {
            throw LumaError.credentialsMissing
        }
        let subsonicConfiguration = ServerConfiguration(
            serverURL: url,
            auth: auth,
            clientName: "Luma",
            requestTimeout: 15,
            resourceTimeout: 20
        )
        return SwiftSonicClient(
            configuration: subsonicConfiguration, transport: headerTransport,
            retryPolicy: .none, logSubsystem: "app.luma.server"
        )
    }

    private func jellyfinClient(url: URL, token: String, headers: [String: String]) async throws -> JellyfinClient {
        let identity = await MainActor.run { JellyfinDeviceIdentity.current() }
        return try JellyfinClient(serverBaseURL: url, accessToken: token, customHeaders: headers,
                              deviceID: identity.id, deviceName: identity.name,
                              clientName: identity.clientName, clientVersion: identity.clientVersion,
                              session: jellyfinSession)
    }

    func activeCredentials() async throws -> ServerCredentials {
        guard let active = await MainActor.run(body: { state.activeServer }) else {
            throw LumaError.serverNotConfigured
        }
        let stored = try await credentialStore.retrieve(ServerCredentials.self, forKey: ServerCredentials.keychainKey(for: active.id))
        if let stored, !stored.password.isEmpty || stored.jellyfinAccessToken?.isEmpty == false {
            return stored
        }
        await MainActor.run { state.needsCredentialReentry = true }
        throw LumaError.credentialsMissing
    }

    // MARK: - Private

    /// Turns a failed ping or `getUser` into the error the sign-in and edit screens present.
    /// The raw failure is logged first, so diagnostics keep the details the mapping drops.
    func mapToConnectionTestError(_ failure: any Error) -> ConnectionTestError {
        if let sonic = failure as? SwiftSonicError {
            let summary = connectionFailureSummary(sonic)
            Logger.server.error("Connection test failed — \(summary, privacy: .public)")
            return connectionTestError(for: sonic)
        }
        let bridged = failure as NSError
        let summary = "non-SwiftSonic error: domain=\(bridged.domain) code=\(bridged.code)"
        Logger.server.error("Connection test failed — \(summary, privacy: .public)")
        return .unknown(domain: bridged.domain, code: bridged.code)
    }

    /// Credential-free description of a SwiftSonic failure, for the log line above.
    private func connectionFailureSummary(_ sonic: SwiftSonicError) -> String {
        switch sonic {
        case .network(let urlFailure):
            return "URLError code=\(urlFailure.code.rawValue)"
        case .httpError(let status, let endpoint, let host):
            return "HTTP \(status) endpoint=\(endpoint) host=\(host ?? "nil")"
        case .api(let apiFailure):
            return "Subsonic API error code=\(apiFailure.code.rawValue) endpoint=\(apiFailure.endpoint)"
        case .decoding(_, let payload):
            return "decoding error, rawData.count=\(payload.count)"
        case .rateLimited(let retryAfter, let endpoint, let host):
            let delay = retryAfter.map { "\($0)" } ?? "nil"
            return "rate limited endpoint=\(endpoint) host=\(host ?? "nil") retryAfterSecs=\(delay)"
        case .invalidConfiguration(let reason):
            return "invalidConfiguration: \(reason)"
        case .insecureRedirect(let origin, let destination):
            return "insecureRedirect from=\(origin.host ?? "nil") to=\(destination.host ?? "nil")"
        }
    }

    private func connectionTestError(for sonic: SwiftSonicError) -> ConnectionTestError {
        switch sonic {
        // DNS and certificate problems are checked before the raw URLError code.
        case .network where sonic.isDNSFailure: return .dnsFailure
        case .network where sonic.isCertificateError: return .certificate
        case .network(let urlFailure) where urlFailure.code == .appTransportSecurityRequiresSecureConnection: return .atsBlocked
        case .network(let urlFailure) where urlFailure.code == .timedOut: return .timeout
        case .network: return .cannotConnect
        case .httpError(let status, _, _) where status == 401 || status == 403: return .unauthorized
        case .httpError(let status, _, _): return .httpError(statusCode: status)
        case .api where sonic.isAuthenticationFailure: return .unauthorized
        case .api(let apiFailure): return .subsonicError(code: apiFailure.code, message: apiFailure.message)
        case .decoding: return .notSubsonicServer
        case .rateLimited: return .httpError(statusCode: 429)
        case .invalidConfiguration: return .invalidConfiguration
        case .insecureRedirect: return .insecureRedirect
        }
    }

    /// Rejects header names outside the RFC 7230 token grammar and values that could split
    /// a header line, reporting the first offending entry.
    private func ensureValidHeaders(_ headers: [String: String]) throws {
        for (name, value) in headers {
            if !HeaderValidator.isValidName(name) { throw LumaError.invalidHeaderName(key: name) }
            if !HeaderValidator.isValidValue(value) { throw LumaError.invalidHeaderValue(key: name) }
        }
    }
}

/// Remembers which identifier a removed account had. Stores a digest of the
/// address and user name, not the values themselves.
nonisolated enum AccountIdentifierMemory {
    private static let key = "luma.removedAccountIdentifiers"

    private static func digest(baseURL: String, username: String) -> String {
        SHA256.hash(data: Data((baseURL + "\u{0}" + username).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func id(baseURL: String, username: String, defaults: UserDefaults = .standard) -> UUID? {
        let stored = defaults.dictionary(forKey: key) as? [String: String]
        return stored?[digest(baseURL: baseURL, username: username)].flatMap(UUID.init(uuidString:))
    }

    static func remember(_ id: UUID, baseURL: String, username: String, defaults: UserDefaults = .standard) {
        var stored = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        stored[digest(baseURL: baseURL, username: username)] = id.uuidString
        defaults.set(stored, forKey: key)
    }
}
