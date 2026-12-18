// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

@Observable
@MainActor
final class AlbumDetailViewModel {
    var albumName = ""
    var artistName: String?
    var year: Int?
    var genre: String?
    var releaseDate: ItemDate? = nil
    var recordLabels: [String] = []
    /// Copyright / ℗ text carried in a track's ID3 `comment` tag when the server does not
    /// expose an album-level `recordLabels`/copyright field.
    var trackCopyright: String? = nil
    var albumDescription: String? = nil
    nonisolated struct EditorialTranslation: Hashable, Sendable {
        let text: String
        let albumIdentity: String
        let language: AppLanguage
        let generation: Int
    }
    private(set) var editorialTranslation: EditorialTranslation?
    var totalDurationSeconds: Int = 0
    var songCount = 0
    var coverArtId: String?
    var artistId: String?
    var songs = [DisplayableSong]()
    private var localAtmosIDs: Set<String> = []
    @ObservationIgnored private var localAtmosCheck = 0
    /// Album headers call audio quality and Atmos-ID helpers from multiple body
    /// sections. Cache the per-song preferred variants until the displayed song
    /// list changes, instead of resolving every song on every render.
    @ObservationIgnored private var cachedAtmosSignature: [String] = []
    @ObservationIgnored private var cachedAtmosAlternatives: [DisplayableSong] = []
    @ObservationIgnored private var cachedAtmosServerId: UUID?
    @ObservationIgnored private var cachedAtmosRevision: Int = -1

    var audioQualities: [AudioQualityKind] { audioQualities(for: songs) }

    // The album badge describes available formats independently of the playback toggle.
    func audioQualities(for displayedSongs: [DisplayableSong]) -> [AudioQualityKind] {
        guard let serverId = serverState.activeServer?.id else {
            return AudioQualityClassifier.albumQualities(in: displayedSongs)
        }
        let canStream = serverState.isOnline
            && streamingSettings?.allowsRemoteDolbyAtmos(isCellular: serverState.isCellularConnection) == true
        let alternatives = resolvedAtmosVariants(among: displayedSongs, on: serverId)
            .filter { canStream || localAtmosIDs.contains($0.id) }
        return AudioQualityClassifier.albumQualities(in: displayedSongs + alternatives)
    }
    func atmosAlternativeIDs(for displayedSongs: [DisplayableSong]) -> [String] {
        guard let activeServerID = serverState.activeServer?.id else { return [] }
        let uniqueIDs = Set(resolvedAtmosVariants(among: displayedSongs, on: activeServerID).lazy.map(\.id))
        return uniqueIDs.sorted()
    }

    private func resolvedAtmosVariants(among displayedSongs: [DisplayableSong], on serverId: UUID) -> [DisplayableSong] {
        let signature = displayedSongs.map(\.id)
        let revision = libraryIndex?.atmosSelectionRevisionToken ?? 0
        if signature == cachedAtmosSignature, serverId == cachedAtmosServerId,
           revision == cachedAtmosRevision {
            return cachedAtmosAlternatives
        }
        let alternatives = displayedSongs.compactMap {
            libraryIndex?.preferredAtmosSong(for: $0, serverId: serverId)
        }
        cachedAtmosSignature = signature
        cachedAtmosAlternatives = alternatives
        cachedAtmosServerId = serverId
        cachedAtmosRevision = revision
        return alternatives
    }

    /// A new album payload can change variant metadata without changing song IDs.
    /// Drop the cache at payload boundaries so the next header read resolves it again.
    private func invalidateAtmosAlternatives() {
        cachedAtmosSignature = []
        cachedAtmosAlternatives = []
        cachedAtmosServerId = nil
        cachedAtmosRevision = -1
    }

