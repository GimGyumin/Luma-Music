// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// Structured MusicBrainz fields for the artist info page (origin / birthday).

/// Description lookups for one kind (song/album, artist, label): found text is kept for a day,
/// a miss for a short time so a temporary network failure is retried soon.
nonisolated struct DescriptionLookupCache {
    static let hitLifetime: TimeInterval = 24 * 60 * 60
    static let missLifetime: TimeInterval = 15 * 60

    private var hits = ExpiringBoundedCache<String, String>(
        countLimit: 256, costLimit: 4 * 1024 * 1024, lifetime: hitLifetime
    )
    private var misses = ExpiringBoundedCache<String, Bool>(
        countLimit: 512, costLimit: 512, lifetime: missLifetime
    )

    /// `.some(text)` for a hit, `.some(nil)` for a remembered miss, `nil` when unknown.
    mutating func cached(_ key: String) -> String?? {
        if let text = hits.value(forKey: key) { return .some(text) }
        if misses.value(forKey: key) != nil { return .some(nil) }
        return nil
    }

    mutating func store(_ text: String?, forKey key: String) {
        guard let text else { storeMiss(key); return }
        misses.removeValue(forKey: key)
        hits.insert(text, forKey: key, cost: max(1, text.utf8.count))
    }

    mutating func storeMiss(_ key: String) {
        hits.removeValue(forKey: key)
        misses.insert(true, forKey: key, cost: 1)
    }

    mutating func remove(_ key: String) {
        hits.removeValue(forKey: key)
        misses.removeValue(forKey: key)
    }
}
