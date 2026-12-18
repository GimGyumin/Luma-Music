// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Separate offsets are required: artists, albums and songs have different result counts.
nonisolated struct SearchPageRequest: Sendable {
    var artistOffset = 0
    var albumOffset = 0
    var songOffset = 0
    var artistCount = 50
    var albumCount = 50
    var songCount = 50
}