    func refreshLocalAtmosAvailability(for displayedSongs: [DisplayableSong]) async {
        localAtmosCheck &+= 1
        let check = localAtmosCheck
        guard !presentationSuspended, let serverId = serverState.activeServer?.id else { return }
        let revision = serverState.accountRevision
        let ids = atmosAlternativeIDs(for: displayedSongs)
        var available: Set<String> = []
        for id in ids {
            if await downloadService.downloadedOriginalURL(forSongId: id, serverId: serverId) != nil {
                available.insert(id)
            }
            guard check == localAtmosCheck, !Task.isCancelled else { return }
        }
        guard check == localAtmosCheck, !Task.isCancelled, !presentationSuspended,
              serverState.activeServer?.id == serverId, serverState.accountRevision == revision else { return }
        localAtmosIDs = available
    }

    /// Other editions of this album (remasters / anniversary / deluxe), same artist.
    var otherAlbumVersions: [AlbumID3] = []
    /// Other albums by the same artist (excludes the current album and `otherAlbumVersions`).
    var moreAlbumsByArtist: [AlbumID3] = []
    var isLoadingMoreAlbums = false
    var isOffline = false
    var isLoading: Bool = true
    /// Core album metadata and tracks are ready to render. Secondary description,
    /// label and "more by" enrichment may continue after this becomes true.
    var isPrimaryContentReady = false
    /// Why the page has nothing to show. Set when a load ends, and kept while the next one
    /// runs, so a retry does not flash an empty album.
    private(set) var loadFailure: UserFacingError?
    /// The account whose server supplied the shown tracks. Nil for a downloaded copy.
    @ObservationIgnored private var serverContentIdentity: ServerRequestIdentity?
    var error: UserFacingError?
    var isDownloadingAlbum: Bool = false
    private(set) var submittedAlbumDownload = false
    var downloadingIds = Set<String>()

    private var albumPayload: AlbumID3?
    var displayAlbumID: String { albumPayload?.id ?? libraryIndex?.primaryAlbumID(for: requestedAlbumID) ?? requestedAlbumID }

    private(set) var appleArtworkMatch: AppleAlbumMatch?
    private let requestedAlbumID: String
    private let libraryService: any LibraryServiceProtocol
    private let downloadService: any DownloadServiceProtocol
    private let toastService: ToastService
    private let serverState: ServerState
    private let libraryIndex: LibraryIndexService?
    private let streamingSettings: StreamingSettings?
    nonisolated struct LoadKey: Equatable, Sendable {
        let identity: ServerRequestIdentity?
        let networkAvailable: Bool
        let isReachable: Bool
        let language: AppLanguage

        @MainActor init(_ state: ServerState) {
            identity = state.activeServer.flatMap { try? state.requestIdentity(for: $0.id) }
            networkAvailable = state.isOnline
            isReachable = state.isServerReachable
            language = AppLanguage.current
        }
    }

    @ObservationIgnored private var downloadBadgeRevision = 0
    @ObservationIgnored private var activeLoadKey: LoadKey?
    @ObservationIgnored private var completedLoadKey: LoadKey?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var needsPresentationReload = false
    @ObservationIgnored private var presentationSuspended = false
    var acceptsPresentationUpdates: Bool { !presentationSuspended }

    /// Called at willDisappear, before the zoom snapshot is taken. Do not publish
    /// loading flags here: leave the outgoing image exactly as it was.
    func suspendPendingLoad() {
        presentationSuspended = true
        needsPresentationReload = needsPresentationReload || activeLoadKey != nil || editorialTranslation != nil
        activeLoadKey = nil
        loadGeneration &+= 1
    }

    func resumePendingLoadIfNeeded() async {
        guard !Task.isCancelled else { return }
        presentationSuspended = false
        if needsPresentationReload {
            await load()
        } else {
            await loadIfNeeded()
        }
    }

