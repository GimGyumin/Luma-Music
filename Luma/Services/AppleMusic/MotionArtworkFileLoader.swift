// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AVFoundation
import Foundation

nonisolated enum MotionArtworkFileLoader {
    private static let sizeLimit = 24 * 1024 * 1024

    static func fetch(_ source: URL, aspectRatio: Double?, allowsCellular: Bool, to destination: URL) async throws
        -> MotionArtworkValidators? {
        guard let format = AppleArtworkCatalogEntry.MotionFormat(url: source) else { throw URLError(.badURL) }
        let staging = destination.deletingLastPathComponent().appendingPathComponent("\(UUID()).mp4")
        guard FileManager.default.createFile(atPath: staging.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                              ofItemAtPath: staging.path)
        let parts: [MotionArtworkPlaylist.Part]
        var validators: MotionArtworkValidators?
        if format == .hls {
            let manifest = try await playlist(at: source, allowsCellular: allowsCellular)
            validators = manifest.validators
            let media: MotionArtworkPlaylist
            if let direct = MotionArtworkPlaylist.media(manifest.text, relativeTo: manifest.url) {
                media = direct
            } else {
                let variants = MotionArtworkPlaylist.variants(manifest.text, relativeTo: manifest.url)
                // Same resolution as the previous rule chose, but the cheapest rendition of
                // it: identical frames, fewer bytes and less decode time.
                guard let variant = MotionArtworkPlaylist.preferredVariant(variants, aspectRatio: aspectRatio)
                else { throw URLError(.cannotDecodeContentData) }
                let rendition = try await playlist(at: variant.url, allowsCellular: allowsCellular)
                guard let parsed = MotionArtworkPlaylist.media(rendition.text, relativeTo: rendition.url) else {
                    throw URLError(.cannotDecodeContentData)
                }
                media = parsed
            }
            parts = media.singleMovie.map { [.init(url: $0, bytes: nil)] } ?? media.parts
        } else {
            parts = [.init(url: source, bytes: nil)]
        }

        let handle = try FileHandle(forWritingTo: staging)
        defer { try? handle.close() }
        var remaining = sizeLimit
        for part in parts {
            let transfer = try await append(part, to: handle, remaining: remaining, allowsCellular: allowsCellular)
            remaining -= transfer.byteCount
            if format != .hls { validators = transfer.validators }
        }
        try await validate(staging, aspectRatio: aspectRatio)
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: staging, to: destination)
        return validators
    }

    private static func validate(_ url: URL, aspectRatio: Double?) async throws {
        let asset = AVURLAsset(url: url)
        let (playable, protected, duration) = try await asset.load(.isPlayable, .hasProtectedContent, .duration)
        guard playable, !protected, duration.seconds > 0, duration.seconds <= 60,
              try await asset.loadTracks(withMediaType: .audio).isEmpty,
              let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw URLError(.cannotDecodeContentData)
        }
        let (dimensions, transform) = try await track.load(.naturalSize, .preferredTransform)
        let size = dimensions.applying(transform)
        let width = abs(size.width), height = abs(size.height)
        guard (1...1080).contains(width), (1...1440).contains(height),
              aspectRatio.map({ abs(width / height - $0) < 0.03 }) ?? true else {
            throw URLError(.cannotDecodeContentData)
        }
    }

    private static func request(_ url: URL, allowsCellular: Bool) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.allowsCellularAccess = allowsCellular
        request.allowsConstrainedNetworkAccess = false
        return request
    }

    private static func validators(from response: HTTPURLResponse) -> MotionArtworkValidators? {
        let value = MotionArtworkValidators(
            etag: response.value(forHTTPHeaderField: "ETag"),
            lastModified: response.value(forHTTPHeaderField: "Last-Modified")
        )
        return value.isEmpty ? nil : value
    }

    /// Conditional HEAD. `304` and an unchanged validator pair both mean the assembled file is
    /// still the master the server is serving. A missing validator pair cannot prove freshness,
    /// so the caller keeps its TTL rather than treating it as unchanged.
    static func revalidate(
        source: URL,
        validators: MotionArtworkValidators,
        allowsCellular: Bool
    ) async -> MotionArtworkRevalidation {
        guard AppleArtworkNetworkAccess.isEnabled, !validators.isEmpty else { return .unavailable }
        var request = request(source, allowsCellular: allowsCellular)
        request.httpMethod = "HEAD"
        if let etag = validators.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let modified = validators.lastModified {
            request.setValue(modified, forHTTPHeaderField: "If-Modified-Since")
        }
        do {
            let (_, response) = try await AppleArtworkHTTP.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .unavailable }
            if http.statusCode == 304 { return .notModified }
            guard (200..<300).contains(http.statusCode) else { return .unavailable }
            guard let current = Self.validators(from: http) else { return .unavailable }
            return current == validators ? .notModified : .changed(current)
        } catch {
            return .unavailable
        }
    }

    private static func playlist(at url: URL, allowsCellular: Bool) async throws
        -> (url: URL, text: String, validators: MotionArtworkValidators?) {
        let request = request(url, allowsCellular: allowsCellular)
        let (data, response) = try await retry {
            try await AppleArtworkHTTP.session.data(for: request)
        }
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              let url = response.url, data.count <= 256 * 1024,
              let text = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        return (url, text, validators(from: response))
    }

    private static func append(
        _ part: MotionArtworkPlaylist.Part, to output: FileHandle, remaining: Int, allowsCellular: Bool
    ) async throws -> (byteCount: Int, validators: MotionArtworkValidators?) {
        try Task.checkCancellation()
        guard remaining > 0, part.bytes.map({ $0.count <= remaining }) ?? true else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        let range = part.bytes.map { "bytes=\($0.lowerBound)-\($0.upperBound - 1)" }
        var preparedRequest = request(part.url, allowsCellular: allowsCellular)
        preparedRequest.setValue(range, forHTTPHeaderField: "Range")
        let request = preparedRequest
        let (download, response) = try await retry {
            try await AppleArtworkHTTP.session.download(for: request)
        }
        defer { try? FileManager.default.removeItem(at: download) }
        guard let http = response as? HTTPURLResponse,
              let count = try download.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              count > 0, count <= remaining else { throw URLError(.badServerResponse) }
        if let bytes = part.bytes {
            let expectedRange = "bytes \(bytes.lowerBound)-\(bytes.upperBound - 1)/"
            guard http.statusCode == 206, count == bytes.count,
                  http.value(forHTTPHeaderField: "Content-Range")?.hasPrefix(expectedRange) == true else {
                throw URLError(.badServerResponse)
            }
        } else if http.statusCode != 200 {
            throw URLError(.badServerResponse)
        }
        let handle = try FileHandle(forReadingFrom: download)
        defer { try? handle.close() }
        while let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            try output.write(contentsOf: data)
        }
        return (count, validators(from: http))
    }

    private static func retry<T: Sendable>(_ load: @Sendable () async throws -> T) async throws -> T {
        guard AppleArtworkNetworkAccess.isEnabled else { throw CancellationError() }
        do {
            return try await load()
        } catch let error as URLError where [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(error.code) {
            try await Task.sleep(for: .milliseconds(350))
            guard AppleArtworkNetworkAccess.isEnabled else { throw CancellationError() }
            return try await load()
        }
    }
}
