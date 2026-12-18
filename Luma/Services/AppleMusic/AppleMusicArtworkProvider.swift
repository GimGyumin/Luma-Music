// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import CryptoKit
import CoreGraphics
import Foundation
import ImageIO
import OSLog
import UIKit

nonisolated struct AppleAlbumMatch: Hashable, Sendable {
    let title: String
    let artist: String
    var edition: String?
    var year: Int?
    var originalYear: Int?
    var trackCount: Int?
    var musicBrainzID: String?
    var recordingCodes: [String] = []

    static func normalizedRecordingCodes(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.compactMap {
            let code = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "-", with: "").uppercased()
            guard code.range(of: #"^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$"#, options: .regularExpression) != nil,
                  seen.insert(code).inserted else { return nil }
            return code
        }
    }

    var searchTitle: String {
        guard let edition, !edition.isEmpty,
              !AppleMusicArtworkProvider.normalize(title).hasSuffix(AppleMusicArtworkProvider.normalize(edition)) else {
            return title
        }
        return "\(title) (\(edition))"
    }

    // Stores can omit a mastering label without changing the release title.
    // Deluxe, anniversary, live, remix and other edition markers still matter.
    var matchingTitles: Set<String> {
        let normalize = AppleMusicArtworkProvider.normalize
        let full = normalize(searchTitle)
        let base = Self.titleWithoutMasteringLabel(searchTitle)
        return base == full ? [full] : [full, base]
    }

    static func titleWithoutMasteringLabel(_ title: String) -> String {
        let normalize = AppleMusicArtworkProvider.normalize
        if let range = title.range(of: #"\s*(?:\(([^()]*)\)|\[([^\[\]]*)\]|\s[-–—]\s([^–—]*))\s*$"#,
                                   options: .regularExpression) {
            let suffix = normalize(String(title[range]))
            if isMasteringLabel(suffix) { return normalize(String(title[..<range.lowerBound])) }
        }
        return normalize(title)
    }

    private static func isMasteringLabel(_ edition: String) -> Bool {
        let words = edition.split(separator: " ")
        guard words.contains(where: { $0 == "remaster" || $0 == "remastered" }) else { return false }
        return words.allSatisfy { $0 == "remaster" || $0 == "remastered" || $0 == "edition" || $0.allSatisfy(\.isNumber) }
    }
}

/// Shares each request among its active callers. The last caller leaving cancels the underlying work.
actor AppleArtworkRequests<Key: Hashable & Sendable, Value: Sendable> {
    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
        var callers: [UUID: CheckedContinuation<Value?, Never>]
    }

    private var flights: [Key: Flight] = [:]

    func value(for key: Key, load: @escaping @Sendable () async -> Value?) async -> Value? {
        let caller = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }
                if flights[key] != nil {
                    flights[key]?.callers[caller] = continuation
                    return
                }
                let id = UUID()
                let task = Task {
                    let result = await load()
                    finish(key: key, id: id, result: result)
                }
                flights[key] = Flight(id: id, task: task, callers: [caller: continuation])
            }
        } onCancel: {
            Task { await self.cancel(key: key, caller: caller) }
        }
    }

    private func finish(key: Key, id: UUID, result: Value?) {
        guard let flight = flights[key], flight.id == id else { return }
        flights[key] = nil
        for caller in flight.callers.values { caller.resume(returning: result) }
    }

    private func cancel(key: Key, caller: UUID) {
        guard var flight = flights[key], let continuation = flight.callers.removeValue(forKey: caller) else { return }
        if flight.callers.isEmpty {
            flights[key] = nil
            flight.task.cancel()
        } else {
            flights[key] = flight
        }
        continuation.resume(returning: nil)
    }
}

nonisolated final class AppleArtworkHTTP: NSObject, URLSessionTaskDelegate, Sendable {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: configuration, delegate: AppleArtworkHTTP(), delegateQueue: nil)
    }()

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let url = request.url, url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil, let origin = task.originalRequest?.url else {
            completionHandler(nil)
            return
        }
        let allowed = AppleArtworkURLBuilder.isImageURL(origin)
            ? AppleArtworkURLBuilder.isImageURL(url) : url.host == origin.host
        completionHandler(allowed ? request : nil)
    }
}

nonisolated enum AppleArtworkNetworkAccess {
    static let lookupKey = "luma.appleMusic.artworkLookup"
    static let cellularMotionKey = "luma.appleMusic.motionOnCellular"
    static let lockScreenMotionKey = "luma.appleMusic.lockScreenMotion"
    /// Off until the listener turns it on: lookups send album and artist names
    /// to Apple and read Apple's public store pages.
    static let lookupByDefault = false

    static var allowsCellularMotion: Bool { UserDefaults.standard.bool(forKey: cellularMotionKey) }
    static var lockScreenDefault: Bool {
        UserDefaults.standard.object(forKey: MotionArtworkSelection.autoplayKey) as? Bool ?? true
    }
    static var lockScreenMotion: Bool {
        UserDefaults.standard.object(forKey: lockScreenMotionKey) as? Bool ?? lockScreenDefault
    }

    static var isEnabled: Bool {
        guard UserDefaults.standard.object(forKey: lookupKey) as? Bool ?? lookupByDefault else { return false }
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return !arguments.contains("--luma-ui-testing") || arguments.contains("--luma-live-artwork-test")
        #else
        return true
        #endif
    }
}