    init(
        albumId: String,
        libraryService: any LibraryServiceProtocol,
        downloadService: any DownloadServiceProtocol,
        toastService: ToastService,
        serverState: ServerState,
        libraryIndex: LibraryIndexService? = nil,
        streamingSettings: StreamingSettings? = nil
    ) {
        requestedAlbumID = albumId
        self.libraryService = libraryService
        self.downloadService = downloadService
        self.toastService = toastService
        self.serverState = serverState
        self.libraryIndex = libraryIndex
        self.streamingSettings = streamingSettings
    }

    func loadIfNeeded() async {
        let key = LoadKey(serverState)
        guard key != completedLoadKey else { return }
        await load()
    }

    func load() async {
        let key = LoadKey(serverState)
        guard !Task.isCancelled, !presentationSuspended, activeLoadKey != key else { return }
        needsPresentationReload = false
        activeLoadKey = key
        completedLoadKey = nil
        let generation = loadGeneration + 1
        loadGeneration = generation
        editorialTranslation = nil
        isLoading = true
        error = nil
        defer {
            if generation == loadGeneration {
                activeLoadKey = nil
                isLoading = false
                if !Task.isCancelled { loadFailure = currentLoadFailure(key) }
                if !Task.isCancelled, key == LoadKey(serverState), isPrimaryContentReady, error == nil,
                   !key.networkAvailable || !key.isReachable || !isOffline {
                    completedLoadKey = key
                }
            }
        }

        if key.networkAvailable && key.isReachable {
            await loadFromAPI(generation: generation, key: key)
        } else {
            isOffline = true
            if showsServerContent(for: key), let serverID = key.identity?.serverID {
                // The album is already open: keep its track list and only dim what the
                // device cannot play, instead of dropping those rows.
                await refreshDownloadBadges(serverId: serverID, generation: generation, key: key)
            } else {
                // No download while offline is an empty library result, not an API failure.
                await loadFromLocal(generation: generation, key: key)
            }
        }

        guard isCurrentLoad(generation, key: key) else { return }
        isLoading = false
        let badgeRevision = downloadBadgeRevision
        let downloading = await downloadService.isDownloadingAlbum(displayAlbumID)
        guard isCurrentLoad(generation, key: key), badgeRevision == downloadBadgeRevision else { return }
        isDownloadingAlbum = downloading
    }

    private func showsServerContent(for key: LoadKey) -> Bool {
        !songs.isEmpty && serverContentIdentity != nil && serverContentIdentity == key.identity
    }

    private func currentLoadFailure(_ key: LoadKey) -> UserFacingError? {
        guard songs.isEmpty, !isPrimaryContentReady else { return nil }
        if let error { return error }
        guard isOffline else { return nil }
        return key.networkAvailable ? .serverUnreachable : .noNetwork
    }

    private func isCurrentLoad(_ generation: Int, key: LoadKey) -> Bool {
        generation == loadGeneration && !Task.isCancelled && key == LoadKey(serverState)
    }

