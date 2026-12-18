// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// The old boolean only stored a value when the user actually toggled it; the old
/// default was never written. That lets a fresh install default to OFF while an
/// explicit legacy choice is preserved.
nonisolated enum ImmersiveArtworkSettings {
    static let forceKey = "luma.visuals.forceImmersiveAlbums.v1"
    static let legacyKey = "luma.visuals.immersiveAlbums"

    static func isForced(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: forceKey)
    }

    static func migrateIfNeeded(defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: forceKey) == nil else { return }
        if let explicit = defaults.object(forKey: legacyKey) as? Bool {
            defaults.set(explicit, forKey: forceKey)
        } else {
            defaults.set(false, forKey: forceKey)
        }
    }
}
