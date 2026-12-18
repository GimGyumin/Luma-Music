// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import ImageIO
import SwiftSonic
import OSLog
import UIKit

/// UI-observable progress for the full-library album cover download.

/// Persists the `albumId → coverArtId` snapshot and the finished-full-pass flag as JSON in
/// Caches. Reference type so it can be held via `let` while its contents mutate.
final class AlbumCoverSnapshotStore {
    private static let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("app.luma", isDirectory: true)
    private static let fileURL = directory.appendingPathComponent("album-covers-snapshot.json")
    // Old passes could succeed with missing palettes. Revisit their cached files
    // once after upgrading; existing hero files do not need to be downloaded again.
    private static let finishedKey = "luma.albumCovers.finishedFullPass.trackArtwork.v3"
    private var cachedSnapshot: [String: String]?
    private var didLoadSnapshot = false

    var finishedFullPass: Bool {
        get { UserDefaults.standard.bool(forKey: Self.finishedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.finishedKey) }
    }

    var snapshot: [String: String]? {
        get {
            if didLoadSnapshot { return cachedSnapshot }
            didLoadSnapshot = true
            guard let data = try? Data(contentsOf: Self.fileURL) else { return nil }
            cachedSnapshot = try? JSONDecoder().decode([String: String].self, from: data)
            return cachedSnapshot
        }
        set {
            didLoadSnapshot = true
            cachedSnapshot = newValue
            do {
                try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
                if let newValue {
                    try JSONEncoder().encode(newValue).write(to: Self.fileURL, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: Self.fileURL)
                }
            } catch {
                Logger.artworkCache.warning("[COVER-PRELOAD] snapshot write failed: \(error.logSummary, privacy: .public)")
            }
        }
    }

    func clear() {
        didLoadSnapshot = true
        cachedSnapshot = nil
        try? FileManager.default.removeItem(at: Self.fileURL)
        UserDefaults.standard.removeObject(forKey: Self.finishedKey)
    }
}