    private func loadFromAPI(generation: Int, key: LoadKey) async {
        do {
            guard let serverId = key.identity?.serverID else { throw LumaError.serverNotConfigured }

            // Publish the base album before the display-composition pass. `displayAlbum`
            // also resolves the artist and every paired Atmos album, which is useful but
            // must not gate the first track list (and the page transition/lyrics clock)
            // behind an otherwise unrelated network waterfall.
            let baseAlbum = try await libraryService.album(id: requestedAlbumID)
            guard isCurrentLoad(generation, key: key) else { return }
            // Empty-success guard: behind a captive proxy / Cloudflare-WARP edge the server
            // is reachable but answers 200 with no songs. That never throws, so the catch
            // below can't help — treat an empty result exactly like a failure and prefer the
            // downloaded copy before clobbering the UI with an empty state.
            if (baseAlbum.song ?? []).isEmpty, await loadFromLocal(generation: generation, key: key) { return }
            guard isCurrentLoad(generation, key: key) else { return }
            try await applyAlbumPayload(baseAlbum, generation: generation, key: key, keepsPlaybackAlternatives: true)
            guard isCurrentLoad(generation, key: key) else { return }

            // Enrich with variant-exclusive tracks after the base page is on screen.
            // The cache makes the repeated `album(id:)` lookup cheap; only the artist
            // and variant requests remain, and they no longer delay the first frame.
            // A normal album with no known Atmos sibling skips the artist round trip
            // entirely; the local index already tells us whether composition is useful.
            let indexedVariants = libraryIndex?.variantAlbums(for: baseAlbum) ?? []
            let shouldResolveVariants = AtmosAlbumPolicy.isAtmos(baseAlbum.name)
                || !indexedVariants.isEmpty
            if shouldResolveVariants, baseAlbum.artistId != nil,
               let displayAlbum = try? await libraryService.displayAlbum(id: requestedAlbumID),
               isCurrentLoad(generation, key: key),
               !hasSameTrackList(displayAlbum, baseAlbum) {
                try? await applyAlbumPayload(displayAlbum, generation: generation, key: key)
            }
            guard isCurrentLoad(generation, key: key) else { return }

            // Local file validation and whole-library download reconciliation must not gate album display.
            async let downloadTask: Void = refreshDownloadBadges(serverId: serverId, generation: generation, key: key)
            // Footer credits and More By do not depend on the editorial description.
            // Let them publish even while albumInfo or a description provider is slow.
            async let moreByTask: Void = loadMoreAlbumsByArtist(generation: generation)
            async let recordLabelTask: Void = enrichRecordLabelIfNeeded(generation: generation)
            async let copyrightTask: Void = loadNativeCopyrightIfNeeded(album: baseAlbum, generation: generation)

            let albumInfo = try? await libraryService.albumInfo(id: requestedAlbumID)
            guard isCurrentLoad(generation, key: key) else { return }
            albumDescription = Self.resolveAlbumDescription(
                infoNotes: albumInfo?.notes,
                songs: baseAlbum.song ?? []
            )
            await enrichDescriptionIfNeeded(musicBrainzId: albumInfo?.musicBrainzId, generation: generation, key: key)
            await recordLabelTask
            await copyrightTask
            await moreByTask
            await downloadTask
        } catch {
            guard isCurrentLoad(generation, key: key) else { return }
            if UserFacingError.isCancellation(error) {
                if !isPrimaryContentReady { self.error = .unexpected }
                return
            }
            // Server unreachable (airplane mode with stale isOnline, VPN-satisfied path,
            // server down): fall back to the downloaded copy before surfacing an error,
            // unless the whole album is already on screen.
            if !showsServerContent(for: key), await loadFromLocal(generation: generation, key: key) { return }
            guard isCurrentLoad(generation, key: key) else { return }
            self.error = UserFacingError.from(error)
        }
    }

    /// Applies a raw or display-composed album payload. Only one value snapshot crosses
    /// to the main actor; song normalization stays in `DisplayableSong.prepare`'s worker.
    private func applyAlbumPayload(
        _ album: AlbumID3,
        generation: Int,
        key: LoadKey,
        keepsPlaybackAlternatives: Bool = false
    ) async throws {
        let prepared = try await DisplayableSong.prepare(
            album.song ?? [],
            downloadedIDs: Set(songs.lazy.filter(\.isDownloaded).map(\.id)),
            fallbackCoverArtID: album.coverArt,
            sortedBy: { Self.albumTrackOrder($0, $1) }
        )
        guard isCurrentLoad(generation, key: key) else { return }
        let displayedSongs = AtmosVariantCatalogue.presentedSongs(prepared)
        if keepsPlaybackAlternatives, displayedSongs.count != prepared.count, let serverID = key.identity?.serverID {
            await libraryIndex?.registerAlbumVersions([album], serverId: serverID)
            guard isCurrentLoad(generation, key: key) else { return }
        }
        albumPayload = album
        appleArtworkMatch = AppleAlbumMatch(album: album)
        albumName = album.name
        artistName = album.artist
        year = album.year
        genre = album.genre
        releaseDate = album.releaseDate ?? album.originalReleaseDate
        recordLabels = (album.recordLabels ?? []).compactMap { label in
            let name = label.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : name
        }
        trackCopyright = Self.findTrackCopyright((album.song ?? []).map(\.comment))
        let hiddenAlternatives = prepared.count - displayedSongs.count
        let hiddenDuration = hiddenAlternatives == 0 ? 0
            : prepared.reduce(0) { $0 + $1.duration } - displayedSongs.reduce(0) { $0 + $1.duration }
        let displayedDuration = max(0, Double(album.duration) - hiddenDuration)
        totalDurationSeconds = Int(exactly: displayedDuration.rounded()) ?? album.duration
        songCount = max(displayedSongs.count, album.songCount - hiddenAlternatives)
        coverArtId = album.coverArt
        artistId = album.artistId
        songs = displayedSongs
        serverContentIdentity = key.identity
        invalidateAtmosAlternatives()
        isOffline = false
        isPrimaryContentReady = true
        isLoading = false
    }

