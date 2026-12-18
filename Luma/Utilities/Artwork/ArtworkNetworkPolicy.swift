// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Artwork can use saved bytes on any connection; new bytes must not use cellular.
/// URLSession also enforces this if the route changes after the path check.
nonisolated enum ArtworkNetworkPolicy {
    static func allowsDownload(isOnline: Bool, isCellular: Bool) -> Bool {
        isOnline && !isCellular
    }

    static func configure(_ configuration: URLSessionConfiguration) {
        configuration.allowsCellularAccess = false
        configuration.allowsExpensiveNetworkAccess = true
    }

    static func apply(to request: inout URLRequest) {
        request.allowsCellularAccess = false
        request.allowsExpensiveNetworkAccess = true
    }
}
