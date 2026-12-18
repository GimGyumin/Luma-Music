// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

/// The part of the policy that reads the iPhone's own settings and songs. The rest is also
/// compiled into the watch app.
nonisolated extension HighEfficiencyAACPolicy {
    /// Worth asking only for the user's own High Efficiency choice, for a stereo song whose
    /// source is above the HE bitrate.
    static func shouldNegotiate(configured: CacheFormat, requested: CacheFormat, song: DisplayableSong?) -> Bool {
        guard configured == .aac128, requested == .aac128 else { return false }
        guard let song else { return true }
        if AudioQualityClassifier.shouldSkipTranscoding(song) { return false }
        if let bitRate = song.bitRate, bitRate > 0, bitRate <= bitRateKbps { return false }
        return true
    }
}