    private func hasSameTrackList(_ lhs: AlbumID3, _ rhs: AlbumID3) -> Bool {
        guard lhs.id == rhs.id else { return false }
        let left = (lhs.song ?? []).map(\.id)
        let right = (rhs.song ?? []).map(\.id)
        return left == right
    }

    private func refreshDownloadBadges(serverId: UUID, generation: Int, key: LoadKey) async {
        let badgeRevision = downloadBadgeRevision
        let ids = await downloadService.downloadedSongIds(serverId: serverId)
        guard isCurrentLoad(generation, key: key), badgeRevision == downloadBadgeRevision,
              songs.contains(where: { $0.isDownloaded != ids.contains($0.id) }) else { return }
        songs = songs.map { $0.withDownloaded(ids.contains($0.id)) }
    }

    // Compatibility entry points; parsing has no UI, service or actor dependencies.
    nonisolated static func findTrackCopyright(_ comments: [String?]) -> String? {
        AlbumMetadataParser.findTrackCopyright(comments)
    }
    nonisolated static func splitComment(_ raw: String?) -> (copyright: String?, description: String?) {
        AlbumMetadataParser.splitComment(raw)
    }
    nonisolated static func resolveAlbumDescription(infoNotes: String?, songs: [Song]) -> String? {
        AlbumMetadataParser.resolveAlbumDescription(infoNotes: infoNotes, songs: songs)
    }
    nonisolated static func descriptionFromSongComments(_ songs: [Song]) -> String? {
        AlbumMetadataParser.descriptionFromSongComments(songs)
    }
    nonisolated static func plainTextDescription(from raw: String?) -> String? {
        AlbumMetadataParser.plainTextDescription(from: raw)
    }

    private func loadNativeCopyrightIfNeeded(album: AlbumID3, generation: Int) async {
        guard trackCopyright == nil, !Task.isCancelled else { return }
        let identity = serverState.activeServer?.id
        let revision = serverState.accountRevision
        let credit = await libraryService.albumCopyright(id: album.id, songIDs: (album.song ?? []).map(\.id))
        guard generation == loadGeneration, !Task.isCancelled,
              identity == serverState.activeServer?.id, revision == serverState.accountRevision else { return }
        if let credit { trackCopyright = credit }
    }

    /// Server returned no `recordLabels` → fetch the label from MusicBrainz (free, no key)
    /// when metadata enrichment is enabled. Supplies the "℗" footer line.
    private func enrichRecordLabelIfNeeded(generation: Int) async {
        guard generation == loadGeneration, recordLabels.isEmpty,
              trackCopyright == nil, !Task.isCancelled else { return }
        let enrich = UserDefaults.standard.object(forKey: AppleMusicSettings.enrichKey) as? Bool ?? true
        guard enrich else { return }
        let name = albumName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let foundLabel = await ExternalDescriptionService.shared.albumRecordLabel(albumName: name, artistName: artistName)
        guard let foundLabel, generation == loadGeneration, !Task.isCancelled else { return }
        recordLabels = [foundLabel]
    }

