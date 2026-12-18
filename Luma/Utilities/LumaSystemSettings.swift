// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

import UIKit

enum LumaSystemSettings {
    /// Opens the system Settings page for Luma (iOS Settings.app).
    /// On macOS the app already uses the native Settings window (Luma → Settings…).
    @MainActor
    static func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
