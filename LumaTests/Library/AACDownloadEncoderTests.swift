// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation
import Foundation
import Testing
@testable import Luma

@Suite("AAC download encoding")
struct AACDownloadEncoderTests {
    @Test(arguments: [128_000, 256_000])
    func explicitAACCannotSaveAServersLosslessResponse(bitRate: Int) async throws {
        let original = try AudioSignals.silentALAC()
        defer { try? FileManager.default.removeItem(at: original) }
        let result = try await AACDownloadEncoder.prepare(fileAt: original, bitRate: bitRate)
        defer { if result.url != original { try? FileManager.default.removeItem(at: result.url) } }
        #expect(result.wasEncoded)
        #expect(result.url != original)
        let encoded = try AVAudioFile(forReading: result.url)
        #expect(encoded.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC)
        #expect(encoded.processingFormat.channelCount == 2)
        #expect(Double(encoded.length) / encoded.processingFormat.sampleRate > 2.8)
        let preservedOriginal = try AVAudioFile(forReading: original)
        #expect(preservedOriginal.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatAppleLossless)
        // A valid AAC response at the requested ceiling is reused without another lossy encode.
        let reused = try await AACDownloadEncoder.prepare(fileAt: result.url, bitRate: bitRate)
        #expect(!reused.wasEncoded)
        #expect(reused.url == result.url)
    }
}
