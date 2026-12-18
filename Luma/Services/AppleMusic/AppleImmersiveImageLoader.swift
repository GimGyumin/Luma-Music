// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import CryptoKit
import CoreGraphics
import Foundation
import ImageIO
import OSLog
import UIKit

nonisolated struct LoadedAppleArtwork: Sendable {
    enum CacheState: Sendable { case memory, disk, downloaded }

    let resource: AppleArtworkResource
    let image: PlatformImage
    let pixelWidth: Int
    let pixelHeight: Int
    let verifiedAt: Date
    let cacheState: CacheState
    var topBackground: AppleArtworkColor? = nil

    var heightRatio: CGFloat { CGFloat(pixelHeight) / CGFloat(pixelWidth) }
}

actor AppleImmersiveImageLoader {
    static let shared = AppleImmersiveImageLoader()

    enum Result: Sendable {
        case image(LoadedAppleArtwork)
        case refreshMetadata
        case unavailable
    }

    private nonisolated struct Decoded: Sendable {
        let image: PlatformImage
        let width: Int
        let height: Int
        let cost: Int
        let verifiedAt: Date
        let topBackground: AppleArtworkColor?
    }

    private nonisolated struct CachedVariant: Codable {
        struct Validators: Codable, Equatable {
            let requestIdentity: String
            let etag: String?
            let lastModified: String?

            init?(response: HTTPURLResponse, requestIdentity: String) {
                self.requestIdentity = requestIdentity
                etag = response.value(forHTTPHeaderField: "ETag")
                lastModified = response.value(forHTTPHeaderField: "Last-Modified")
                if etag == nil, lastModified == nil { return nil }
            }

            func apply(to request: inout URLRequest) {
                if let etag {
                    request.setValue(etag, forHTTPHeaderField: "If-None-Match")
                } else if let lastModified {
                    request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
                }
            }
        }

        let resource: AppleArtworkResource
        let source: String
        let validators: Validators?
    }

    private let session: URLSession
    private let directory: URL
    private let requests = AppleArtworkRequests<String, Result>()
    private var cache = CostBoundedCache<String, Decoded>(countLimit: 12, costLimit: 48 * 1024 * 1024)
    private var failureBackoff = ExpiringBoundedCache<String, Bool>(countLimit: 192, costLimit: 192, lifetime: 30)
    private var writesSinceTrim = 11
    private var cacheGeneration = 0

    init(session: URLSession = AppleArtworkHTTP.session, directory: URL? = nil) {
        self.session = session
        self.directory = directory ?? AppleArtworkDisk.directory("apple-music-artwork-images-v2")
    }

    func image(for resource: AppleArtworkResource, displayWidth: CGFloat, scale: CGFloat,
               allowNetwork: Bool, refreshOnMissing: Bool = true) async -> Result {
        let width = min(1800, (displayWidth * max(1, min(scale, 3)) / 128).rounded(.up) * 128)
        let target = AppleArtworkTarget(displayWidth: width, displayHeight: width / resource.frame.aspectRatio, scale: 1)
        guard let url = try? AppleArtworkURLBuilder.url(for: resource.frame, target: target,
                                                       cropStyle: resource.cropStyle) else { return .unavailable }
        let prefix = "\(resource.storefront)|\(resource.catalogID)|"
        let suffix = "|\(AppleArtworkURLBuilder.imageIdentity(from: resource.frame.template))|\(resource.cropStyle ?? "")"
        let legacySuffix = "|\(resource.frame.template)|\(resource.cropStyle ?? "")"
        let source = prefix + resource.kind.rawValue + suffix
        // Older catalogs stored standalone tall images under the tall preview kind.
        // Reuse those bytes only for the same URL template and crop.
        var legacySources = [prefix + resource.kind.rawValue + legacySuffix]
        if resource.kind == .albumStaticTall {
            legacySources += [prefix + AppleArtworkKind.albumTall.rawValue + suffix,
                              prefix + AppleArtworkKind.albumTall.rawValue + legacySuffix]
        }
        let compatibleSources = legacySources
        let requestIdentity = AppleArtworkURLBuilder.imageIdentity(from: url.absoluteString)
        let key = "\(source)|\(requestIdentity)|\(resource.metadataFetchedAt.timeIntervalSinceReferenceDate)"
        let generation = cacheGeneration
        return await requests.value(for: "\(generation)|\(key)|\(allowNetwork)|\(refreshOnMissing)") { [self] in
            await load(resource, url: url, key: key, source: source, legacySources: compatibleSources, target: target,
                       requestIdentity: requestIdentity, allowNetwork: allowNetwork, refreshOnMissing: refreshOnMissing,
                       generation: generation)
        } ?? .unavailable
    }

    /// Select and decode in display order, refreshing the public page once if a CDN object is gone.
    nonisolated func firstImage(
        in initial: AppleArtworkCatalogEntry?, order: [AppleArtworkKind],
        displayWidth: CGFloat, scale: CGFloat, allowNetwork: Bool,
        refresh: @Sendable () async -> AppleArtworkCatalogEntry?
    ) async -> LoadedAppleArtwork? {
        var catalog = initial
        var refreshed = false
        for kind in order {
            guard !Task.isCancelled, let resource = catalog?[kind] else { continue }
            var result = await image(for: resource, displayWidth: displayWidth, scale: scale,
                                     allowNetwork: allowNetwork, refreshOnMissing: !refreshed)
            if case .refreshMetadata = result {
                refreshed = true
                if let updated = await refresh() {
                    catalog = updated
                    if let replacement = updated[kind] {
                        result = await image(for: replacement, displayWidth: displayWidth, scale: scale,
                                             allowNetwork: allowNetwork, refreshOnMissing: false)
                    }
                }
            }
            if case .image(let artwork) = result, !Task.isCancelled { return artwork }
            if let previous = await previousImage(for: resource, displayWidth: displayWidth, scale: scale),
               !Task.isCancelled { return previous }
        }
        return nil
    }

    private func load(
        _ resource: AppleArtworkResource, url: URL, key: String, source: String, legacySources: [String],
        target: AppleArtworkTarget,
        requestIdentity: String, allowNetwork: Bool, refreshOnMissing: Bool, generation: Int
    ) async -> Result {
        guard generation == cacheGeneration else { return .unavailable }
        if let hit = cache.value(forKey: key) { return result(hit, resource: resource, state: .memory) }
        let file = AppleArtworkDisk.file(in: directory, key: source, extension: "img")
        let maxPixels = min(max(target.width, target.height), max(resource.frame.width, resource.frame.height))
        let existing = ([source] + legacySources).lazy.compactMap { candidate in
            self.decodeFile(source: candidate, resource: resource, maxPixels: maxPixels).map { (candidate, $0) }
        }.first
        let previous = variant(at: variantFile(for: resource))
        var conditional: CachedVariant.Validators?
        if let (existingSource, image) = existing, max(image.width, image.height) >= maxPixels {
            if let previous, previous.source == existingSource, let validators = previous.validators,
               previous.resource.metadataFetchedAt < resource.metadataFetchedAt {
                guard validators.requestIdentity == requestIdentity else {
                    return remember(image, key: key, resource: resource, state: .disk)
                }
                conditional = validators
            } else {
                let validators = previous?.source == existingSource ? previous?.validators : nil
                rememberVariant(resource, source: existingSource, validators: validators)
                return remember(image, key: key, resource: resource, state: .disk)
            }
        }
        guard allowNetwork, AppleArtworkNetworkAccess.isEnabled,
              failureBackoff.value(forKey: key) == nil, !Task.isCancelled else {
            return existing.map { result($0.1, resource: resource, state: .disk) } ?? .unavailable
        }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            request.allowsConstrainedNetworkAccess = false
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            conditional?.apply(to: &request)
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard generation == cacheGeneration else { return .unavailable }
            guard let http = response as? HTTPURLResponse, let finalURL = http.url,
                  AppleArtworkURLBuilder.isImageURL(finalURL) else { throw URLError(.badServerResponse) }
            if http.statusCode == 304, let conditional, let (cachedSource, image) = existing {
                let validators = CachedVariant.Validators(response: http, requestIdentity: requestIdentity) ?? conditional
                rememberVariant(resource, source: cachedSource, validators: validators)
                return remember(image, key: key, resource: resource, state: .disk)
            }
            if existing == nil, refreshOnMissing, [403, 404, 410].contains(http.statusCode) { return .refreshMetadata }
            guard http.statusCode == 200, http.mimeType?.hasPrefix("image/") == true,
                  let decoded = Self.decode(data, frame: resource.frame, maxPixels: maxPixels, verifiedAt: .now) else {
                throw URLError(.cannotDecodeContentData)
            }
            if let installed = variant(at: variantFile(for: resource)), installed.source == source,
               installed.resource.metadataFetchedAt > resource.metadataFetchedAt,
               let image = decodeFile(source: source, resource: installed.resource, maxPixels: maxPixels) {
                return result(image, resource: installed.resource, state: .disk)
            }
            if max(decoded.width, decoded.height) >= savedLongEdge(file), AppleArtworkDisk.save(data, to: file) {
                let validators = CachedVariant.Validators(response: http, requestIdentity: requestIdentity)
                rememberVariant(resource, source: source, validators: validators)
                trimDiskAfterWrite()
            }
            return remember(decoded, key: key, resource: resource, state: .downloaded)
        } catch {
            guard generation == cacheGeneration else { return .unavailable }
            if !Task.isCancelled { failureBackoff.insert(true, forKey: key, cost: 1) }
            return existing.map { result($0.1, resource: resource, state: .disk) } ?? .unavailable
        }
    }

    private func decodeFile(source: String, resource: AppleArtworkResource, maxPixels: Int) -> Decoded? {
        let file = AppleArtworkDisk.file(in: directory, key: source, extension: "img")
        guard let bytes = try? Data(contentsOf: file) else { return nil }
        let verifiedAt = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return Self.decode(bytes, frame: resource.frame, maxPixels: maxPixels, verifiedAt: verifiedAt ?? .now)
    }

    private func variantFile(for resource: AppleArtworkResource) -> URL {
        AppleArtworkDisk.file(in: directory, key: "\(resource.storefront)|\(resource.catalogID)|\(resource.kind)",
                              extension: "variant")
    }

    private func variant(at file: URL) -> CachedVariant? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(CachedVariant.self, from: data)
    }

    private func rememberVariant(_ resource: AppleArtworkResource, source: String, validators: CachedVariant.Validators?) {
        let file = variantFile(for: resource)
        let previous = variant(at: file)
        guard (previous?.resource.metadataFetchedAt ?? .distantPast) <= resource.metadataFetchedAt,
              previous?.source != source || previous?.resource != resource || previous?.validators != validators,
              let data = try? JSONEncoder().encode(CachedVariant(resource: resource, source: source,
                                                                 validators: validators)) else { return }
        AppleArtworkDisk.save(data, to: file)
    }

    private func previousImage(for resource: AppleArtworkResource, displayWidth: CGFloat, scale: CGFloat) -> LoadedAppleArtwork? {
        guard let previous = variant(at: variantFile(for: resource)) else { return nil }
        let frame = previous.resource.frame
        let width = min(1800, (displayWidth * max(1, min(scale, 3)) / 128).rounded(.up) * 128)
        let target = AppleArtworkTarget(displayWidth: width, displayHeight: width / frame.aspectRatio, scale: 1)
        let maxPixels = min(max(target.width, target.height), max(frame.width, frame.height))
        guard let decoded = decodeFile(source: previous.source, resource: previous.resource, maxPixels: maxPixels) else { return nil }
        return .init(resource: previous.resource, image: decoded.image, pixelWidth: decoded.width,
                     pixelHeight: decoded.height, verifiedAt: decoded.verifiedAt, cacheState: .disk,
                     topBackground: decoded.topBackground)
    }

    private func savedLongEdge(_ file: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return 0 }
        return max(properties[kCGImagePropertyPixelWidth] as? Int ?? 0,
                   properties[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }

    private func trimDiskAfterWrite() {
        writesSinceTrim += 1
        guard writesSinceTrim >= 12 else { return }
        writesSinceTrim = 0
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                                                 options: .skipsHiddenFiles)) ?? []
        let entries = files.compactMap { file -> (URL, Int, Date)? in
            guard file.pathExtension == "img", let values = try? file.resourceValues(forKeys: keys),
                  let bytes = values.fileSize, let date = values.contentModificationDate else { return nil }
            return (file, bytes, date)
        }.sorted { $0.2 < $1.2 }
        var bytes = entries.reduce(0) { $0 + $1.1 }
        for (file, length, _) in entries where bytes > 120 * 1024 * 1024 {
            if (try? FileManager.default.removeItem(at: file)) != nil { bytes -= length }
        }
        for index in files where index.pathExtension == "variant" {
            if let entry = variant(at: index),
               FileManager.default.fileExists(atPath: AppleArtworkDisk.file(in: directory, key: entry.source,
                                                                            extension: "img").path) { continue }
            try? FileManager.default.removeItem(at: index)
        }
    }

    private func remember(_ value: Decoded, key: String, resource: AppleArtworkResource,
                          state: LoadedAppleArtwork.CacheState) -> Result {
        cache.insert(value, forKey: key, cost: value.cost)
        return result(value, resource: resource, state: state)
    }

    private func result(_ decoded: Decoded, resource: AppleArtworkResource, state: LoadedAppleArtwork.CacheState) -> Result {
        .image(.init(resource: resource, image: decoded.image, pixelWidth: decoded.width, pixelHeight: decoded.height,
                     verifiedAt: decoded.verifiedAt, cacheState: state, topBackground: decoded.topBackground))
    }

    func clearMemory() { cache.removeAll() }

    func diskBytes() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey],
                                                                 options: .skipsHiddenFiles)) ?? []
        return files.reduce(0) { bytes, file in
            bytes + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    func clearDiskCache() {
        cacheGeneration &+= 1
        clearMemory()
        failureBackoff.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    private nonisolated static func decode(_ data: Data, frame: AppleArtworkFrame,
                                          maxPixels: Int, verifiedAt: Date) -> Decoded? {
        guard !data.isEmpty, data.count <= 20 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(width), (1...8192).contains(height),
              abs(CGFloat(width) / CGFloat(height) / frame.aspectRatio - 1) < 0.03 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        return Decoded(image: image, width: cg.width, height: cg.height, cost: cg.bytesPerRow * cg.height,
                       verifiedAt: verifiedAt, topBackground: frame.aspectRatio < 0.95 ? sampleTopBackground(cg) : nil)
    }

    private nonisolated static func sampleTopBackground(_ image: CGImage) -> AppleArtworkColor? {
        let band = CGRect(x: 0, y: 0, width: image.width, height: max(1, image.height / 8))
        guard let edge = image.cropping(to: band), let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = 12
        var bytes = [UInt8](repeating: 0, count: width * 4)
        let rendered = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: sRGB,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(edge, in: CGRect(x: 0, y: 0, width: width, height: 1))
            return true
        }
        guard rendered else { return nil }
        let samples = stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0 + 3] >= 250 }
        guard !samples.isEmpty else { return nil }
        let red = samples.reduce(0) { $0 + Int(bytes[$1]) } / samples.count
        let green = samples.reduce(0) { $0 + Int(bytes[$1 + 1]) } / samples.count
        let blue = samples.reduce(0) { $0 + Int(bytes[$1 + 2]) } / samples.count
        return AppleArtworkColor(hex: String(format: "%02x%02x%02x", red, green, blue))
    }
}
