// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import MediaPlayer

/// Exactly one framework owns system metadata. Older OSes and macOS retain the
/// established MediaPlayer route; iOS 27 uses the native session once configured.
@MainActor
enum NowPlayingMetadataSink {
    static var native: AnyObject?
    static var info: [String: Any]? {
        get {
            if #available(iOS 27.0, *), let session = native as? LumaNativeMediaSession { return session.metadata }
            return MPNowPlayingInfoCenter.default().nowPlayingInfo
        }
        set {
            if #available(iOS 27.0, *), let session = native as? LumaNativeMediaSession {
                session.apply(newValue)
                return
            }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = newValue
        }
    }
}
