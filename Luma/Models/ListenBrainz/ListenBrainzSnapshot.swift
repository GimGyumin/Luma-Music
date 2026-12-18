// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Where a ListenBrainz credential stands after the last check against the server.
nonisolated enum ValidationStatus: Equatable, Sendable {
    case unknown
    case validating
    case valid
    case invalid(reason: String)
}

/// Value copy of the recommendation settings held by `ListenBrainzService`,
/// taken at one moment so it can cross actor boundaries.
nonisolated struct ListenBrainzSnapshot: Equatable, Sendable {
    let isEnabled: Bool
    let username: String?
    let validationStatus: ValidationStatus
}
