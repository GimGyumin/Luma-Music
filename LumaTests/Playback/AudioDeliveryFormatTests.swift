// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AudioToolbox
import Testing
@testable import Luma

@Suite("Delivered audio format")
struct AudioDeliveryFormatTests {

    @Test func compressedCodecFlagsAreNotPCMFlags() {
        var description = AudioStreamBasicDescription()
        description.mFormatID = kAudioFormatAppleLossless
        description.mFormatFlags = kAppleLosslessFormatFlag_16BitSourceData
        description.mSampleRate = 48_000
        description.mChannelsPerFrame = 2
        let delivered = AudioDeliveryFormat(format: description, bitRateKbps: nil)
        #expect(delivered.codec == "ALAC")
        #expect(delivered.sampleRate == 48_000)
        #expect(delivered.channelCount == 2)
        #expect(!delivered.isFloat)
        #expect(delivered.bitDepth == nil)
    }

    @Test("A rate or channel count the decoder did not report stays unknown")
    func unmeasuredFieldsStayNil() {
        let format = AudioDeliveryFormat(codec: "AAC", sampleRate: 0, channelCount: 0,
                                         bitDepth: 0, isFloat: false, estimatedBitRateKbps: 0)
        #expect(format.sampleRate == nil)
        #expect(format.channelCount == nil)
        #expect(format.bitDepth == nil)
        #expect(format.estimatedBitRateKbps == nil)
        #expect(format.isFloat == false)
    }

    @Test("An empty or padded codec name is not a codec")
    func blankCodecIsNil() {
        #expect(AudioDeliveryFormat(codec: "   ").codec == nil)
        #expect(AudioDeliveryFormat(codec: " FLAC ").codec == "FLAC")
    }

    @Test("Float depth is only claimed when the decoder said float")
    func floatFlagRequiresDepth() {
        #expect(AudioDeliveryFormat(bitDepth: 32, isFloat: true).bitDepthLine == "32-bit float")
        #expect(AudioDeliveryFormat(bitDepth: 24, isFloat: false).bitDepthLine == "24-bit")
        #expect(AudioDeliveryFormat(bitDepth: 0, isFloat: true).isFloat == false)
        #expect(AudioDeliveryFormat(bitDepth: 0, isFloat: true).bitDepthLine == nil)
    }

    @Test("Sample rate reads in Apple's kHz form, including DSD's MHz")
    func sampleRateLine() {
        #expect(AudioDeliveryFormat(sampleRate: 44_100).sampleRateLine == "44.1 kHz")
        #expect(AudioDeliveryFormat(sampleRate: 48_000).sampleRateLine == "48 kHz")
        #expect(AudioDeliveryFormat(sampleRate: 192_000).sampleRateLine == "192 kHz")
        #expect(AudioDeliveryFormat(sampleRate: 2_822_400).sampleRateLine == "2.8 MHz")
        #expect(AudioDeliveryFormat(sampleRate: 0).sampleRateLine == nil)
    }

    @Test("Losslessness is reported only for codecs the app can classify")
    func losslessClassification() {
        #expect(AudioDeliveryFormat(codec: "ALAC").isLossless == true)
        #expect(AudioDeliveryFormat(codec: "FLAC").isLossless == true)
        #expect(AudioDeliveryFormat(codec: "AAC").isLossless == false)
        #expect(AudioDeliveryFormat(codec: "E-AC-3").isLossless == false)
        // AVPlayerPlaybackEngine reports the Core Audio FourCC spellings without hyphens.
        #expect(AudioDeliveryFormat(codec: "EAC3").isLossless == false)
        #expect(AudioDeliveryFormat(codec: "AC3").isLossless == false)
        #expect(AudioDeliveryFormat(codec: "SOMETHING").isLossless == nil)
        #expect(AudioDeliveryFormat(codec: nil).isLossless == nil)
    }

    @Test("Summary lists only what was measured")
    func summary() {
        let full = AudioDeliveryFormat(codec: "FLAC", sampleRate: 96_000, channelCount: 2,
                                       bitDepth: 24, isFloat: false, estimatedBitRateKbps: 2_300)
        #expect(full.summary == "FLAC · 24-bit · 96 kHz · 2 ch")
        #expect(AudioDeliveryFormat(codec: "AAC").summary == "AAC")
        #expect(AudioDeliveryFormat().summary.isEmpty)
        #expect(AudioDeliveryFormat(sampleRate: 48_000, channelCount: 6).summary == "48 kHz · 6 ch")
    }

    @Test("Multichannel is a delivery fact, not a catalogue one")
    func multichannel() {
        #expect(AudioDeliveryFormat(channelCount: 6).isMultichannel)
        #expect(!AudioDeliveryFormat(channelCount: 2).isMultichannel)
        #expect(!AudioDeliveryFormat().isMultichannel)
    }
}
