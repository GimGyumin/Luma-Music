// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

/// Asks the paired Apple Watch to keep a collection for listening on its own.
@MainActor
protocol WatchDownloadRequesting: AnyObject {
    /// False when no watch is paired or the watch app is not installed.
    var canSaveToWatch: Bool { get }
    func saveToWatch(_ order: WatchDownloadOrder)
}
