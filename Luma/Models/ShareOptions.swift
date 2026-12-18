// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// What visitors of a share link stream. Raw values are persisted.
nonisolated enum ShareQuality: String, CaseIterable, Sendable {
    case original
    case kbps320
    case kbps192
    case kbps128

    /// Navidrome's transcoding format name; `raw` serves the file as stored.
    var format: String { self == .original ? "raw" : "mp3" }

    /// Bit-rate cap in kbps, `0` for none.
    var maxBitRate: Int {
        switch self {
        case .original: 0
        case .kbps320: 320
        case .kbps192: 192
        case .kbps128: 128
        }
    }
}

struct ShareOptions: Sendable {
    var description: String?
    var allowDownloads: Bool = false
    var quality: ShareQuality = .original
    var expires: Date? = nil

    /// True when only Navidrome's own share API can honour the choices; a plain
    /// Subsonic `createShare` would silently drop them.
    var requiresNativeShare: Bool { allowDownloads || quality != .original }
}
