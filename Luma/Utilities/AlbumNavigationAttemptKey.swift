// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

private struct AlbumNavigationAttemptKey: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    /// Per-push identifier used only by diagnostics. Empty for standard pushes.
    var albumNavigationAttempt: String {
        get { self[AlbumNavigationAttemptKey.self] }
        set { self[AlbumNavigationAttemptKey.self] = newValue }
    }
}