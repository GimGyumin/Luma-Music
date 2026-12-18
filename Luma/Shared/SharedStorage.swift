// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

nonisolated enum SharedStorage {
    /// The App Group this process is actually entitled to.
    ///
    /// The app and widget Info.plists carry the build-time ID (same build setting as the
    /// entitlements). A sideloaded IPA is re-signed on install, and the re-signer may
    /// rename the group (AltStore/SideStore append the team ID, e.g.
    /// `group.com.kyumin.Luma.ABCDE12345`) without touching our Info.plist key. With the
    /// stale ID `containerURL` is nil, both processes silently fall back to their *own*
    /// `.standard` defaults, and the widget never sees what the app writes. So the
    /// configured ID is only the first candidate; the first one iOS grants a container
    /// for wins. App and widget run the same deterministic search over the same
    /// provisioned groups, so they always agree.
    static let appGroupID: String = {
        let configured: String = {
            guard let identifier = Bundle.main.object(forInfoDictionaryKey: "LumaAppGroupIdentifier") as? String,
                  identifier.hasPrefix("group.") else {
                return "group.com.kyumin.Luma"
            }
            return identifier
        }()
        let provisioned = provisionedAppGroups()
        // AltStore/SideStore also record the groups they registered under this key.
        let altGroups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        let candidates = [configured]
            + provisioned.filter { $0.hasPrefix(configured) }
            + altGroups
            + provisioned.filter { $0.localizedCaseInsensitiveContains("luma") }
            + provisioned
        var seen = Set<String>()
        for identifier in candidates where identifier.hasPrefix("group.") && seen.insert(identifier).inserted {
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) != nil {
                if identifier != configured {
                    Logger(subsystem: "app.luma.shared", category: "SharedStorage").notice(
                        "[SHARED-STORAGE] re-signed install: using App Group \(identifier, privacy: .public) instead of \(configured, privacy: .public)"
                    )
                }
                return identifier
            }
        }
        return configured
    }()

    /// App Groups granted by the provisioning profile embedded in this bundle (each
    /// .appex has its own). Development and sideloaded installs have one; App Store
    /// installs do not, and there the configured ID is already correct.
    private static func provisionedAppGroups() -> [String] {
        // The profile is a CMS envelope around an XML plist; read just the plist.
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil
              ) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return []
        }
        return groups.filter { !$0.contains("*") }
    }

    /// Local logger — this file is shared with the widget target (no Luma Logger helpers).
    private static let log = Logger(subsystem: "app.luma.shared", category: "SharedStorage")

    /// Serial queue for all App Group UserDefaults I/O. Opening / writing the suite on the
    /// main thread can stall while cfprefsd logs the benign `kCFPreferencesAnyUser` warning.
    private static let ioQueueKey = DispatchSpecificKey<UInt8>()
    private static let ioQueue: DispatchQueue = {
        let queue = DispatchQueue(label: "app.luma.shared-storage", qos: .utility)
        queue.setSpecific(key: ioQueueKey, value: 1)
        return queue
    }()

    /// Lazily open the App Group suite off the hot path.
    // Swift initializes this once. UserDefaults synchronizes access across threads.
    nonisolated(unsafe) private static let sharedSuite: UserDefaults? = {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            log.error(
                "App Group \(appGroupID, privacy: .public) container unavailable — widgets will not sync. Enable App Groups on the App ID and refresh provisioning."
            )
            return nil
        }
        try? FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        guard let suite = UserDefaults(suiteName: appGroupID) else {
            log.error(
                "App Group UserDefaults suite \(appGroupID, privacy: .public) failed to open — falling back to standard defaults."
            )
            return nil
        }
        // One-shot cfprefsd "kCFPreferencesAnyUser" warnings when first touching the suite are
        // expected on Simulator; the suite still works when the container URL exists.
        log.notice("[SHARED-STORAGE] container_available=true suite_available=true")
        return suite
    }()

    /// UserDefaults shared between app and widget extension when App Group is provisioned.
    /// Prefer `write` / `read` so access stays off the main thread.
    static var defaults: UserDefaults {
        sharedSuite ?? .standard
    }

    /// First cfprefsd touch can be slow. Warm the suite on the utility queue so a
    /// launch/foreground read never pays that cost on the main actor.
    nonisolated static func warm() {
        ioQueue.async { _ = sharedSuite }
    }

    /// Write App Group prefs and wait until the utility-queue write has completed.
    /// Use before `WidgetCenter.reloadTimelines`; otherwise the widget can read the
    /// previous snapshot while the async write is still in flight.
    static func writeAndWait(_ body: (UserDefaults) -> Void) {
        if DispatchQueue.getSpecific(key: ioQueueKey) != nil {
            body(defaults)
            return
        }
        ioQueue.sync {
            body(defaults)
        }
    }

    /// Read App Group prefs from the utility queue (safe from main when a sync result is needed).
    static func read<T>(_ body: (UserDefaults) -> T) -> T {
        if DispatchQueue.getSpecific(key: ioQueueKey) != nil {
            return body(defaults)
        }
        return ioQueue.sync {
            body(defaults)
        }
    }

    /// File container shared between app and widget extension.
    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    /// Subdirectory for cover art cache inside the App Group container.
    static var coverArtCacheDirectory: URL? {
        containerURL?.appendingPathComponent("CoverArt", isDirectory: true)
    }

    static func ensureDirectoriesExist() throws {
        guard let coverDir = coverArtCacheDirectory else { return }
        try FileManager.default.createDirectory(at: coverDir, withIntermediateDirectories: true)
    }
}

nonisolated enum SharedStorageKey: String {
    case recentlyPlayedItems
    case pinnedItems
    case dominantColors
    case nowPlayingState
    case personalMixes
}

/// Stable cross-process DTO for a recently played track.
/// Never rename fields — UserDefaults persists JSON between app and widget processes.
nonisolated struct SharedTrackInfo: Codable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    let albumID: String?
    /// Filename relative to SharedStorage.coverArtCacheDirectory, nil if not cached yet.
    let coverArtFilename: String?
    /// Account that produced this item. Optional for rows written by older builds.
    let serverID: String?
    /// Raw server cover-art id. Optional for backwards compatibility with older shared rows.
    let coverArtId: String?
}

/// Stable cross-process DTO for a personalized mix card.
/// Never rename fields — UserDefaults persists JSON between app and widget processes.
nonisolated struct SharedMixInfo: Codable, Hashable, Sendable, Identifiable {
    let kind: String
    let trackCount: Int
    var id: String { kind }
}

/// Stable cross-process DTO for a pinned item.
/// Never rename fields — UserDefaults persists JSON between app and widget processes.
nonisolated struct SharedPinnedItem: Codable, Hashable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable {
        case album, playlist, song, artist
    }

    let id: String
    let kind: Kind
    let title: String
    /// Artist for album, track count for playlist.
    let subtitle: String?
    /// Filename relative to SharedStorage.coverArtCacheDirectory, nil if not cached yet.
    let coverArtFilename: String?
}
