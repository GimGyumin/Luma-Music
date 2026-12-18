// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Captured before asynchronous metadata work. An occurrence is the command + item epoch;
/// sequence orders publications within that occurrence without increasing update frequency.
nonisolated struct PlaybackPublication: Sendable {
    let context: PlaybackContext
    let sequence: UInt64
    let authority: PlaybackAuthority
    var isCurrent: Bool { authority.snapshot == context }
    func commit(_ update: () -> Void) { _ = authority.commit(ifCurrent: context, update) }
}

extension PlayerService {
    func makePlaybackPublication() -> PlaybackPublication {
        presentationSequence &+= 1
        return PlaybackPublication(context: playbackContext, sequence: presentationSequence, authority: authority)
    }
}
