// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import Observation
import OSLog
import SwiftSonic
import SwiftUI
import os

/// One release as Apple Music lists it in one language.
nonisolated struct AppleLocalizedRelease: Sendable, Equatable {
    struct Track: Sendable, Equatable {
        let disc: Int
        let number: Int
        let title: String
        let duration: TimeInterval
        var artist: String? = nil
    }

    let title: String?
    var artist: String? = nil
    let tracks: [Track]
}

/// Thread-safe lookup of translated titles, read by views, search and Now Playing.
/// The server's own titles stay everywhere else: lyrics, matching, scrobbling
/// and sorting keep using them.
nonisolated enum LocalizedTitleIndex {
    struct Title: Codable, Sendable, Equatable {
        /// The server title this translation was made for. A renamed item ignores it.
        let original: String
        let localized: String
    }

    struct Contents: Sendable {
        var songs: [String: Title] = [:]
        var albums: [String: Title] = [:]
        /// Server artist name to its name in the app's language.
        var artists: [String: String] = [:]
        /// Search tokens of the translations, filled when first searched.
        var tokens: [String: [String]] = [:]
    }

    private static let contents = OSAllocatedUnfairLock(initialState: Contents())

    /// Returns whether anything changed.
    @discardableResult
    static func replace(songs: [String: Title], albums: [String: Title], artists: [String: String]) -> Bool {
        contents.withLock {
            guard $0.songs != songs || $0.albums != albums || $0.artists != artists else { return false }
            $0 = Contents(songs: songs, albums: albums, artists: artists)
            return true
        }
    }

    static func song(_ id: String?, _ original: String) -> String {
        translatedSong(id, original) ?? original
    }

    static func album(_ id: String?, _ original: String) -> String {
        translatedAlbum(id, original) ?? original
    }

    static func translatedSong(_ id: String?, _ original: String) -> String? {
        guard let id, let title = contents.withLock({ $0.songs[id] }), title.original == original else { return nil }
        return title.localized
    }

    static func translatedAlbum(_ id: String?, _ original: String) -> String? {
        guard let id, let title = contents.withLock({ $0.albums[id] }), title.original == original else { return nil }
        return title.localized
    }

    static func artist(_ name: String) -> String {
        translatedArtist(name) ?? name
    }

    static func translatedArtist(_ name: String?) -> String? {
        name.flatMap { name in contents.withLock { $0.artists[name] } }
    }

    /// Items whose translated title or artist contains every word of the query.
    /// Artists are returned by their server names.
    static func matching(_ query: String) -> (songs: Set<String>, albums: Set<String>, artists: Set<String>) {
        let words = LibrarySearchRanking.words(query)
        let snapshot = contents.withLock { $0 }
        guard !words.isEmpty,
              !snapshot.songs.isEmpty || !snapshot.albums.isEmpty || !snapshot.artists.isEmpty else { return ([], [], []) }
        var tokens = snapshot.tokens
        func matches(_ key: String, _ localized: String) -> Bool {
            let indexed: [String]
            if let cached = tokens[key] { indexed = cached } else {
                indexed = HangulRomanization.searchTokens(localized)
                tokens[key] = indexed
            }
            return words.allSatisfy { word in indexed.contains { $0.contains(word) } }
        }
        let songs = Set(snapshot.songs.filter { matches("s:" + $0.key, $0.value.localized) }.keys)
        let albums = Set(snapshot.albums.filter { matches("a:" + $0.key, $0.value.localized) }.keys)
        let artists = Set(snapshot.artists.filter { matches("r:" + $0.key, $0.value) }.keys)
        let computed = tokens
        contents.withLock { current in
            if current.songs.count == snapshot.songs.count, current.albums.count == snapshot.albums.count,
               current.artists.count == snapshot.artists.count {
                current.tokens = computed
            }
        }
        return (songs, albums, artists)
    }
}

