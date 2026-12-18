// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// Formatters are expensive to create and these run from view bodies (album and
/// playlist headers, Wrapped cards). Build each configuration once.
private nonisolated enum LumaDurationFormatters {
    static func components(hours: Bool) -> DateComponentsFormatter {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = hours ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 2
        formatter.zeroFormattingBehavior = .dropAll
        return formatter
    }
    static let hoursAndMinutes = components(hours: true)
    static let minutes = components(hours: false)
}

extension Int {
    /// Localized album/playlist total length using hours and minutes
    /// (e.g. "7 hours, 20 minutes" / "7시간 20분"), not clock-style "7:20".
    var lumaAlbumDurationLabel: String {
        let seconds = Swift.max(0, self)
        let formatter = seconds >= 3600 ? LumaDurationFormatters.hoursAndMinutes : LumaDurationFormatters.minutes
        return formatter.string(from: TimeInterval(seconds))
            ?? "\(seconds / 60) minutes"
    }
}
