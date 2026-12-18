// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// Makes the addresses the watch plays and downloads from. The iPhone uses it to answer the
/// watch, and the watch uses it when the iPhone is out of reach.
nonisolated enum WatchStreamSigner {
    struct Song: Equatable, Sendable {
        var id: String
        var format: String?
        var bitRateKbps: Int?
    }

    struct Options: Equatable, Sendable {
        /// Seconds into the first song where playback starts.
        var position: TimeInterval = 0
        /// Set off Wi-Fi: cellular, or the iPhone's Bluetooth connection.
        var lowBandwidth = false
        /// The address saves a file rather than playing it.
        var forDownload = false
    }

    struct Address: Equatable, Sendable {
        var url: URL
        var fileExtension: String
        var fallbackURL: URL?
    }

    struct Addresses: Sendable {
        var addresses: [Address]
        /// Seconds of the first song that the first address already skips on the server.
        var skippedByServer: TimeInterval = 0
    }

    static let standardBitRate = 192
    /// What off-Wi-Fi playback falls back to when the server cannot make HE-AAC.
    static let lowBitRate = 128

    /// The server's own file when it is small and compressed enough for the watch, which can
    /// then seek in it; a transcode otherwise.
    static func streamsOriginal(format: String?, bitRateKbps: Int?, lowBandwidth: Bool = false) -> Bool {
        guard let format = format?.lowercased(), let bitRateKbps else { return false }
        let ceiling = lowBandwidth ? lowBitRate : 320
        return ["mp3", "m4a", "aac"].contains(format) && (1...ceiling).contains(bitRateKbps)
    }

    /// `songs` carry the server's current ids. Nil when an address cannot be made.
    static func addresses(for songs: [Song], client: SwiftSonicClient, options: Options) async -> Addresses? {
        let capabilities = try? await client.loadCapabilities()
        let canSkip = options.position >= 1 && capabilities?.supports("transcodeOffset") == true
        var makesHighEfficiency = options.lowBandwidth && !options.forDownload
            && capabilities?.supports(.transcoding) == true
        var result = Addresses(addresses: [])
        for (row, song) in songs.enumerated() {
            let original = streamsOriginal(format: song.format, bitRateKbps: song.bitRateKbps,
                                           lowBandwidth: options.lowBandwidth)
            // Only a transcode needs the server to start partway; an original is sought on the watch.
            let offset = row == 0 && canSkip && !original ? Int(options.position) : nil
            // An estimated length that is short would cut a saved file off.
            guard let url = client.streamURL(
                id: song.id,
                maxBitRate: original ? nil : (options.lowBandwidth ? lowBitRate : standardBitRate),
                format: original ? "raw" : "mp3", timeOffset: offset,
                estimateContentLength: original || options.forDownload ? nil : true
            ) else { return nil }
            var address = Address(url: url, fileExtension: original ? song.format?.lowercased() ?? "mp3" : "mp3")
            if makesHighEfficiency, !original,
               let decision = try? await client.transcodeDecision(mediaId: song.id, clientInfo: HighEfficiencyAACPolicy.clientInfo) {
                if HighEfficiencyAACPolicy.accepts(decision), let params = decision.transcodeParams,
                   let efficient = client.transcodeStreamURL(mediaId: song.id, transcodeParams: params, offset: offset) {
                    address = Address(url: efficient, fileExtension: "m4a", fallbackURL: url)
                } else if HighEfficiencyAACPolicy.learnedSupport(from: decision) == false {
                    // The server's encoder cannot, so the other songs are not asked about.
                    makesHighEfficiency = false
                }
            }
            result.addresses.append(address)
            if let offset { result.skippedByServer = TimeInterval(offset) }
        }
        return result
    }
}