nonisolated enum LocalizedTitleRules {
    struct LocalTrack: Sendable {
        let id: String
        let title: String
        let disc: Int?
        let number: Int?
        let duration: TimeInterval
        var artist: String? = nil
    }

    /// Whether a title is already written in the app's language.
    static func isWritten(_ text: String, in language: String) -> Bool {
        var hasHangul = false, hasOtherEastAsian = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F: hasHangul = true
            case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF: hasOtherEastAsian = true
            default: break
            }
        }
        if language == "ko" { return hasHangul }
        return !hasHangul && !hasOtherEastAsian
    }

    /// Apple's stores to search, beginning with the listener's own. A title
    /// written in Korean or Japanese is also looked for in that country.
    static func regions(storefront: String, titles: [String]) -> [String] {
        // Files bought from the US store carry its names, which only its own
        // index matches, so it is searched after the listener's store.
        var regions = [storefront, "us"]
        let text = titles.joined()
        if text.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) { regions.append("kr") }
        if text.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { regions.append("jp") }
        var seen = Set<String>()
        return regions.filter { seen.insert($0).inserted }
    }

    /// Pairs tracks by disc and number with a close duration, so a different
    /// edition never renames a song. Anything ambiguous keeps its server title.
    static func paired(_ track: LocalTrack, in remote: [AppleLocalizedRelease.Track]) -> AppleLocalizedRelease.Track? {
        let candidates = remote.filter { candidate in
            if let number = track.number {
                return candidate.disc == (track.disc ?? 1) && candidate.number == number
                    && abs(candidate.duration - track.duration) <= 3
            }
            return abs(candidate.duration - track.duration) <= 1
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    static func songTitles(local: [LocalTrack], remote: [AppleLocalizedRelease.Track],
                           language: String) -> [String: LocalizedTitleIndex.Title] {
        var result: [String: LocalizedTitleIndex.Title] = [:]
        for track in local {
            guard let title = paired(track, in: remote)?.title,
                  title != track.title, isWritten(title, in: language) else { continue }
            result[track.id] = .init(original: track.title, localized: title)
        }
        return result
    }

    /// Artist names of the album and of its paired songs. A name already written
    /// in the app's language is kept.
    static func artistNames(albumArtist: String?, local: [LocalTrack], release: AppleLocalizedRelease,
                            language: String) -> [String: String] {
        var result: [String: String] = [:]
        func add(_ original: String?, _ localized: String?) {
            guard let original, let localized, original != localized,
                  !isWritten(original, in: language), isWritten(localized, in: language) else { return }
            result[original] = localized
        }
        add(albumArtist, release.artist)
        for track in local { add(track.artist, paired(track, in: release.tracks)?.artist) }
        return result
    }
}

/// Finds and keeps album and song titles in the app's language from Apple Music.
/// Does nothing unless Apple Music lookup is on.
@MainActor
@Observable
final class LocalizedTitles {
    static let shared = LocalizedTitles()
    static let settingKey = "luma.appleMusic.localizedTitles"

    static var isEnabled: Bool {
        AppleArtworkNetworkAccess.isEnabled && UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    }

    nonisolated struct Record: Codable, Sendable {
        var checked: Date
        var source: String
        var matched: Bool
        var album: LocalizedTitleIndex.Title?
        var songs: [String: LocalizedTitleIndex.Title]
        var artists: [String: String] = [:]
    }

    nonisolated struct Progress: Sendable, Equatable {
        var completed: Int
        var total: Int
    }

    private(set) var revision = 0
    /// The running library pass, for the preparation screen. `nil` when idle.
    private(set) var progress: Progress?
    @ObservationIgnored private var pass: Task<Void, Never>?
    @ObservationIgnored private var records: [String: Record] = [:]
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var serverID: UUID?
    @ObservationIgnored private var language = "en"
    @ObservationIgnored private var albums: [String: AlbumID3] = [:]
    @ObservationIgnored private var tracks: [String: [LocalizedTitleRules.LocalTrack]] = [:]
    @ObservationIgnored private var providers: [String: AppleMusicArtworkProvider] = [:]
    @ObservationIgnored private var resolving: Set<String> = []
    /// The last queued publish. Each one waits for the one before, so the index and the file
    /// always end up holding the newest records.
    @ObservationIgnored private var publishing: Task<Void, Never>?

    func song(_ id: String?, _ original: String) -> String {
        _ = revision
        return LocalizedTitleIndex.song(id, original)
    }

    func album(_ id: String?, _ original: String) -> String {
        _ = revision
        return LocalizedTitleIndex.album(id, original)
    }

    func artist(_ name: String) -> String {
        _ = revision
        return LocalizedTitleIndex.artist(name)
    }

    /// A pin, history row or recent item: an album, a song or an artist.
    func item(_ id: String?, _ original: String) -> String {
        _ = revision
        return LocalizedTitleIndex.translatedAlbum(id, original) ?? LocalizedTitleIndex.translatedSong(id, original)
            ?? LocalizedTitleIndex.artist(original)
    }

    /// Opens the saved translations of one account and language.
    func open(serverID: UUID?, scope: String?, language: String,
              directory: URL? = nil) {
        let directory = directory ?? LibraryIndexService.defaultDirectory
        let file = serverID.map { directory.appendingPathComponent("titles3-\($0)-\(scope ?? "")-\(language).json") }
        self.language = language
        self.serverID = serverID
        if file != self.file {
            self.file = file
            albums = [:]
            tracks = [:]
            records = file.flatMap { try? JSONDecoder().decode([String: Record].self, from: Data(contentsOf: $0)) } ?? [:]
        }
        publish(save: false)
    }

    func clear() {
        records = [:]
        publish(disk: file.map(DiskChange.remove) ?? .keep)
    }

    /// The indexed library whose titles are looked up.
    func setLibrary(serverID: UUID, scope: String, albums catalog: [AlbumID3], songs: [DisplayableSong]) {
        open(serverID: serverID, scope: scope, language: GuideCatalog.languageCode)
        albums = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        tracks = Dictionary(grouping: songs.filter { $0.albumId != nil }, by: { $0.albumId ?? "" }).mapValues { songs in
            songs.map { .init(id: $0.id, title: $0.title, disc: $0.discNumber, number: $0.trackNumber,
                              duration: $0.duration, artist: $0.artist) }
        }
    }

    /// Looks up the library one album at a time, so translated names can be searched.
    /// One pass runs at a time; a second caller waits for it.
    /// - Parameter waits: Whether to wait for a usable connection or give up.
    func prepare(waits: Bool, canContinue: @escaping @MainActor () -> Bool) async {
        if let pass {
            // A caller that will not wait must not wait on one that does.
            guard waits || canContinue() else { return }
            await pass.value
            return
        }
        let task = Task { await runPass(waits: waits, canContinue: canContinue) }
        pass = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        pass = nil
        progress = nil
    }

    private func runPass(waits: Bool, canContinue: @MainActor () -> Bool) async {
        // Newest music is what Home shows first.
        let pending = albums.values.filter(needsLookup)
            .sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }
        var unsaved = 0
        for (index, album) in pending.enumerated() {
            progress = Progress(completed: index, total: pending.count)
            while !canContinue() {
                guard waits else { return publishPending(unsaved) }
                do { try await Task.sleep(for: .seconds(30)) } catch { return publishPending(unsaved) }
            }
            if Task.isCancelled || !Self.isEnabled { break }
            guard needsLookup(album) else { continue }
            await lookUp(album)
            unsaved += 1
            // Redrawing every visible title for each album would cost more than it shows.
            if unsaved == 8 {
                publish()
                unsaved = 0
            }
            // Apple allows about 20 searches a minute.
            do { try await Task.sleep(for: .seconds(3)) } catch { break }
        }
        publishPending(unsaved)
    }

    private func publishPending(_ count: Int) {
        if count > 0 { publish() }
    }

    /// The album being played, opened or prepared, ahead of the rest of the library.
    func prioritize(albumID: String?) async {
        guard Self.isEnabled, let albumID, let album = albums[albumID], needsLookup(album) else { return }
        await lookUp(album)
        publish()
    }

    private func needsLookup(_ album: AlbumID3) -> Bool {
        let local = tracks[album.id] ?? []
        let titles = [album.name, album.artist ?? ""] + local.map(\.title) + local.compactMap(\.artist)
        guard titles.filter({ !$0.isEmpty }).contains(where: { !LocalizedTitleRules.isWritten($0, in: language) }) else { return false }
        guard let record = records[album.id], record.source == album.name else { return true }
        let lifetime: TimeInterval = (record.matched ? 30 : 3) * 86_400
        return Date().timeIntervalSince(record.checked) > lifetime
    }

    private func lookUp(_ album: AlbumID3) async {
        guard let serverID, let match = AppleAlbumMatch(album: album), resolving.insert(album.id).inserted else { return }
        defer { resolving.remove(album.id) }
        let file = self.file
        let language = self.language
        let local = tracks[album.id] ?? []
        let preference = UserDefaults.standard.string(forKey: AppleMusicSettings.appleMusicStorefrontKey) ?? ""
        let storefront = (preference.isEmpty ? Locale.current.region?.identifier ?? "us" : preference).lowercased()
        var record = Record(checked: .now, source: album.name, matched: false, songs: [:])
        for region in LocalizedTitleRules.regions(storefront: storefront, titles: [album.name] + local.map(\.title)) {
            let provider = provider(for: region)
            guard let catalog = await provider.albumArtwork(
                match: match, localIdentity: "\(serverID.uuidString)|\(album.id)", allowNetwork: true
            )?.motionCatalog else { continue }
            if let release = await release(catalogID: catalog.id, foundIn: catalog.storefront, language: language) {
                record.matched = true
                record.songs = LocalizedTitleRules.songTitles(local: local, remote: release.tracks, language: language)
                record.artists = LocalizedTitleRules.artistNames(albumArtist: album.artist, local: local,
                                                                 release: release, language: language)
                if let title = release.title, title != album.name, LocalizedTitleRules.isWritten(title, in: language) {
                    record.album = .init(original: album.name, localized: title)
                }
            }
            break
        }
        // The account may have changed while Apple answered.
        guard !Task.isCancelled, file == self.file else { return }
        records[album.id] = record
    }

    private func provider(for region: String) -> AppleMusicArtworkProvider {
        let provider = providers[region] ?? AppleMusicArtworkProvider(storefront: region)
        providers[region] = provider
        return provider
    }

    /// The same release as listed in the Korean store for Korean, or the US store
    /// for English. The store it was found in is asked if that one lacks it.
    private func release(catalogID: String, foundIn: String, language: String) async -> AppleLocalizedRelease? {
        let preferred = language == "ko" ? "kr" : "us"
        for store in preferred == foundIn ? [preferred] : [preferred, foundIn] {
            let pageLanguage = language == "ko" ? "ko" : (store == "us" ? "en-US" : "en-GB")
            do {
                return try await provider(for: store).localizedRelease(catalogID: catalogID, language: pageLanguage)
            } catch {
                Logger.library.debug("Localized titles unavailable: \(error.logSummary, privacy: .public)")
            }
        }
        return nil
    }

    nonisolated private enum DiskChange: Sendable {
        case keep
        case write(URL)
        case remove(URL)
    }

    private func publish(save: Bool = true) {
        publish(disk: save ? file.map(DiskChange.write) ?? .keep : .keep)
    }

    /// Merging every album's titles, encoding the whole map and writing it ran on the main
    /// thread every 8 albums of a library pass. It now runs in the background, in order; only
    /// the redraw signal comes back to the main actor.
    private func publish(disk: DiskChange) {
        let indexed = Self.isEnabled ? records : [:]
        let saved = records
        let previous = publishing
        publishing = Task.detached(priority: .utility) { [weak self] in
            await previous?.value
            let changed = Self.index(indexed)
            Self.apply(disk, records: saved)
            guard changed else { return }
            await self?.indexDidChange()
        }
    }

    private func indexDidChange() {
        revision &+= 1
        // Spotlight and Siri hold their own copies of the names.
        NotificationCenter.default.post(name: .lumaLocalizedTitlesChanged, object: nil)
    }

    nonisolated private static func index(_ records: [String: Record]) -> Bool {
        var songs: [String: LocalizedTitleIndex.Title] = [:]
        var albumTitles: [String: LocalizedTitleIndex.Title] = [:]
        var artists: [String: String] = [:]
        for (id, record) in records {
            songs.merge(record.songs) { _, new in new }
            albumTitles[id] = record.album
            artists.merge(record.artists) { first, _ in first }
        }
        return LocalizedTitleIndex.replace(songs: songs, albums: albumTitles, artists: artists)
    }

    nonisolated private static func apply(_ change: DiskChange, records: [String: Record]) {
        switch change {
        case .keep:
            return
        case .remove(let file):
            try? FileManager.default.removeItem(at: file)
        case .write(let file):
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(records).write(to: file, options: .atomic)
            } catch {
                Logger.library.error("Localized titles were not saved: \(error.logSummary, privacy: .public)")
            }
        }
    }
}

