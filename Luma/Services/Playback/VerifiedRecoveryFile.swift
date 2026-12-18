// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AVFoundation
import Foundation

/// Progressive servers need not support reliable byte seeks or encoder-aligned time offsets.
/// Stage a bounded *whole* response on disk so we can inspect the delivered recording and
/// seek on its own timeline. Never feed an unverified offset into the presentation clock.
nonisolated enum VerifiedRecoveryFile {
    private final class Limits: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {}
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if max(totalBytesWritten, totalBytesExpectedToWrite) > StreamContinuityPolicy.maxCandidateBytes {
                downloadTask.cancel()
            }
        }
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            // A candidate is optional. Do not forward account headers to another endpoint.
            completionHandler(nil)
        }
    }

    static func prepare(_ source: MediaSource, rate: Int, previousRate: Int, duration: Double,
                        position: Double) async throws -> URL {
        let limit = StreamContinuityPolicy.maxCandidateBytes
        guard duration.isFinite, duration > position, duration * Double(rate) * 125 < Double(limit) else {
            throw LumaError.seekUnavailable
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = StreamContinuityPolicy.candidateDeadline
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: source.url)
        request.allHTTPHeaderFields = source.customHeaders
        let (temporary, response) = try await session.download(for: request, delegate: Limits())
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()
        let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (response as? HTTPURLResponse)?.statusCode == 200, size > 0, size <= limit else {
            throw LumaError.seekUnavailable
        }
        let ext = CacheFormat.aac256.downloadFileExtension(mimeType: response.mimeType, originalSuffix: nil)
        let local = FileManager.default.temporaryDirectory.appendingPathComponent("luma-recovery-\(UUID()).\(ext)")
        try FileManager.default.moveItem(at: temporary, to: local)
        do {
            let file = try AVAudioFile(forReading: local)
            let asbd = file.fileFormat.streamDescription.pointee
            let seconds = Double(file.length) / file.processingFormat.sampleRate
            let actualRate = Double(size) * 8 / (seconds * 1000)
            guard [kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2,
                   kAudioFormatMPEGLayer3].contains(asbd.mFormatID),
                  seconds.isFinite, abs(seconds - duration) <= 1.5, seconds > position,
                  actualRate > 0, actualRate < Double(previousRate), actualRate <= Double(rate) * 1.12,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) else {
                throw LumaError.seekUnavailable
            }
            file.framePosition = AVAudioFramePosition(position * file.processingFormat.sampleRate)
            try file.read(into: buffer, frameCount: 1024)
            guard buffer.frameLength > 0 else { throw LumaError.seekUnavailable }
            try Task.checkCancellation()
            return local
        } catch {
            try? FileManager.default.removeItem(at: local)
            throw error
        }
    }
}