    private func enrichDescriptionIfNeeded(musicBrainzId: String?, generation: Int, key: LoadKey) async {
        guard isCurrentLoad(generation, key: key), let serverID = key.identity?.serverID else { return }
        let enrich = UserDefaults.standard.object(forKey: AppleMusicSettings.enrichKey) as? Bool ?? true
        guard enrich else { return }
        let existing = albumDescription?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let needsFallback = existing.isEmpty || AlbumMetadataParser.isStubDescription(existing)
        let name = albumName
        guard !name.isEmpty else { return }
        let albumIdentity = "\(serverID.uuidString)|\(requestedAlbumID)"
        let allowNetwork = !isOffline && key.networkAvailable && !serverState.isNetworkConstrained

        let cachedEditorial = await DescriptionCache.shared.appleEditorial(albumIdentity: albumIdentity, language: key.language)
        guard isCurrentLoad(generation, key: key) else { return }
        if let cachedEditorial {
            albumDescription = cachedEditorial.text
            if !cachedEditorial.needsRefresh || !allowNetwork { return }
        }

        let cached = await DescriptionCache.shared.lookup(
            kind: .album,
            name: name,
            artist: artistName,
            musicBrainzId: musicBrainzId
        )
        guard isCurrentLoad(generation, key: key) else { return }
        if cachedEditorial == nil, let cached, needsFallback { albumDescription = cached.text }

        if AppleArtworkNetworkAccess.isEnabled, let match = appleArtworkMatch {
            let catalog = await AppleMusicArtworkProvider.albums.albumArtwork(
                match: match, localIdentity: albumIdentity, allowNetwork: allowNetwork)
            let cachedEnglish = await DescriptionCache.shared.appleEditorial(albumIdentity: albumIdentity, language: .english)
            guard isCurrentLoad(generation, key: key) else { return }
            let legacyEnglish = cached?.source == .appleMusic ? cached?.text : nil
            if let notes = await AppleAlbumEditorial.resolve(catalog: catalog,
                cachedEnglish: cachedEnglish?.text ?? legacyEnglish, language: key.language, allowNetwork: allowNetwork) {
                guard isCurrentLoad(generation, key: key) else { return }
                if cachedEditorial == nil || notes.language == key.language {
                    albumDescription = notes.text
                    if notes.language != key.language {
                        editorialTranslation = .init(text: notes.text, albumIdentity: albumIdentity,
                                                     language: key.language, generation: generation)
                    }
                }
                await DescriptionCache.shared.storeAppleEditorial(notes.text, albumIdentity: albumIdentity,
                                                                  language: notes.language)
                return
            }
        }
        guard isCurrentLoad(generation, key: key), cachedEditorial == nil,
              allowNetwork, needsFallback, cached?.needsRefresh != false else { return }

        let fetchedDescription = await ExternalDescriptionService.shared.albumDescription(
            albumName: name, artistName: artistName, musicBrainzId: musicBrainzId)
        guard let fetchedDescription,
              let plain = Self.plainTextDescription(from: fetchedDescription),
              isCurrentLoad(generation, key: key) else { return }
        albumDescription = plain
        await DescriptionCache.shared.store(
            plain,
            kind: .album,
            name: name,
            artist: artistName,
            musicBrainzId: musicBrainzId,
            source: .external
        )
    }

    func finishEditorialTranslation(_ translated: String?, request: EditorialTranslation) async {
        guard !Task.isCancelled, !presentationSuspended, request == editorialTranslation,
              request.generation == loadGeneration, request.language == AppLanguage.current else { return }
        editorialTranslation = nil
        guard let translated = translated?.trimmingCharacters(in: .whitespacesAndNewlines), !translated.isEmpty else { return }
        albumDescription = translated
        await DescriptionCache.shared.storeAppleEditorial(translated, albumIdentity: request.albumIdentity,
                                                          language: request.language)
    }