extension DisplayableSong {
    /// The title to draw: translated when Apple Music has one in the app's language.
    @MainActor var shownTitle: String { LocalizedTitles.shared.song(id, title) }
    @MainActor var shownAlbumName: String? { albumName.map { LocalizedTitles.shared.album(albumId, $0) } }
    @MainActor var shownArtist: String? { artist.map { LocalizedTitles.shared.artist($0) } }
}

extension LocalizedTitleIndex {
    /// Whether a filter's text appears in the translated song or album name.
    static func matches(_ query: String, song id: String?, _ title: String) -> Bool {
        translatedSong(id, title)?.localizedCaseInsensitiveContains(query) == true
    }

    static func matches(_ query: String, album id: String?, _ name: String?) -> Bool {
        name.flatMap { translatedAlbum(id, $0) }?.localizedCaseInsensitiveContains(query) == true
    }

    static func matches(_ query: String, artist name: String?) -> Bool {
        translatedArtist(name)?.localizedCaseInsensitiveContains(query) == true
    }
}

extension AlbumID3 {
    /// The name to order and index by: what is on screen, else the server's sort name.
    nonisolated var localizedSortName: String { LocalizedTitleIndex.translatedAlbum(id, name) ?? sortName ?? name }
    nonisolated var localizedName: String { LocalizedTitleIndex.album(id, name) }
}

