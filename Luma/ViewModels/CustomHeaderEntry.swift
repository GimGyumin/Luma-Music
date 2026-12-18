// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// One editable name/value row in a server's custom header list.
struct CustomHeaderEntry: Identifiable {
    /// Stable row identity for SwiftUI lists; regenerated for every new entry.
    let id = UUID()
    var key: String
    var value: String

    init(key headerName: String = "", value headerValue: String = "") {
        key = headerName
        value = headerValue
    }
}
