// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AudioToolbox
import Foundation

/// What the decoder actually delivers for the item that is playing.
///
/// Three formats are easy to confuse: the catalogue's original file, the bytes the server sends,
/// and what the engine decodes. Only the last one is a measurement — the playing item's
/// `CMAudioFormatDescription` — so nothing here is copied from the song's catalogue fields or from
/// the requested transcode. A value the decoder does not report stays `nil` instead of being
/// inferred, because "24-bit" guessed from a FLAC suffix is exactly the claim this type exists to
/// avoid making.
nonisolated struct AudioDeliveryFormat: Sendable, Equatable {
    /// FourCC-derived codec name (`AAC`, `ALAC`, `FLAC`, `E-AC-3`, `PCM`, …) when recognised.
    let codec: String?
    /// Rate the decoder is running at, in Hz.
    let sampleRate: Double?
    /// Channels present in the decoded audio, not the catalogue's channel count.
    let channelCount: Int?
    /// Sample depth the decoder reports. Only linear PCM declares a meaningful depth; a lossy
    /// codec usually reports 0, which becomes `nil` here rather than a fabricated 16.
    let bitDepth: Int?
    /// True when the reported depth describes float samples, so `bitDepth` alone would be
    /// misleading.
    let isFloat: Bool
    /// `AVAssetTrack.estimatedDataRate`, i.e. the item's own bit rate. For a progressive stream
    /// this is the server's delivery rate, not the requested ceiling.
    let estimatedBitRateKbps: Int?

    init(
        codec: String? = nil,
        sampleRate: Double? = nil,
        channelCount: Int? = nil,
        bitDepth: Int? = nil,
        isFloat: Bool = false,
        estimatedBitRateKbps: Int? = nil
    ) {
        let trimmedCodec = codec?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.codec = (trimmedCodec?.isEmpty == false) ? trimmedCodec : nil
        // A zero rate or channel count is "not reported", not a 0 Hz stream.
        if let sampleRate, sampleRate.isFinite, sampleRate >= 1_000 {
            self.sampleRate = sampleRate
        } else {
            self.sampleRate = nil
        }
        self.channelCount = (channelCount ?? 0) > 0 ? channelCount : nil
        self.bitDepth = (bitDepth ?? 0) > 0 ? bitDepth : nil
        self.isFloat = isFloat && (bitDepth ?? 0) > 0
        self.estimatedBitRateKbps = (estimatedBitRateKbps ?? 0) > 0 ? estimatedBitRateKbps : nil
    }

    init(format: AudioStreamBasicDescription, bitRateKbps: Int?) {
        let linearPCM = format.mFormatID == kAudioFormatLinearPCM
        self.init(codec: Self.codecName(format.mFormatID), sampleRate: format.mSampleRate,
                  channelCount: Int(format.mChannelsPerFrame), bitDepth: Int(format.mBitsPerChannel),
                  isFloat: linearPCM && format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  estimatedBitRateKbps: bitRateKbps)
    }

    private static func codecName(_ format: AudioFormatID) -> String? {
        switch format {
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: "AAC"
        case kAudioFormatMPEGLayer3: "MP3"
        case kAudioFormatAppleLossless: "ALAC"
        case kAudioFormatFLAC: "FLAC"
        case kAudioFormatLinearPCM: "PCM"
        case kAudioFormatOpus: "Opus"
        case kAudioFormatAC3: "AC-3"
        case kAudioFormatEnhancedAC3: "E-AC-3"
        default: nil
        }
    }

    var isMultichannel: Bool { (channelCount ?? 0) > 2 }

    /// Delivered losslessness. `nil` means the codec is not one this app can classify, which is a
    /// different statement from "lossy" and must not be shown as one.
    var isLossless: Bool? {
        guard let codec = codec?.uppercased() else { return nil }
        switch codec {
        case "ALAC", "FLAC", "PCM", "WAV", "AIFF", "AIFF-C", "CAF": return true
        // FourCC names ("EAC3", "AC3") and the display spellings ("E-AC-3", "AC-3") both
        // reach this type; a decoder name must not fall into "unclassified" just because
        // it omits a hyphen.
        case "AAC", "MP3", "OPUS", "VORBIS", "E-AC-3", "EAC3", "AC-3", "AC3", "DTS", "HE-AAC":
            return false
        default: return nil
        }
    }

    /// "48 kHz", "44.1 kHz", "2.8 MHz" — the form Apple Music uses for its own badges.
    var sampleRateLine: String? {
        guard let sampleRate else { return nil }
        let khz = sampleRate / 1_000
        if khz >= 1_000 { return String(format: "%.1f MHz", khz / 1_000) }
        if khz == khz.rounded() { return String(format: "%.0f kHz", khz) }
        return String(format: "%.1f kHz", khz)
    }

    /// "24-bit", "32-bit float", or `nil` when the decoder did not declare a depth.
    var bitDepthLine: String? {
        guard let bitDepth else { return nil }
        return isFloat ? "\(bitDepth)-bit float" : "\(bitDepth)-bit"
    }

    /// One line for a diagnostics row: "FLAC · 24-bit · 96 kHz · 2 ch".
    var summary: String {
        var parts: [String] = []
        if let codec { parts.append(codec) }
        if let bitDepthLine { parts.append(bitDepthLine) }
        if let sampleRateLine { parts.append(sampleRateLine) }
        if let channelCount { parts.append("\(channelCount) ch") }
        return parts.isEmpty ? "" : parts.joined(separator: " · ")
    }
}