    private func loadMoreAlbumsByArtist(generation: Int) async {
        guard !presentationSuspended, !Task.isCancelled else { return }
        guard let artistId, !artistId.isEmpty else {
            otherAlbumVersions = []
            moreAlbumsByArtist = []
            return
        }
        isLoadingMoreAlbums = true
        defer {
            if generation == loadGeneration { isLoadingMoreAlbums = false }
        }
        do {
            let artist = try await libraryService.artist(id: artistId)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            let siblings = await libraryService.presentedAlbums(artist.album ?? [])
                .filter { $0.id != (albumPayload?.id ?? requestedAlbumID) }
            guard generation == loadGeneration, !Task.isCancelled else { return }
            let versions = AlbumVersionMatcher.otherVersions(
                of: albumName,
                excludingId: requestedAlbumID,
                among: siblings
            )
            let versionIds = Set(versions.map(\.id))
            otherAlbumVersions = ArtistAlbumCategorizer.sortedByNewest(versions)
            moreAlbumsByArtist = ArtistAlbumCategorizer.sortedByNewest(
                siblings.filter { !versionIds.contains($0.id) }
            )
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            otherAlbumVersions = []
            moreAlbumsByArtist = []
        }
    }

    nonisolated static func albumTrackOrder(_ lhs: DisplayableSong, _ rhs: DisplayableSong) -> Bool {
        let ld = lhs.discNumber ?? 1
        let rd = rhs.discNumber ?? 1
        if ld != rd { return ld < rd }
        return (lhs.trackNumber ?? Int.max) < (rhs.trackNumber ?? Int.max)
    }

    /// Returns true when a downloaded copy with at least one track was loaded.
    /// Sets isOffline only on success — a transient online failure must not flip
    /// the UI into offline mode while songs from a previous load are still shown.
    @discardableResult
    private func loadFromLocal(generation: Int, key: LoadKey) async -> Bool {
        guard let serverId = key.identity?.serverID,
              let offlineCopy = await downloadService.localAlbumData(albumId: displayAlbumID, serverId: serverId),
              isCurrentLoad(generation, key: key), !offlineCopy.songs.isEmpty else { return false }
        let offlineTracks = offlineCopy.songs
        songs = offlineTracks
        serverContentIdentity = nil
        songCount = offlineTracks.count
        albumName = offlineCopy.albumName
        artistName = offlineCopy.artistName
        coverArtId = offlineCopy.coverArtId
        appleArtworkMatch = offlineArtworkMatch(for: offlineTracks)
        invalidateAtmosAlternatives()
        // A download keeps each track's ID3 comment, which may carry the ℗ line the
        // offline record has no field for. A missing credit clears the previous one.
        trackCopyright = Self.findTrackCopyright(offlineTracks.map(\.comment))
        isPrimaryContentReady = true
        clearServerOnlyDetails()
        isOffline = true
        await enrichDescriptionIfNeeded(musicBrainzId: nil, generation: generation, key: key)
        return isCurrentLoad(generation, key: key)
    }

    /// Builds the Apple catalogue lookup for a downloaded copy from the values just
    /// published. Without an artist name or any ISRC there is nothing to match on.
    private func offlineArtworkMatch(for tracks: [DisplayableSong]) -> AppleAlbumMatch? {
        let recordingCodes = AppleAlbumMatch.normalizedRecordingCodes(tracks.compactMap(\.isrc))
        let creditedArtist = artistName ?? ""
        if creditedArtist.isEmpty && recordingCodes.isEmpty { return nil }
        return AppleAlbumMatch(
            title: albumName,
            artist: creditedArtist,
            trackCount: songCount,
            recordingCodes: recordingCodes
        )
    }