nonisolated enum AppleArtworkDisk {
    static func file(in directory: URL, key: String, extension fileExtension: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash).appendingPathExtension(fileExtension)
    }

    static func directory(_ name: String) -> URL {
        URL.cachesDirectory.appendingPathComponent(name, isDirectory: true)
    }

    @discardableResult static func save(_ data: Data, to file: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func artistIdentities() -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("AppleMusicArtistIdentities", isDirectory: true)
    }
}

actor AppleMusicArtworkProvider {
    static let shared = AppleMusicArtworkProvider()
    @MainActor private static var regionalAlbums: AppleMusicArtworkProvider?

    @MainActor static var albums: AppleMusicArtworkProvider {
        let preference = UserDefaults.standard.string(forKey: AppleMusicSettings.appleMusicStorefrontKey) ?? ""
        let country = preference.isEmpty ? Locale.current.region?.identifier ?? "us" : preference
        return provider(for: country.lowercased())
    }

    @MainActor static func provider(for storefront: String) -> AppleMusicArtworkProvider {
        guard storefront != "us", storefront.utf8.count == 2,
              storefront.utf8.allSatisfy({ (97...122).contains($0) }) else { return shared }
        if let regionalAlbums, regionalAlbums.storefront == storefront { return regionalAlbums }
        let provider = AppleMusicArtworkProvider(storefront: storefront)
        regionalAlbums = provider
        return provider
    }

    @MainActor static func clearArtworkCaches() async {
        let regional = regionalAlbums
        await shared.clearMetadataCache()
        await regional?.clearMetadataCache()
        await AppleImmersiveImageLoader.shared.clearDiskCache()
        await ExternalArtworkCache.appleCatalog.clearAll()
        await AppleMusicCatalogService.shared.clearMetadataCache()
        await DescriptionCache.shared.clearAppleEditorial()
        await MotionArtworkFileCache.shared.clear()
        if #available(iOS 26.0, *) { await LockScreenImmersiveArtwork.discardMotionFile() }
        await MotionArtworkDiskCache.shared.removeAll()
        LocalizedTitles.shared.clear()
    }

    private static let positiveTTL: TimeInterval = 7 * 24 * 60 * 60
    private static let negativeTTL: TimeInterval = 6 * 60 * 60
    private static let maxPageBytes = 3 * 1024 * 1024
    private static let albumParserRevision = 6

    nonisolated struct AlbumCandidate: Decodable, Sendable {
        let collectionId: Int?
        let collectionName: String?
        let artistName: String?
        let trackCount: Int?
        let releaseDate: String?
        var artistId: Int? = nil
    }

    private nonisolated struct SearchResponse<Item: Decodable>: Decodable { let results: [Item] }

    private nonisolated struct ArtistBinding: Codable {
        let catalogID: String
        let name: String
        let musicBrainzID: UUID?

        func matches(_ artist: AppleArtistMatch) -> Bool {
            guard AppleArtistMatch.isCatalogID(catalogID) else { return false }
            if let id = artist.musicBrainzID { return musicBrainzID == id }
            return name == AppleMusicArtworkProvider.normalize(artist.name)
        }
    }

    private nonisolated struct Entry: Codable, Sendable {
        let catalog: AppleArtworkCatalogEntry?
        let fetchedAt: Date
        let albumParserRevision: Int?
    }

    private enum Kind: String { case album, artist }

    private let session: URLSession
    nonisolated let storefront: String
    private let directory: URL
    private let albumMetadataDirectory: URL
    private let artistIdentityDirectory: URL
    private let requests = AppleArtworkRequests<String, AppleArtworkCatalogEntry>()
    private let artistRequests = AppleArtworkRequests<AppleArtistMatch, AppleArtworkCatalogEntry>()
    private let motionRequests = AppleArtworkRequests<String, [AppleArtworkKind: URL]>()
    private let editorialRequests = AppleArtworkRequests<String, String>()
    private var memory = CostBoundedCache<String, Entry>(countLimit: 192, costLimit: 192)
    private var savedAlbums = CostBoundedCache<String, Entry>(countLimit: 192, costLimit: 192)
    private var liveMotion = ExpiringBoundedCache<String, [AppleArtworkKind: URL]>(
        countLimit: 32, costLimit: 32, lifetime: 300
    )
    private var failureBackoff = ExpiringBoundedCache<String, Bool>(countLimit: 192, costLimit: 192, lifetime: 25)
    private var artistMisses = ExpiringBoundedCache<AppleArtistMatch, Bool>(countLimit: 64, costLimit: 64, lifetime: 60)
    private var cacheGeneration = 0

    init(session: URLSession = AppleArtworkHTTP.session, storefront: String = "us", directory: URL? = nil,
         artistIdentityDirectory: URL? = nil) {
        self.session = session
        self.storefront = storefront
        self.directory = directory ?? AppleArtworkDisk.directory("apple-music-artwork-metadata-v2")
        albumMetadataDirectory = directory?.appendingPathComponent("verified-album-metadata", isDirectory: true)
            ?? URL.applicationSupportDirectory.appendingPathComponent("AppleMusicAlbumMetadata", isDirectory: true)
        self.artistIdentityDirectory = artistIdentityDirectory
            ?? directory?.appendingPathComponent("artist-identities", isDirectory: true)
            ?? AppleArtworkDisk.artistIdentities()
    }

    func albumArtwork(
        match: AppleAlbumMatch, localIdentity: String, allowNetwork: Bool, forceRefresh: Bool = false,
        storefrontOnly: Bool = false
    ) async -> AppleArtworkCatalogEntry? {
        let title = Self.normalize(match.searchTitle)
        let artist = Self.normalize(match.artist)
        let canSearchByName = !title.isEmpty && !artist.isEmpty
        guard canSearchByName || !match.recordingCodes.isEmpty else {
            return localAlbumCatalog(localIdentity, allowLegacyStorefront: true)
        }
        let identity = "\(localIdentity)|\(title)|\(artist)"
        if !allowNetwork, let cached = localAlbumCatalog(localIdentity, allowLegacyStorefront: true) {
            return cached
        }
        var key = [identity, match.year.map(String.init) ?? "", match.originalYear.map(String.init) ?? "",
                   match.trackCount.map(String.init) ?? "",
                   match.musicBrainzID ?? ""].joined(separator: "|")
        if !match.recordingCodes.isEmpty { key += "|" + match.recordingCodes.joined(separator: ",") }
        // A storefront miss during background preparation must not suppress an interactive iTunes search.
        if storefrontOnly { key += "|storefront" }
        let catalog = await lookup(kind: .album, key: key, offlineIdentity: identity,
                            cachedAlbumIdentity: localIdentity, allowNetwork: allowNetwork,
                            forceRefresh: forceRefresh) { [self] in
            var recordingError: Error?
            do {
                if let id = try await AppleMusicCatalogService.shared.albumID(byRecordings: match, storefront: storefront) {
                    return id
                }
            } catch {
                try Task.checkCancellation()
                recordingError = error
            }
            guard canSearchByName else {
                if let recordingError { throw recordingError }
                return nil
            }
            // Search the localized album tiles, which also carry the credited artists and track count.
            // Some Apple Music releases are absent from the iTunes Store search index.
            for region in (storefront == "us" ? ["us"] : [storefront, "us"]) {
                do {
                    let candidates = try await storefrontAlbums(title: match.searchTitle, region: region)
                    if let id = Self.matchedAlbumID(match, candidates: candidates, allowsPartialAlbum: true) { return id }
                } catch {
                    try Task.checkCancellation()
                    recordingError = error
                }
            }
            if storefrontOnly {
                if let recordingError { throw recordingError }
                return nil
            }
            let data = try await search(term: "\(match.searchTitle) \(match.artist)", entity: "album")
            let candidates = try JSONDecoder().decode(SearchResponse<AlbumCandidate>.self, from: data).results
            if let id = Self.matchedAlbumID(match, candidates: candidates) { return id }
            let preferredTitle = AppleAlbumMatch.titleWithoutMasteringLabel(match.searchTitle)
            let byTitle = try await search(term: preferredTitle, entity: "album", attribute: "albumTerm")
            let titleCandidates = try JSONDecoder().decode(SearchResponse<AlbumCandidate>.self, from: byTitle).results
            if let id = Self.matchedAlbumID(match, candidates: candidates + titleCandidates) { return id }
            if let recordingError { throw recordingError }
            return nil
        }
        guard !Task.isCancelled else { return nil }
        return catalog ?? localAlbumCatalog(localIdentity, allowLegacyStorefront: true)
    }

    func loadPlaybackAlbumArtwork(
        match: AppleAlbumMatch?, localIdentity: String, order: [AppleArtworkKind],
        displayWidth: CGFloat, scale: CGFloat, allowNetwork: Bool
    ) async -> (image: LoadedAppleArtwork?, catalog: MotionArtworkCatalogID?) {
        let catalog: AppleArtworkCatalogEntry?
        if let match {
            catalog = await albumArtwork(match: match, localIdentity: localIdentity, allowNetwork: allowNetwork)
        } else {
            catalog = localAlbumCatalog(localIdentity, allowLegacyStorefront: !allowNetwork)
        }
        let image = await AppleImmersiveImageLoader.shared.firstImage(
            in: catalog, order: order, displayWidth: displayWidth, scale: scale, allowNetwork: allowNetwork
        ) {
            guard let match else { return nil }
            return await self.albumArtwork(match: match, localIdentity: localIdentity,
                                           allowNetwork: allowNetwork, forceRefresh: true)
        }
        let current = localAlbumCatalog(localIdentity, allowLegacyStorefront: !allowNetwork) ?? catalog
        return (image, current?.motionCatalog)
    }

    func albumPageArtwork(
        match: AppleAlbumMatch, localIdentity: String, order: [AppleArtworkKind],
        displayWidth: CGFloat, scale: CGFloat, allowNetwork: Bool
    ) async -> (image: LoadedAppleArtwork?, palette: AppleArtworkResource?, catalog: MotionArtworkCatalogID?) {
        let catalog = await albumArtwork(match: match, localIdentity: localIdentity, allowNetwork: allowNetwork)
            ?? localAlbumCatalog(localIdentity, allowLegacyStorefront: true)
        let image = await AppleImmersiveImageLoader.shared.firstImage(
            in: catalog, order: order, displayWidth: displayWidth, scale: scale, allowNetwork: allowNetwork
        ) {
            await self.albumArtwork(match: match, localIdentity: localIdentity,
                                    allowNetwork: allowNetwork, forceRefresh: true)
        }
        var current = localAlbumCatalog(localIdentity, allowLegacyStorefront: true)
            ?? catalog ?? AppleArtworkCatalogEntry(resources: [:])
        if let catalog { current.retainAlbumMetadata(from: catalog) }
        return (image, current.albumThemeResource(displayed: image?.resource), current.motionCatalog)
    }

    /// Fetch an explicitly localized public page without replacing the cached artwork palette.
    func albumEditorialNotes(id: String, language: AppLanguage) async -> String? {
        let key = "editorial|\(id)|\(language.code)"
        return await editorialRequests.value(for: key) { [self] in
            guard let html = try? await fetchPage(kind: .album, id: id, language: language.editorialLocale) else { return nil }
            return try? AppleMusicArtworkParser.album(fromHTML: html, expectedID: id, storefront: storefront).editorialNotes
        }
    }

    func artistArtwork(
        match: AppleArtistMatch, allowNetwork: Bool, forceRefresh: Bool = false,
        musicBrainz: @escaping @Sendable (UUID) async -> AppleArtistMatch.MusicBrainzEvidence?
    ) async -> AppleArtworkCatalogEntry? {
        let name = Self.normalize(match.name)
        guard !name.isEmpty else { return nil }
        let file = AppleArtworkDisk.file(in: artistIdentityDirectory, key: "\(storefront)|\(match.localIdentity)",
                                         extension: "json")
        if let bytes = try? Data(contentsOf: file),
           let binding = try? JSONDecoder().decode(ArtistBinding.self, from: bytes), binding.matches(match) {
            return await artistCatalog(id: binding.catalogID, allowNetwork: allowNetwork, forceRefresh: forceRefresh)
        }
        guard allowNetwork, artistMisses.value(forKey: match) == nil else { return nil }
        return await artistRequests.value(for: match) { [self] in
            await bindArtist(match, name: name, file: file, musicBrainz: musicBrainz)
        }
    }

    func motionURLs(for selection: MotionArtworkSelection) async -> [URL] {
        guard AppleArtworkNetworkAccess.isEnabled else { return [] }
        if selection.catalog.storefront != storefront {
            let region = await Self.provider(for: selection.catalog.storefront)
            guard region.storefront == selection.catalog.storefront else { return [] }
            return await region.motionURLs(for: selection)
        }
        let kind: Kind = selection.isArtist ? .artist : .album
        let id = selection.catalog.id
        let key = "\(kind.rawValue)|\(id)"
        let urls: [AppleArtworkKind: URL]
        if let cached = liveMotion.value(forKey: key) {
            urls = cached
        } else {
            let backoffKey = "motion|\(key)"
            guard failureBackoff.value(forKey: backoffKey) == nil else { return [] }
            urls = await motionRequests.value(for: key) { [self] in
                await loadMotionCatalog(kind: kind, id: id, backoffKey: backoffKey)
            } ?? [:]
        }
        return selection.order.compactMap { urls[$0] }
    }

    private func loadMotionCatalog(kind: Kind, id: String, backoffKey: String) async -> [AppleArtworkKind: URL]? {
        do {
            return try await fetchCatalog(kind: kind, id: id).motionURLs
        } catch {
            guard !Task.isCancelled else { return nil }
            failureBackoff.insert(true, forKey: backoffKey, cost: 1)
            let log = Logger(subsystem: "app.luma", category: "MotionArtwork")
            log.debug("Motion artwork catalog lookup failed, code \((error as NSError).code, privacy: .public)")
            return nil
        }
    }

    private func artistCatalog(id: String, allowNetwork: Bool, forceRefresh: Bool = false) async -> AppleArtworkCatalogEntry? {
        await lookup(kind: .artist, key: "id|\(id)", allowNetwork: allowNetwork, forceRefresh: forceRefresh) { id }
    }

    private func bindArtist(
        _ match: AppleArtistMatch, name: String, file: URL,
        musicBrainz: @Sendable (UUID) async -> AppleArtistMatch.MusicBrainzEvidence?
    ) async -> AppleArtworkCatalogEntry? {
        var evidence: AppleArtistMatch.MusicBrainzEvidence?
        if let id = match.musicBrainzID { evidence = await musicBrainz(id) }
        let catalogID: String?
        if let linkedID = evidence?.appleArtistID, AppleArtistMatch.isCatalogID(linkedID) {
            catalogID = linkedID
        } else {
            catalogID = try? await resolveArtistByReleases(match, aliases: evidence?.names ?? [])
        }
        guard !Task.isCancelled else { return nil }
        guard let catalogID else {
            artistMisses.insert(true, forKey: match, cost: 1)
            return nil
        }
        guard let catalog = await artistCatalog(id: catalogID, allowNetwork: true), !Task.isCancelled else { return nil }
        let binding = ArtistBinding(catalogID: catalogID, name: name, musicBrainzID: match.musicBrainzID)
        if let bytes = try? JSONEncoder().encode(binding) { AppleArtworkDisk.save(bytes, to: file) }
        let chartKey = "\(storefront)|artist|\(name)"
        // Chart ranking has a separate, name-based index. Never replace a different artist's chart.
        if let old = cachedEntry(key: chartKey)?.catalog,
           let oldID = old.resources.values.first?.catalogID, oldID != catalogID {
            store(Entry(catalog: nil, fetchedAt: .distantFuture, albumParserRevision: nil), key: chartKey)
        } else if cachedEntry(key: chartKey)?.fetchedAt != .distantFuture {
            store(Entry(catalog: catalog, fetchedAt: .now, albumParserRevision: nil), key: chartKey)
        }
        return catalog
    }

    private func resolveArtistByReleases(_ match: AppleArtistMatch, aliases: [String]) async throws -> String? {
        let names = Set(([match.name] + aliases).map(Self.normalize).filter { !$0.isEmpty })
        var usedTitles = Set<String>()
        let releases = match.albums.filter {
            names.contains(Self.normalize($0.artist))
                && usedTitles.insert(AppleAlbumMatch.titleWithoutMasteringLabel($0.searchTitle)).inserted
        }.prefix(3)
        var matches: [String: Set<String>] = [:]
        for release in releases {
            try Task.checkCancellation()
            let data = try await search(term: "\(release.artist) \(release.searchTitle)", entity: "album")
            let candidates = try JSONDecoder().decode(SearchResponse<AlbumCandidate>.self, from: data).results
            var evidence = Self.artistReleaseEvidence(release, names: names, candidates: candidates)
            if evidence.isEmpty, names.count > 1 {
                let localized = try await search(term: release.searchTitle, entity: "album")
                let candidates = try JSONDecoder().decode(SearchResponse<AlbumCandidate>.self, from: localized).results
                evidence = Self.artistReleaseEvidence(release, names: names, candidates: candidates)
            }
            for (id, title) in evidence {
                matches[id, default: []].insert(title)
            }
        }
        guard let bestCount = matches.values.map(\.count).max() else { return nil }
        let best = matches.filter { $0.value.count == bestCount }
        if bestCount >= 2 { return best.count == 1 ? best.keys.first : nil }

        // One release alone can belong to a namesake. Verify a track on that same release.
        guard best.count == 1, let (id, albums) = best.first,
              match.tracks.contains(where: { albums.contains(AppleAlbumMatch.titleWithoutMasteringLabel($0.album)) }),
              let chart = await artistCatalog(id: id, allowNetwork: true)?.chartTracks else { return nil }
        let hasTrack = match.tracks.contains { track in
            albums.contains(AppleAlbumMatch.titleWithoutMasteringLabel(track.album))
                && chart.contains { AppleArtistMatch.matchedChartTrack(track, chart: $0) }
        }
        return hasTrack ? id : nil
    }

    nonisolated static func artistReleaseEvidence(
        _ release: AppleAlbumMatch, names: Set<String>, candidates: [AlbumCandidate]
    ) -> [(id: String, title: String)] {
        let eligible = candidates.filter {
            guard let id = $0.artistId, id > 0, let artist = $0.artistName else { return false }
            return names.contains(normalize(artist))
        }
        let grouped = Dictionary(grouping: eligible, by: \.artistId)
        return grouped.compactMap { artistID, releases in
            guard let artistID else { return nil }
            // Match each known spelling independently when a catalog ID has localized credits.
            for spelling in Set(releases.compactMap(\.artistName)) {
                let matchingRelease = AppleAlbumMatch(title: release.title, artist: spelling, edition: release.edition,
                                                      year: release.year, originalYear: release.originalYear,
                                                      trackCount: release.trackCount, musicBrainzID: release.musicBrainzID)
                if matchedAlbumID(matchingRelease, candidates: releases) != nil {
                    return (String(artistID), AppleAlbumMatch.titleWithoutMasteringLabel(release.searchTitle))
                }
            }
            return nil
        }
    }

    /// Consult artist pages already fetched by the artwork service. Never performs a search or HTTP request.
    func cachedTopSongs(artists: [String]) -> [String: [AppleArtworkCatalogEntry.ChartTrack]] {
        var result: [String: [AppleArtworkCatalogEntry.ChartTrack]] = [:]
        for artist in artists {
            let name = Self.normalize(artist)
            if let entry = cachedEntry(key: "\(storefront)|artist|\(name)"),
               Date.now.timeIntervalSince(entry.fetchedAt) < Self.positiveTTL {
                result[name] = entry.catalog?.chartTracks
            }
        }
        return result
    }

    private func localAlbumCatalog(_ identity: String, allowLegacyStorefront: Bool) -> AppleArtworkCatalogEntry? {
        if let catalog = savedAlbumEntry(key: cachedAlbumKey(identity))?.catalog { return catalog }
        // Earlier releases wrote all album entries using the US storefront.
        guard allowLegacyStorefront, storefront != "us" else { return nil }
        return savedAlbumEntry(key: "us|album|local|\(identity)")?.catalog
    }

    private func savedAlbumEntry(key: String) -> Entry? {
        if let saved = savedAlbums.value(forKey: key) { return saved }
        let file = AppleArtworkDisk.file(in: albumMetadataDirectory, key: key, extension: "json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Entry.self, from: data) {
            savedAlbums.insert(saved, forKey: key, cost: 1)
            return saved
        }
        // Promote existing cache entries on read so a later cache cleanup cannot erase the palette.
        if let old = cachedEntry(key: key), old.catalog != nil {
            saveAlbumEntry(old, key: key)
            return old
        }
        return nil
    }

    private func saveAlbumEntry(_ entry: Entry, key: String) {
        guard let data = try? JSONEncoder().encode(entry) else { return }
        savedAlbums.insert(entry, forKey: key, cost: 1)
        AppleArtworkDisk.save(data, to: AppleArtworkDisk.file(in: albumMetadataDirectory, key: key, extension: "json"))
    }

    private func cachedAlbumKey(_ localIdentity: String) -> String {
        "\(storefront)|album|local|\(localIdentity)"
    }

    private func lookup(
        kind: Kind, key: String, offlineIdentity: String? = nil, cachedAlbumIdentity: String? = nil,
        allowNetwork: Bool, forceRefresh: Bool,
        resolveID: @escaping @Sendable () async throws -> String?
    ) async -> AppleArtworkCatalogEntry? {
        let scoped = "\(storefront)|\(kind.rawValue)|\(key)"
        let offlineKey = offlineIdentity.map { "\(storefront)|\(kind.rawValue)|offline|\($0)" }
        let localKey = cachedAlbumIdentity.map(cachedAlbumKey)
        let flightKey = "\(scoped)|\(allowNetwork)|\(forceRefresh)"
        return await requests.value(for: flightKey) { [self] in
            await load(kind: kind, key: scoped, offlineKey: offlineKey, localKey: localKey, allowNetwork: allowNetwork,
                       forceRefresh: forceRefresh, resolveID: resolveID)
        }
    }

    private func load(
        kind: Kind, key: String, offlineKey: String?, localKey: String?, allowNetwork: Bool, forceRefresh: Bool,
        resolveID: @Sendable () async throws -> String?
    ) async -> AppleArtworkCatalogEntry? {
        let generation = cacheGeneration
        let cached = cachedEntry(key: key)
        let saved = localKey.flatMap { savedAlbumEntry(key: $0) }
        if !allowNetwork || !AppleArtworkNetworkAccess.isEnabled {
            if let catalog = cached?.catalog ?? saved?.catalog { return catalog }
            return offlineKey.flatMap { cachedEntry(key: $0)?.catalog }
        }
        if !forceRefresh, let cached = cached ?? saved,
           kind != .album || cached.albumParserRevision == Self.albumParserRevision,
           kind != .artist || cached.catalog == nil || cached.catalog?.artistShelves != nil {
            let hasArtwork = switch kind {
            case .album: cached.catalog?.resources.isEmpty == false
            case .artist: cached.catalog?.resources.isEmpty == false
            }
            let ttl = hasArtwork ? Self.positiveTTL : Self.negativeTTL
            if Date().timeIntervalSince(cached.fetchedAt) < ttl { return cached.catalog ?? saved?.catalog }
        }
        if !forceRefresh, failureBackoff.value(forKey: key) != nil { return cached?.catalog ?? saved?.catalog }

        do {
            let catalog: AppleArtworkCatalogEntry?
            if let id = try await resolveID() {
                try Task.checkCancellation()
                guard generation == cacheGeneration else { return nil }
                let releaseKey = "\(storefront)|album|catalog|\(id)"
                let release = kind == .album ? savedAlbumEntry(key: releaseKey) : nil
                var entry: AppleArtworkCatalogEntry
                if !forceRefresh, let release, let saved = release.catalog,
                   release.albumParserRevision == Self.albumParserRevision,
                   saved.albumThemeResource(displayed: nil) != nil,
                   Date().timeIntervalSince(release.fetchedAt) < Self.positiveTTL {
                    entry = saved
                } else {
                    entry = try await fetchCatalog(kind: kind, id: id)
                    guard generation == cacheGeneration else { return nil }
                    entry.motionURLs.removeAll()
                }
                if kind == .album {
                    let previous = localKey.flatMap { savedAlbumEntry(key: $0)?.catalog } ?? cached?.catalog
                    if let sharedRelease = release?.catalog { entry.retainAlbumMetadata(from: sharedRelease) }
                    if let previous { entry.retainAlbumMetadata(from: previous) }
                    if entry.albumThemeResource(displayed: nil) == nil,
                       let previous, previous.albumThemeResource(displayed: nil) != nil {
                        // A candidate with no usable palette must not displace the last verified palette.
                        failureBackoff.insert(true, forKey: key, cost: 1)
                        return previous
                    }
                    if release?.catalog != entry {
                        saveAlbumEntry(.init(catalog: entry, fetchedAt: .now,
                                             albumParserRevision: Self.albumParserRevision), key: releaseKey)
                    }
                }
                catalog = entry
            } else {
                catalog = nil
            }
            try Task.checkCancellation()
            let entry = Entry(catalog: catalog, fetchedAt: .now, albumParserRevision: kind == .album ? Self.albumParserRevision : nil)
            store(entry, key: key)
            // A sparse index lookup can miss after the full track list already identified the album.
            // Keep that verified binding available offline; negative TTLs belong to the exact query.
            if catalog != nil {
                if let offlineKey { store(entry, key: offlineKey) }
                if let localKey {
                    store(entry, key: localKey)
                    saveAlbumEntry(entry, key: localKey)
                }
            }
            return catalog ?? saved?.catalog
        } catch {
            guard !Task.isCancelled else { return nil }
            failureBackoff.insert(true, forKey: key, cost: 1)
            return saved?.catalog ?? (forceRefresh ? nil : cached?.catalog)
        }
    }

    func localizedRelease(catalogID: String, language: String) async throws -> AppleLocalizedRelease {
        let html = try await fetchPage(kind: .album, id: catalogID, language: language)
        return try AppleMusicArtworkParser.localizedRelease(fromHTML: html, expectedID: catalogID)
    }

    private func fetchCatalog(kind: Kind, id: String) async throws -> AppleArtworkCatalogEntry {
        let html = try await fetchPage(kind: kind, id: id)
        let catalog = switch kind {
        case .album: try AppleMusicArtworkParser.album(fromHTML: html, expectedID: id, storefront: storefront)
        case .artist: try AppleMusicArtworkParser.artist(fromHTML: html, expectedID: id, storefront: storefront)
        }
        try Task.checkCancellation()
        liveMotion.insert(catalog.motionURLs, forKey: "\(kind.rawValue)|\(id)", cost: 1)
        return catalog
    }

    private func cachedEntry(key: String) -> Entry? {
        if let entry = memory.value(forKey: key) { return entry }
        let file = AppleArtworkDisk.file(in: directory, key: key, extension: "json")
        guard let data = try? Data(contentsOf: file),
              let entry = try? JSONDecoder().decode(Entry.self, from: data) else { return nil }
        memory.insert(entry, forKey: key, cost: 1)
        return entry
    }

    private func store(_ entry: Entry, key: String) {
        memory.insert(entry, forKey: key, cost: 1)
        guard let data = try? JSONEncoder().encode(entry) else { return }
        AppleArtworkDisk.save(data, to: AppleArtworkDisk.file(in: directory, key: key, extension: "json"))
    }

    private func storefrontAlbums(title: String, region: String) async throws -> [AlbumCandidate] {
        var url = URLComponents(string: "https://music.apple.com")!
        url.path = "/\(region)/search"
        url.queryItems = [.init(name: "term", value: title)]
        let bytes = try await fetch(url.url!, host: "music.apple.com", accept: "text/html")
        guard let html = String(data: bytes, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        return try Self.storefrontCandidates(fromHTML: html)
    }

    nonisolated static func storefrontCandidates(fromHTML html: String) throws -> [AlbumCandidate] {
        let bytes = try AppleMusicArtworkParser.serializedJSON(fromHTML: html)
        let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any]
        let pages = root?["data"] as? [[String: Any]] ?? []
        var candidates: [AlbumCandidate] = []
        for page in pages {
            guard let data = page["data"] as? [String: Any], data["term"] is String,
                  let sections = data["sections"] as? [[String: Any]] else { continue }
            for item in sections.flatMap({ $0["items"] as? [[String: Any]] ?? [] }) {
                guard let descriptor = item["contentDescriptor"] as? [String: Any],
                      descriptor["kind"] as? String == "album",
                      let identifiers = descriptor["identifiers"] as? [String: Any],
                      let id = Int(String(describing: identifiers["storeAdamID"] ?? "")),
                      let title = (item["titleLinks"] as? [[String: Any]])?.first?["title"] as? String,
                      let credits = item["subtitleLinks"] as? [[String: Any]] else { continue }
                candidates.append(.init(collectionId: id, collectionName: title,
                                        artistName: credits.compactMap { $0["title"] as? String }.joined(separator: " & "),
                                        trackCount: item["trackCount"] as? Int, releaseDate: nil))
            }
        }
        return candidates
    }

    private func search(term: String, entity: String, attribute: String? = nil) async throws -> Data {
        var url = URLComponents(string: "https://itunes.apple.com/search")!
        url.queryItems = [
            .init(name: "term", value: term), .init(name: "entity", value: entity),
            .init(name: "country", value: storefront), .init(name: "limit", value: "25"),
        ]
        if let attribute { url.queryItems?.append(.init(name: "attribute", value: attribute)) }
        return try await fetch(url.url!, host: "itunes.apple.com", accept: "application/json")
    }

    private func fetchPage(kind: Kind, id: String, language: String? = nil) async throws -> String {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw URLError(.badURL) }
        var url = URLComponents(string: "https://music.apple.com")!
        url.path = "/\(storefront)/\(kind.rawValue)/\(id)"
        if let language = language ?? (kind == .artist ? "en-US" : nil) {
            url.queryItems = [.init(name: "l", value: language)]
        }
        let data = try await fetch(url.url!, host: "music.apple.com", accept: "text/html")
        guard let html = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        return html
    }

    private func fetch(_ url: URL, host: String, accept: String) async throws -> Data {
        guard AppleArtworkNetworkAccess.isEnabled else { throw URLError(.cancelled) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.allowsConstrainedNetworkAccess = false
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.host == host,
              !data.isEmpty, data.count <= Self.maxPageBytes else { throw URLError(.badServerResponse) }
        return data
    }

    private func clearMetadataCache() {
        cacheGeneration &+= 1
        memory.removeAll()
        savedAlbums.removeAll()
        liveMotion.removeAll()
        failureBackoff.removeAll()
        artistMisses.removeAll()
        for location in [directory, albumMetadataDirectory, artistIdentityDirectory] {
            try? FileManager.default.removeItem(at: location)
        }
    }

    nonisolated static func matchedAlbumID(
        _ match: AppleAlbumMatch, candidates: [AlbumCandidate], allowsPartialAlbum: Bool = false
    ) -> String? {
        let titles = match.matchingTitles
        let exactTitle = normalize(match.searchTitle)
        let artist = normalize(match.artist)
        guard !titles.contains(""), !artist.isEmpty else { return nil }
        let years = Set([match.year, match.originalYear].compactMap { $0 }.filter { (1000...3000).contains($0) })
        let ranked = candidates.compactMap { candidate -> (id: Int, score: Int)? in
            let name = candidate.collectionName ?? ""
            let remoteTitle = normalize(name)
            let base = AppleAlbumMatch.titleWithoutMasteringLabel(name)
            guard let id = candidate.collectionId, titles.contains(remoteTitle) || exactTitle == base,
                  normalize(candidate.artistName ?? "") == artist else { return nil }

            let remoteYear = candidate.releaseDate.flatMap { Int($0.prefix(4)) }
            let yearDistance = remoteYear.flatMap { year in years.map { abs($0 - year) }.min() }
            let trackDifference = match.trackCount.flatMap { count in
                candidate.trackCount.map { abs(count - $0) }
            }
            let exactCount = trackDifference == 0
            let exactYear = yearDistance == 0
            if let yearDistance, yearDistance > 1 { return nil }
            if let trackDifference, trackDifference != 0,
               !(exactYear && trackDifference <= 2) { return nil }
            guard exactYear || (exactCount && (yearDistance == nil || yearDistance == 1)) else { return nil }

            let titleScore = remoteTitle == exactTitle ? 1 : 0
            let countScore = exactCount ? 4 : 0
            let yearScore = exactYear ? 2 : 0
            return (id, countScore + yearScore + titleScore)
        }
        guard let best = ranked.map(\.score).max() else {
            guard allowsPartialAlbum, let localCount = match.trackCount, localCount > 0 else { return nil }
            let matching = candidates.filter {
                normalize($0.collectionName ?? "") == exactTitle && normalize($0.artistName ?? "") == artist
            }
            let ids = Set(matching.compactMap(\.collectionId))
            guard ids.count == 1, matching.contains(where: { ($0.trackCount ?? 0) > localCount }) else { return nil }
            return ids.first.map(String.init)
        }
        let ids = Set(ranked.filter { $0.score == best }.map(\.id))
        return ids.count == 1 ? ids.first.map(String.init) : nil
    }

    nonisolated static func normalize(_ value: String) -> String {
        let folded = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
