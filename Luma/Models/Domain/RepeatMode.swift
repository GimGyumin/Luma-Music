// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

nonisolated enum RepeatMode: String, Sendable, Codable, CaseIterable {
    case off
    case one
    case all
}

extension RepeatMode {
    /// The mode one tap on the repeat control moves to, cycling off → all → one → off.
    var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }

    /// Off and repeat-all share the plain loop glyph; only single-track repeat gets the "1" badge.
    var systemImage: String {
        self == .one ? "repeat.1" : "repeat"
    }
}