    /// The offline record has no year, genre, label, artist link or editorial text.
    /// The view model outlives connectivity changes and reloads in place, so values
    /// from an earlier online load must not linger once the downloaded copy is shown.
    private func clearServerOnlyDetails() {
        year = nil
        genre = nil
        releaseDate = nil
        recordLabels.removeAll()
        albumDescription = nil
        otherAlbumVersions.removeAll()
        moreAlbumsByArtist.removeAll()
        totalDurationSeconds = 0
        artistId = nil
    }

    func downloadAlbum() async {
        guard !submittedAlbumDownload,
              let albumToSave = albumPayload,
              let activeServerID = serverState.activeServer?.id else { return }
        downloadBadgeRevision &+= 1
        setAlbumDownloadSubmitted(true)
        defer {
            setAlbumDownloadSubmitted(false)
            downloadBadgeRevision &+= 1
        }
        do {
            try await downloadService.download(album: albumToSave, serverId: activeServerID)
        } catch {
            // Stopping a batch download is the user's own action, not a failure.
            reportDownloadFailure(error, ignoringCancellation: true)
        }
        let savedIDs = await downloadService.downloadedSongIds(serverId: activeServerID)
        songs = songs.map { $0.withDownloaded(savedIDs.contains($0.id)) }
    }

    /// Keeps the in-flight album download flag and the header's progress state in step.
    private func setAlbumDownloadSubmitted(_ submitted: Bool) {
        submittedAlbumDownload = submitted
        isDownloadingAlbum = submitted
    }

    private func reportDownloadFailure(_ failure: any Error, ignoringCancellation: Bool) {
        if ignoringCancellation && UserFacingError.isCancellation(failure) { return }
        toastService.showError(UserFacingError.from(failure).displayMessage)
    }

    func cancelAlbumDownload() async {
        guard let activeServerID = serverState.activeServer?.id else { return }
        downloadBadgeRevision &+= 1
        defer { downloadBadgeRevision &+= 1 }
        await downloadService.cancelAlbumDownload(albumId: displayAlbumID, serverId: activeServerID)
        isDownloadingAlbum = false
    }

    func syncAlbumDownloadActivity(_ active: Bool) {
        isDownloadingAlbum = active || submittedAlbumDownload
    }

    func downloadSong(id: String) async {
        guard let activeServerID = serverState.activeServer?.id,
              let track = albumPayload?.song?.first(where: { $0.id == id }) else { return }
        downloadBadgeRevision &+= 1
        downloadingIds.insert(id)
        defer {
            downloadingIds.remove(id)
            downloadBadgeRevision &+= 1
        }
        do {
            try await downloadService.download(song: track, serverId: activeServerID)
        } catch {
            reportDownloadFailure(error, ignoringCancellation: false)
        }
        let savedIDs = await downloadService.downloadedSongIds(serverId: activeServerID)
        guard let row = songs.firstIndex(where: { $0.id == id }) else { return }
        songs[row] = songs[row].withDownloaded(savedIDs.contains(id))
    }

    func downloadMissingTracks() async {
        // The album batch skips existing verified tracks and owns cancellation for its pending work.
        await downloadAlbum()
    }

    func deleteDownload(albumID: String? = nil) async {
        let key = LoadKey(serverState)
        guard let identity = key.identity else { return }
        let generation = loadGeneration
        downloadBadgeRevision &+= 1
        defer { downloadBadgeRevision &+= 1 }
        do {
            try await downloadService.remove(albumId: albumID ?? displayAlbumID, serverId: identity.serverID)
            await refreshDownloadBadges(serverId: identity.serverID, generation: generation, key: key)
        } catch {
            if !UserFacingError.isCancellation(error), serverState.requestIsCurrent(identity) {
                toastService.showError(UserFacingError.downloadRemovalFailed.displayMessage)
            }
        }
    }
}