extension ArtistID3 {
    @MainActor var shownName: String { LocalizedTitles.shared.artist(name) }
}

extension Notification.Name {
    static let lumaLocalizedTitlesChanged = Notification.Name("lumaLocalizedTitlesChanged")
}

extension AlbumID3 {
    @MainActor var shownName: String { LocalizedTitles.shared.album(id, name) }
    @MainActor var shownArtist: String? { artist.map { LocalizedTitles.shared.artist($0) } }
}

/// Keeps translations loaded for the active account and fills them in while the
/// app is open on an unmetered connection.
struct LocalizedTitlePreparation: ViewModifier {
    @Environment(\.appContainer) private var container
    @AppStorage(AppleArtworkNetworkAccess.lookupKey) private var lookup = AppleArtworkNetworkAccess.lookupByDefault
    @AppStorage(LocalizedTitles.settingKey) private var showsTranslations = true

    private var request: String {
        let server = container?.serverState.activeServer?.id.uuidString ?? ""
        let indexed = container?.libraryIndexService.lastIndexedAt?.timeIntervalSince1970 ?? 0
        return "\(server):\(GuideCatalog.languageCode):\(lookup):\(showsTranslations):\(indexed):\(AppForeground.shared.isVisible)"
    }

    func body(content: Content) -> some View {
        content
            .task(id: request) {
                guard let container, AppForeground.shared.isVisible else { return }
                let account = container.serverState.activeServer
                LocalizedTitles.shared.open(
                    serverID: account?.id,
                    scope: account.map { SpotlightRecord.scope(serverID: $0.id, address: $0.baseURL, username: $0.username) },
                    language: GuideCatalog.languageCode)
                guard LocalizedTitles.isEnabled, let account, let snapshot = container.libraryIndexService.searchableSnapshot else { return }
                // Launch and the first screens come first.
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                LocalizedTitles.shared.setLibrary(
                    serverID: account.id,
                    scope: SpotlightRecord.scope(serverID: account.id, address: account.baseURL, username: account.username),
                    albums: snapshot.albumCatalog ?? [], songs: snapshot.songs)
                await LocalizedTitles.shared.prepare(waits: true) {
                    container.serverState.isOnline && !container.serverState.usesCellularQuality
                }
            }
            .task(id: container?.playerState.currentTrack?.albumId) {
                guard container?.serverState.usesCellularQuality == false else { return }
                await LocalizedTitles.shared.prioritize(albumID: container?.playerState.currentTrack?.albumId)
            }
    }
}
