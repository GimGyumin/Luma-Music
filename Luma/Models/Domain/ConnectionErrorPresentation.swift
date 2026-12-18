// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// What the sign-in and server-edit screens show for a failed connection test.
nonisolated struct ConnectionErrorPresentation: Sendable, Equatable {
    /// Short headline, localized.
    let title: String
    /// One or two sentences on what went wrong and what to check, localized.
    let description: String
    /// Stable diagnostic code for support requests. Never translated.
    let technicalCode: String
}
