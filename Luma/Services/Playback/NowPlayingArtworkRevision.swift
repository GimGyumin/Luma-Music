// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Checked on the same executor as MPNowPlayingInfoCenter, including after image I/O.
@MainActor
final class NowPlayingArtworkRevision {
    private var value = 0
    private var dedicatedRevision: Int?
    nonisolated init() {}

    func accept(_ revision: Int) -> Bool {
        guard revision >= value else { return false }
        value = revision
        return true
    }

    func matches(_ revision: Int) -> Bool { revision == value }

    func hasDedicatedArtwork(_ revision: Int) -> Bool {
        matches(revision) && dedicatedRevision == revision
    }

    func setDedicatedArtwork(_ installed: Bool, revision: Int) {
        guard matches(revision) else { return }
        dedicatedRevision = installed ? revision : nil
    }
}
