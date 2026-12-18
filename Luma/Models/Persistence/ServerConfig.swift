// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData

/// Non-secret description of a saved server. The password and any custom headers are not part
/// of this model; they live in the Keychain under `ServerCredentials.keychainKey(for: id)`.
@Model
final class ServerConfig {
    var id: UUID
    var displayName: String
    var baseURL: String
    var username: String
    var isActive: Bool
    var serverVersion: String?
    var createdAt: Date

    init(
        id identifier: UUID = UUID(),
        displayName name: String,
        baseURL address: String,
        username account: String,
        isActive active: Bool = false,
        serverVersion version: String? = nil,
        createdAt creationDate: Date = Date()
    ) {
        id = identifier
        displayName = name
        baseURL = address
        username = account
        isActive = active
        serverVersion = version
        createdAt = creationDate
    }
}
