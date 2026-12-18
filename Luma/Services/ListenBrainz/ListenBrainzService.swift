// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// Holds everything Luma keeps about the user's ListenBrainz setup.
///
/// Two independent features live here: recommendations, which only need a public username, and
/// scrobbling, which authenticates with a user token. Listens that fail to send for a reason that
/// may clear up later wait in an offline backlog saved as JSON, and are retried in import batches.
actor ListenBrainzService {
    // MARK: - Persisted keys (existing installs read these; the values must never change)

    /// Recommendations username. The shared KeychainService group ("app.luma.server-credentials")
    /// also holds server credentials, so this name is picked to stay clear of those entries.
    private static let recommendationUsernameKey = "listenbrainz-username"
    private static let recommendationToggleKey = "app.luma.listenbrainz.isEnabled"
    private static let userTokenKey = "app.luma.listenbrainz.token"
    private static let scrobblerAccountKey = "app.luma.listenbrainz.username"
    private static let scrobblingToggleKey = "app.luma.listenbrainz.scrobbling.isEnabled"
    private static let serverAddressKey = "app.luma.listenbrainz.scrobbling.serverRootURL"
    static let defaultScrobblingServerURL: String = "https://api.listenbrainz.org"

    private static let log = Logger.listenBrainz

    private let api: ListenBrainzClient
    private let secrets: any KeychainServiceProtocol
    private let defaults: UserDefaults

    // MARK: - Recommendations

    private var recommendationsOn: Bool
    private var recommendationUsername: String?
    private var recommendationStatus: ValidationStatus = .unknown

    // MARK: - Scrobbling

    private var scrobblingOn = false
    private var scrobblerName: String?
    private var scrobblerStatus: ValidationStatus = .unknown
    /// Mirrors whether the Keychain holds a token, so a track change does not cost a Keychain read
    /// when scrobbling was never set up. Refreshed on launch and whenever the token is saved or removed.
    private var tokenOnFile = false

    // MARK: - Offline backlog

    private let backlogFile: URL
    private var backlog: [PendingListen] = []
    /// Set before the first suspension of `flushOfflineQueue()` and cleared by its `defer`,
    /// so a second caller arriving mid-flush cannot post the same listens again.
    private var flushRunning = false

    /// How many listens are still waiting to be sent. Read by diagnostics and tests.
    var pendingListenCount: Int { backlog.count }

    init(client: ListenBrainzClient, keychain: any KeychainServiceProtocol, userDefaults: UserDefaults = .standard, queueFileURL: URL? = nil) {
        api = client
        secrets = keychain
        defaults = userDefaults
        recommendationsOn = userDefaults.bool(forKey: Self.recommendationToggleKey)
        backlogFile = queueFileURL ?? Self.standardBacklogLocation()
    }

    /// `Application Support/app.luma/listenbrainz-queue.json`, with the folder created on demand.
    /// When the file system refuses, a file in the temporary directory is used instead.
    private static func standardBacklogLocation() -> URL {
        let files = FileManager.default
        do {
            let supportRoot = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let lumaFolder = supportRoot.appendingPathComponent("app.luma", isDirectory: true)
            try files.createDirectory(at: lumaFolder, withIntermediateDirectories: true)
            return lumaFolder.appendingPathComponent("listenbrainz-queue.json")
        } catch {
            Self.log.error("Failed to resolve Application Support path: \(error.logSummary, privacy: .public)")
            let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            return scratch.appendingPathComponent("app.luma.listenbrainz-queue.json")
        }
    }

    /// Restores recommendations and scrobbling settings, reads back the saved backlog and tries to
    /// send it straight away. AppContainer calls this once, right after creating the service.
    func loadPersistedState() async {
        await restoreRecommendationSettings()
        await restoreScrobblingSettings()
        readBacklogFromDisk()
        await flushOfflineQueue()
    }

    private func restoreRecommendationSettings() async {
        let savedName = try? await secrets.retrieve(String.self, forKey: Self.recommendationUsernameKey)
        recommendationUsername = savedName
        Self.log.debug("State loaded — isEnabled=\(self.recommendationsOn, privacy: .public) hasUsername=\(self.recommendationUsername != nil, privacy: .public)")
        guard savedName != nil else { return }
        try? await revalidate()
    }

    private func restoreScrobblingSettings() async {
        scrobblingOn = defaults.bool(forKey: Self.scrobblingToggleKey)
        scrobblerName = try? await secrets.retrieve(String.self, forKey: Self.scrobblerAccountKey)
        if scrobblerName != nil {
            scrobblerStatus = .valid
        }
        let token = await savedToken()
        tokenOnFile = token != nil
        Self.log.debug("Scrobbling state loaded — enabled=\(self.scrobblingOn, privacy: .public) hasToken=\(self.tokenOnFile, privacy: .public)")
    }

    // MARK: - Recommendations public interface

    func currentSnapshot() -> ListenBrainzSnapshot {
        ListenBrainzSnapshot(
            isEnabled: recommendationsOn,
            username: recommendationUsername,
            validationStatus: recommendationStatus
        )
    }

    /// Checks `username` with ListenBrainz; once it is accepted, saves it and turns recommendations on.
    func enable(username: String) async throws {
        try await checkRecommendationUsername(username)
        recommendationUsername = username
        try await secrets.store(username, forKey: Self.recommendationUsernameKey)
        setRecommendationsOn(true)
        recommendationStatus = .valid
        Self.log.info("ListenBrainz enabled")
    }

    /// Turns recommendations off. The username stays in the Keychain on purpose, so switching
    /// back on later does not ask for it again.
    func disable() async {
        setRecommendationsOn(false)
        Self.log.info("ListenBrainz disabled")
    }

    /// Checks the saved username again. Does nothing when no username has been saved.
    func revalidate() async throws {
        guard let savedName = recommendationUsername else {
            Self.log.debug("revalidate: no username stored, skipping")
            return
        }
        try await checkRecommendationUsername(savedName)
        recommendationStatus = .valid
        Self.log.info("revalidate succeeded")
    }

    /// Forgets the recommendations username, switches the feature off and resets its status.
    func clearCredentials() async {
        recommendationUsername = nil
        recommendationStatus = .unknown
        setRecommendationsOn(false)
        try? await secrets.delete(forKey: Self.recommendationUsernameKey)
        Self.log.info("ListenBrainz credentials cleared")
    }

    /// Puts the recommendation status in `.validating`, asks the server about `name`, and on
    /// failure records the error's description as the reason before rethrowing it.
    private func checkRecommendationUsername(_ name: String) async throws {
        recommendationStatus = .validating
        do {
            _ = try await api.validateUsername(name)
        } catch {
            recommendationStatus = .invalid(reason: error.localizedDescription)
            throw error
        }
    }

    private func setRecommendationsOn(_ on: Bool) {
        recommendationsOn = on
        defaults.set(on, forKey: Self.recommendationToggleKey)
    }

    // MARK: - Scrobbling public interface

    func scrobblingSnapshot() -> ScrobblingSnapshot {
        ScrobblingSnapshot(
            isEnabled: scrobblingOn,
            username: scrobblerName,
            serverRootURL: savedServerAddress,
            validationStatus: scrobblerStatus
        )
    }

    /// Asks the server at `rootURL` whether `token` is accepted. When it is, the token, the reported
    /// account name and the server address are saved and scrobbling is switched on.
    /// A token the server turns down ends in `ListenBrainzError.unauthorized`.
    /// The token never appears in a log line or an error message.
    func validateAndSaveScrobblingToken(_ token: String, rootURL: URL) async throws {
        scrobblerStatus = .validating
        let verdict: ListenBrainzValidation
        do {
            verdict = try await api.validateToken(token, rootURL: rootURL)
        } catch {
            scrobblerStatus = .invalid(reason: error.localizedDescription)
            throw error
        }
        if !verdict.isValid {
            scrobblerStatus = .invalid(reason: "Token is not valid for this server.")
            throw ListenBrainzError.unauthorized
        }

        try await secrets.store(token, forKey: Self.userTokenKey)
        tokenOnFile = true
        if let accountName = verdict.username {
            try await secrets.store(accountName, forKey: Self.scrobblerAccountKey)
            scrobblerName = accountName
        }
        defaults.set(Self.normalizeServerURL(rootURL.absoluteString), forKey: Self.serverAddressKey)
        setScrobblingOn(true)
        scrobblerStatus = .valid
        Self.log.info("Scrobbling token validated and saved")
    }

    /// Switches scrobbling back on without asking the server again.
    /// Does nothing unless an account name was saved by an earlier successful token check.
    func enableScrobbling() async {
        if scrobblerName == nil { return }
        setScrobblingOn(true)
        Self.log.info("Scrobbling re-enabled")
    }

    /// Switches scrobbling off but keeps the token, so it can be switched on again in one tap.
    func disableScrobbling() async {
        setScrobblingOn(false)
        Self.log.info("Scrobbling disabled")
    }

    /// Removes the token, the account name, the scrobbling settings and the offline backlog.
    /// The backlog is tied to the account being removed and must not reach whichever account
    /// is set up next.
    func clearScrobblingToken() async {
        scrobblerName = nil
        scrobblerStatus = .unknown
        tokenOnFile = false
        discardBacklog()
        setScrobblingOn(false)
        try? await secrets.delete(forKey: Self.userTokenKey)
        try? await secrets.delete(forKey: Self.scrobblerAccountKey)
        Self.log.info("Scrobbling credentials cleared")
    }

    private func setScrobblingOn(_ on: Bool) {
        scrobblingOn = on
        defaults.set(on, forKey: Self.scrobblingToggleKey)
    }

    /// The saved server root, or the public ListenBrainz API when none has been saved.
    private var savedServerAddress: String {
        defaults.string(forKey: Self.serverAddressKey) ?? Self.defaultScrobblingServerURL
    }

    private func savedToken() async -> String? {
        try? await secrets.retrieve(String.self, forKey: Self.userTokenKey)
    }

    /// Token and server root to submit with. `nil` when scrobbling is off, no token is on file,
    /// the Keychain read fails or the saved server address does not parse as a URL.
    private func submissionTarget() async -> (token: String, root: URL)? {
        guard scrobblingOn, tokenOnFile else { return nil }
        guard let token = await savedToken() else { return nil }
        guard let root = URL(string: savedServerAddress) else { return nil }
        return (token: token, root: root)
    }

    // MARK: - Scrobbling notifications (called by PlayerService)

    /// Sends a playing_now notification for `song`, unless scrobbling is off or has no token.
    /// The caller is responsible for the 3-second delay and for checking the song is still playing.
    /// A failed playing_now is only logged, never queued: it would be out of date by the next flush.
    func notifyTrackStarted(song: DisplayableSong) async {
        guard let target = await submissionTarget() else { return }
        let track = LBTrackMetadata(from: song)
        do {
            try await api.submitPlayingNow(track: track, rootURL: target.root, token: target.token)
            Self.log.debug("playing_now submitted")
        } catch {
            Self.log.debug("playing_now failed: \(error.logSummary, privacy: .public)")
        }
    }

    /// Sends one finished listen. If that works, the backlog gets a chance to go out too.
    /// A failure that may clear up is kept in the backlog; an auth or other 4xx failure drops it.
    func notifyScrobbleThreshold(song: DisplayableSong, startDate: Date) async {
        guard let target = await submissionTarget() else { return }
        let timestamp = Int(startDate.timeIntervalSince1970)
        let track = LBTrackMetadata(from: song)
        do {
            try await api.submitListen(track: track, listenedAt: timestamp, rootURL: target.root, token: target.token)
            Self.log.debug("single listen submitted")
            await flushOfflineQueue()
        } catch {
            keepIfRetryable(track, listenedAt: timestamp, after: error)
        }
    }

    /// Errors that are not a `ListenBrainzError` count as retryable.
    private func keepIfRetryable(_ track: LBTrackMetadata, listenedAt timestamp: Int, after failure: any Error) {
        let retryable = (failure as? ListenBrainzError).map { $0.isTransient } ?? true
        guard retryable else {
            Self.log.debug("single listen dropped (permanent error)")
            return
        }
        let pending = PendingListen(
            listenedAt: timestamp,
            trackName: track.trackName,
            artistName: track.artistName,
            releaseName: track.releaseName,
            durationMs: track.durationMs
        )
        addToBacklog(pending)
        Self.log.debug("single listen queued after transient error")
    }

    // MARK: - Offline queue — flush

    /// Below the ListenBrainz limit of 1,000 listens per import request.
    nonisolated static let maximumImportBatch = 500

    /// Sends the backlog as "import" requests of at most `maximumImportBatch` listens each,
    /// oldest listens first.
    /// Called on reconnect (LumaApp .task), at launch (`loadPersistedState()`) and after every
    /// live single listen that went through, since that proves the network is back.
    ///
    /// `flushRunning` is raised before anything suspends, so overlapping callers return early
    /// instead of building and posting the same batch twice. Only listens that a 200 answer
    /// confirmed are removed; anything queued while a request was in flight stays.
    func flushOfflineQueue() async {
        guard !backlog.isEmpty, scrobblingOn, tokenOnFile, !flushRunning else { return }
        flushRunning = true
        defer { flushRunning = false }

        guard let target = await submissionTarget() else { return }

        // An import over 1,000 listens is refused as a whole, so a backlog that grew past that
        // while offline would never go out and would be posted again on every flush.
        // Slices of `maximumImportBatch` are sent instead, oldest first, stopping at the first failure.
        var sentSoFar = 0
        while shouldKeepFlushing {
            let slice = Array(backlog.prefix(Self.maximumImportBatch))
            let payload: [(listenedAt: Int, track: LBTrackMetadata)] = slice.map { entry in
                let track = LBTrackMetadata(
                    trackName: entry.trackName,
                    artistName: entry.artistName,
                    releaseName: entry.releaseName,
                    durationMs: entry.durationMs
                )
                return (listenedAt: entry.listenedAt, track: track)
            }
            do {
                try await api.submitImport(listens: payload, rootURL: target.root, token: target.token)
            } catch {
                Self.log.debug("Offline queue flush failed, will retry: \(error.logSummary, privacy: .public)")
                break
            }
            // clearScrobblingToken() may have emptied the backlog during the request;
            // dropFirst then just yields an empty array.
            backlog = Array(backlog.dropFirst(slice.count))
            writeBacklogToDisk()
            sentSoFar += slice.count
        }
        if sentSoFar > 0 {
            Self.log.info("Offline queue flushed: \(sentSoFar, privacy: .public) listens")
        }
    }

    /// Re-checked before each slice, since settings can change while a request is in flight.
    private var shouldKeepFlushing: Bool {
        !backlog.isEmpty && scrobblingOn && tokenOnFile && !Task.isCancelled
    }

    // MARK: - Offline queue — persistence helpers

    private func readBacklogFromDisk() {
        guard FileManager.default.fileExists(atPath: backlogFile.path) else { return }
        do {
            backlog = try JSONDecoder().decode([PendingListen].self, from: Data(contentsOf: backlogFile))
            Self.log.debug("Loaded \(self.backlog.count, privacy: .public) pending listens from queue")
        } catch {
            Self.log.error("Pending listens queue is corrupt, starting empty: \(error.logSummary, privacy: .public)")
            backlog = []
        }
    }

    private func writeBacklogToDisk() {
        let folder = backlogFile.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try JSONEncoder().encode(backlog).write(to: backlogFile, options: .atomic)
        } catch {
            Self.log.error("Failed to save pending listens queue: \(error.logSummary, privacy: .public)")
        }
    }

    private func discardBacklog() {
        backlog.removeAll()
        try? FileManager.default.removeItem(at: backlogFile)
    }

    private func addToBacklog(_ listen: PendingListen) {
        backlog.append(listen)
        writeBacklogToDisk()
        Self.log.debug("Enqueued pending listen; queue size=\(self.backlog.count, privacy: .public)")
    }

    // MARK: - Helpers

    /// Removes surrounding whitespace and every trailing slash, so paths can be appended cleanly.
    nonisolated static func normalizeServerURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let lastKept = trimmed.lastIndex(where: { $0 != "/" }) else { return "" }
        return String(trimmed[...lastKept])
    }
}
