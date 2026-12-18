// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Stored in PlaybackSession.id, so existing stores need no schema migration. A revision
/// identifies one occurrence, including repeated copies of a song at the same queue index.
nonisolated struct PlaybackCheckpointIdentity: Sendable, Equatable {
    let accountID: UUID
    let trackID: String
    let queueIndex: Int
    let revision: String
    var storageKey: String { "current:\(accountID.uuidString):\(revision)" }
    static func prefix(for accountID: UUID) -> String { "current:\(accountID.uuidString):" }
}
