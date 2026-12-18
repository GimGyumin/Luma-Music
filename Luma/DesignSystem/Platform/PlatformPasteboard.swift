// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if canImport(UIKit)
import UIKit
#endif

/// Writes text to the system clipboard, so views don't reach for UIKit directly.
nonisolated enum PlatformPasteboard {
    /// Replaces the general pasteboard's contents with `string`.
    ///
    /// Main-actor bound because UIKit's pasteboard is a UI object; every caller is a view.
    @MainActor
    static func copy(_ string: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = string
        #endif
    }
}
