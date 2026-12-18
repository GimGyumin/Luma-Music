// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation

/// The name the app shows for itself. The Home Screen label comes from
/// `CFBundleDisplayName` (build setting and `InfoPlist.strings`); Settings reads it
/// from the bundle so the two never disagree, falling back to this constant.
nonisolated enum LumaAppIdentity {
    /// Beta builds carry the channel in their name, on the Home Screen and in Settings.
    static let displayName = "Luma (Beta)"

    static var bundleDisplayName: String {
        (Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? displayName
    }
}
