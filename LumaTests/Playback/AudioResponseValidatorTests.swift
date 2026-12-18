// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import OSLog
@testable import Luma

/// Leading bytes of real audio formats. None of them begins with `<` or `{`,
/// which is what the body sniff looks for.
private enum AudioSignature {
    static let id3Tag: [UInt8] = [0x49, 0x44, 0x33, 0x04, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00]
    static let mpegFrame: [UInt8] = [0xFF, 0xFB, 0x90, 0x64, 0x00, 0x0F, 0xF0, 0x00]
    static let flac: [UInt8] = Array("fLaC".utf8) + [0x00, 0x00, 0x00, 0x22]
    static let ogg: [UInt8] = Array("OggS".utf8) + [0x00, 0x02, 0x00, 0x00]
}

@Suite("AudioResponseValidator — accept/reject")
struct AudioResponseValidatorTests {

    private let harnessLog = Logger(subsystem: "app.luma.tests", category: "AudioResponseValidatorTests")

    // MARK: - Harness

    /// Stores `bytes` in a scratch file, validates it against the response built by
    /// `makeResponse`, and hands back the rejection — or `nil` when it was accepted.
    /// Errors other than `AudioResponseRejection` propagate to the test.
    private func rejection(
        of bytes: [UInt8],
        songId: String = "test-song",
        makeResponse: (URL) throws -> URLResponse
    ) throws -> AudioResponseRejection? {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("audio-validator-" + UUID().uuidString + ".bin")
        try Data(bytes).write(to: scratch)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let reply = try makeResponse(scratch)
        do {
            try AudioResponseValidator.validate(fileAt: scratch, response: reply, songId: songId, logger: harnessLog)
        } catch let refused as AudioResponseRejection {
            return refused
        }
        return nil
    }

    /// A plain (non-HTTP) response, so mime type and declared length are exactly what
    /// the test says. A length of -1 means "unknown", like NSURLResponseUnknownLength.
    private func plainRejection(
        of bytes: [UInt8],
        mimeType: String?,
        expectedLength: Int
    ) throws -> AudioResponseRejection? {
        try rejection(of: bytes) { file in
            URLResponse(url: file, mimeType: mimeType, expectedContentLength: expectedLength, textEncodingName: nil)
        }
    }

    /// A 206 response for a ten-byte slice with the given `Content-Range`.
    private func partialResponse(for file: URL, range: String) throws -> URLResponse {
        try #require(HTTPURLResponse(
            url: file,
            statusCode: 206,
            httpVersion: nil,
            headerFields: ["Content-Length": "10", "Content-Range": range]
        ))
    }

    /// Fails the test unless `payload` is refused, and refused by `wantedCheck`.
    private func assertRefused(
        _ payload: [UInt8],
        declaredType: String? = nil,
        declaredLength: Int = -1,
        by wantedCheck: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let verdict = try plainRejection(of: payload, mimeType: declaredType, expectedLength: declaredLength)
        if let verdict {
            #expect(verdict.check == wantedCheck, sourceLocation: sourceLocation)
        } else {
            Issue.record("payload slipped through; the \(wantedCheck) check should have refused it", sourceLocation: sourceLocation)
        }
    }

    /// Fails the test if `payload` is refused by any check.
    private func assertAllowed(
        _ payload: [UInt8],
        declaredType: String? = nil,
        declaredLength: Int = -1,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        if let verdict = try plainRejection(of: payload, mimeType: declaredType, expectedLength: declaredLength) {
            Issue.record("payload should pass, yet the \(verdict.check) check refused it (\(verdict.detail))", sourceLocation: sourceLocation)
        }
    }

    // MARK: - Subsonic error-as-200 envelopes

    @Test("An XML failure envelope is caught by the body sniff")
    func bodySniffCatchesXMLFailure() throws {
        let envelopes = [
            #"<?xml version="1.0"?><subsonic-response status="failed"/>"#,
            #"<subsonic-response status="failed"></subsonic-response>"#,
        ]
        for envelope in envelopes {
            try assertRefused(Array(envelope.utf8), by: "body-sniff")
        }
    }

    @Test("A JSON failure envelope is caught by the body sniff")
    func bodySniffCatchesJSONFailure() throws {
        let envelope = #"{"subsonic-response":{"status":"failed"}}"#
        try assertRefused(Array(envelope.utf8), by: "body-sniff")
    }

    @Test("A byte order mark or leading whitespace cannot mask a failure envelope")
    func paddingDoesNotMaskEnvelope() throws {
        let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]
        let disguised: [[UInt8]] = [
            byteOrderMark + Array("\n  <?xml version=\"1.0\"?>".utf8),
            Array("\r\n\t {\"subsonic-response\":{}}".utf8),
        ]
        for payload in disguised {
            try assertRefused(payload, by: "body-sniff")
        }
    }

    // MARK: - Valid audio signatures

    @Test("Well-known audio headers pass with no declared type or length")
    func knownAudioHeadersPass() throws {
        let signatures = [AudioSignature.id3Tag, AudioSignature.mpegFrame, AudioSignature.flac, AudioSignature.ogg]
        for signature in signatures {
            try assertAllowed(signature)
        }
    }

    @Test("Real audio labelled with no type or a generic type still passes")
    func vagueContentTypeStillPasses() throws {
        try assertAllowed(AudioSignature.mpegFrame, declaredType: nil)
        try assertAllowed(AudioSignature.mpegFrame, declaredType: "application/octet-stream")
        try assertAllowed(AudioSignature.flac, declaredType: "audio/flac")
    }

    // MARK: - Size checks

    @Test("A zero-byte body is refused")
    func zeroByteBodyRefused() throws {
        try assertRefused([], by: "empty-body")
    }

    @Test("A Content-Length that disagrees with the file is refused; an exact one passes")
    func declaredLengthMustMatchFile() throws {
        let payload = AudioSignature.id3Tag
        for wrongLength in [payload.count * 2, payload.count - 1] {
            try assertRefused(payload, declaredLength: wrongLength, by: "content-length")
        }
        try assertAllowed(payload, declaredLength: payload.count)
    }

    @Test(arguments: ["bytes 0-9/100", "bytes 10-19/20", "bytes 0-9/*", ""])
    func partialContentCannotBeInstalled(range: String) throws {
        let outcome = try rejection(of: AudioSignature.id3Tag, songId: "range") { file in
            try partialResponse(for: file, range: range)
        }
        guard let refused = outcome else {
            Issue.record("An incomplete range was accepted as an audio file")
            return
        }
        #expect(refused.check == "content-range")
    }

    @Test func aRangeCoveringTheEntireFileCanBeInstalled() throws {
        let outcome = try rejection(of: AudioSignature.id3Tag, songId: "range") { file in
            try partialResponse(for: file, range: "bytes 0-9/10")
        }
        if let refused = outcome {
            Issue.record("A complete range was refused: \(refused)")
        }
    }

    @Test("A Content-Length of zero or unknown disables the length comparison")
    func missingLengthIsNotCompared() throws {
        for declared in [0, -1] {
            try assertAllowed(AudioSignature.ogg, declaredLength: declared)
        }
    }

    // MARK: - Declared content type

    @Test("Declared types that are plainly not audio are refused")
    func plainlyNonAudioTypeRefused() throws {
        // The body is genuine audio, so only the declared type can trigger the rejection.
        for declaredType in ["application/xml", "application/json", "text/plain", "text/html"] {
            try assertRefused(AudioSignature.mpegFrame, declaredType: declaredType, by: "content-type")
        }
    }
}
