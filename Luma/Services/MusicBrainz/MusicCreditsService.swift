// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.

import Foundation
import OSLog
import SwiftSonic

/// One credited person and every role they have within one section.
nonisolated struct CreditPerson: Identifiable, Hashable, Sendable, Codable {
    var id: String { section.rawValue + "|" + key }
    let key: String
    let name: String
    var roles: [String]
    let section: CreditSection
}

/// Sections shown on the credits screen, in display order.
nonisolated enum CreditSection: String, CaseIterable, Sendable, Codable {
    case performers, composition, production, other

    var titleKey: String {
        switch self {
        case .performers: "Performers"
        case .composition: "Composition & Lyrics"
        case .production: "Production & Engineering"
        case .other: "Additional Credits"
        }
    }
}

/// Where a credit came from (shown in the footer).
nonisolated enum CreditSource: String, Sendable, Codable { case server, musicBrainz }

nonisolated struct SongCredits: Sendable, Codable, Equatable {
    var people: [CreditPerson] = []
    var sources: Set<CreditSource> = []

    var isEmpty: Bool { people.isEmpty }

    func people(in section: CreditSection) -> [CreditPerson] { people.filter { $0.section == section } }

    /// Adds a role without overwriting existing data. Identical person, section and
    /// role is merged; a new role for a known person is appended in order.
    mutating func add(name: String, role: String, section: CreditSection, source: CreditSource) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRole = role.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanRole.isEmpty else { return }
        let key = cleanName.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if let index = people.firstIndex(where: { $0.key == key && $0.section == section }) {
            if !people[index].roles.contains(where: { $0.caseInsensitiveCompare(cleanRole) == .orderedSame }) {
                people[index].roles.append(cleanRole)
            }
        } else {
            people.append(CreditPerson(key: key, name: cleanName, roles: [cleanRole], section: section))
        }
        sources.insert(source)
    }
}

/// Maps raw role names (OpenSubsonic contributor roles and MusicBrainz relationship
/// types and attributes) to a section and a localization key. Unknown roles keep
/// the provider's text; nothing is guessed.
nonisolated enum CreditRoleCatalog {
    static func section(forRelationship type: String) -> CreditSection {
        switch type.lowercased() {
        case "vocal", "instrument", "performer", "performing orchestra", "conductor",
             "chorus master", "concertmaster", "programming", "orchestra", "remixer", "djmixer", "dj-mix":
            return .performers
        case "composer", "lyricist", "writer", "librettist", "arranger", "vocal arranger",
             "instrument arranger", "orchestrator", "translator":
            return .composition
        case "producer", "engineer", "mix", "mixer", "mastering", "recording", "audio", "sound",
             "editor", "balance", "programming engineer", "recording engineer", "mix engineer",
             "mastering engineer", "director":
            return .production
        default:
            return .other
        }
    }

    /// Localization key for a role, or nil to show the provider text as-is.
    static func roleKey(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "composer": "Composer"
        case "lyricist": "Lyricist"
        case "writer": "Songwriter"
        case "arranger": "Arranger"
        case "vocal arranger": "Vocal Arranger"
        case "instrument arranger": "Instrument Arranger"
        case "orchestrator": "Orchestrator"
        case "producer": "Producer"
        case "co-producer": "Co-producer"
        case "executive producer": "Executive Producer"
        case "engineer": "Engineer"
        case "assistant engineer": "Assistant Engineer"
        case "additional engineer": "Additional Engineer"
        case "mix", "mixer", "mix engineer": "Mixing Engineer"
        case "immersive mix", "immersive mixing engineer": "Immersive Mixing Engineer"
        case "mastering", "mastering engineer": "Mastering Engineer"
        case "immersive mastering", "immersive mastering engineer": "Immersive Mastering Engineer"
        case "recording", "recording engineer": "Recording Engineer"
        case "programming": "Programming"
        case "conductor": "Conductor"
        case "performer": "Performer"
        case "vocals", "vocal": "Vocals"
        case "lead vocals", "lead vocal": "Lead Vocals"
        case "background vocals", "background vocal", "backing vocals": "Background Vocals"
        case "guitar": "Guitar"
        case "electric guitar": "Electric Guitar"
        case "acoustic guitar": "Acoustic Guitar"
        case "bass", "bass guitar", "electric bass guitar": "Bass"
        case "drums", "drums (drum set)", "drum set": "Drums"
        case "percussion": "Percussion"
        case "keyboard", "keyboards": "Keyboards"
        case "piano": "Piano"
        case "synthesizer": "Synthesizer"
        case "organ", "hammond organ": "Organ"
        case "saxophone": "Saxophone"
        case "trumpet": "Trumpet"
        case "trombone": "Trombone"
        case "strings": "Strings"
        case "violin": "Violin"
        case "cello": "Cello"
        case "remixer": "Remixer"
        default: nil
        }
    }
}

/// Fetches and merges song credits. Server credits come first; MusicBrainz
/// relationships (core data, CC0) fill in what the server does not know.
/// Only the recording ID, ISRC or title/artist/album go to MusicBrainz — never the
/// server address, credentials or anything about the user.
actor MusicCreditsService {
    static let shared = MusicCreditsService()

    private let session: URLSession
    private let gate: MusicBrainzRequestGate
    private let catalog: MusicBrainzCatalogService
    /// Recent answers; the disk cache holds the rest, so a small bound costs only a file read.
    private var memory = CostBoundedCache<String, SongCredits>(countLimit: 256, costLimit: 256)
    private var inFlight: [String: PendingFetch] = [:]
    /// Recordings MusicBrainz had nothing for, skipped for ten minutes.
    private var recentFailures = ExpiringBoundedCache<String, Bool>(countLimit: 512, costLimit: 512, lifetime: 10 * 60)

    /// A running fetch and how many callers still wait for it. When the last one leaves (the
    /// credits sheet closed), the fetch is cancelled so it stops queueing MusicBrainz requests.
    private struct PendingFetch {
        let task: Task<SongCredits?, Never>
        var waiters: Int
    }
    private let directory: URL?

    init(session: URLSession = .shared, gate: MusicBrainzRequestGate = .shared,
         catalog: MusicBrainzCatalogService = .shared,
         directory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MusicCredits", isDirectory: true)) {
        self.session = session
        self.gate = gate
        self.catalog = catalog
        self.directory = directory
    }

    /// Server contributors, mapped into sections.
    nonisolated static func serverCredits(_ contributors: [Contributor], composer: String?) -> SongCredits {
        var credits = SongCredits()
        for contributor in contributors {
            let role = contributor.role
            let section = CreditRoleCatalog.section(forRelationship: role)
            if let sub = contributor.subRole, !sub.isEmpty {
                credits.add(name: contributor.artist.name, role: sub, section: section, source: .server)
            } else {
                credits.add(name: contributor.artist.name, role: role, section: section, source: .server)
            }
        }
        if let composer, !composer.isEmpty, credits.people(in: .composition).isEmpty {
            for name in composer.split(separator: ";").map(String.init) {
                credits.add(name: name, role: "composer", section: .composition, source: .server)
            }
        }
        return credits
    }

    /// MusicBrainz credits for one recording, from cache or the network.
    func musicBrainzCredits(recordingID: String?, isrc: String?, title: String, artist: String?,
                            album: String?) async -> SongCredits? {
        let key = (recordingID?.lowercased()).map { "mbid:\($0)" }
            ?? isrc.map { "isrc:\($0.uppercased())" }
            ?? "q:\(title.lowercased())|\((artist ?? "").lowercased())"
        if let cached = memory.value(forKey: key) { return cached }
        if let disk = readDisk(key) { memory.insert(disk, forKey: key, cost: 1); return disk }
        if recentFailures.value(forKey: key) != nil { return nil }
        if Task.isCancelled { return nil }
        let task: Task<SongCredits?, Never>
        if var running = inFlight[key] {
            running.waiters += 1
            inFlight[key] = running
            task = running.task
        } else {
            task = Task { () -> SongCredits? in
                await self.fetch(recordingID: recordingID, isrc: isrc, title: title, artist: artist, album: album)
            }
            inFlight[key] = PendingFetch(task: task, waiters: 1)
        }
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { await self.waiterLeft(key: key, task: task) }
        }
        finish(key: key, task: task, result: result)
        return result
    }

    private func waiterLeft(key: String, task: Task<SongCredits?, Never>) {
        guard var running = inFlight[key], running.task == task else { return }
        running.waiters -= 1
        if running.waiters > 0 {
            inFlight[key] = running
        } else {
            inFlight[key] = nil
            task.cancel()
        }
    }

    /// Records the answer once. A cancelled fetch is not a failure, so it is not remembered as one.
    private func finish(key: String, task: Task<SongCredits?, Never>, result: SongCredits?) {
        guard inFlight[key]?.task == task else { return }
        inFlight[key] = nil
        if let result {
            memory.insert(result, forKey: key, cost: 1)
            writeDisk(result, key: key)
        } else if !task.isCancelled {
            recentFailures.insert(true, forKey: key, cost: 1)
        }
    }

    private func fetch(recordingID: String?, isrc: String?, title: String, artist: String?,
                       album: String?) async -> SongCredits? {
        do {
            var mbid = recordingID.flatMap { MusicBrainzMatchPolicy.isValidMBID($0) ? $0 : nil }
            if mbid == nil {
                var code = isrc.map { $0.uppercased().filter { $0.isLetter || $0.isNumber } }
                    .flatMap { MusicBrainzMatchPolicy.isValidISRC($0) ? $0 : nil }
                if code == nil { code = await catalog.catalogISRC(title: title, artist: artist, album: album) }
                if let code { mbid = try await recordingForISRC(code, title: title) }
            }
            guard let mbid else { return nil }
            return try await relationships(recordingID: mbid)
        } catch {
            Logger.network.debug("[CREDITS] MusicBrainz lookup failed: \(error.logSummary, privacy: .public)")
            return nil
        }
    }

    /// The ISRC's recording whose title matches; nil when ambiguous.
    private func recordingForISRC(_ isrc: String, title: String) async throws -> String? {
        guard let url = URL(string: "https://musicbrainz.org/ws/2/isrc/\(isrc)?fmt=json") else { return nil }
        let result = try JSONDecoder().decode(MBISRCLookup.self, from: try await get(url))
        let wanted = Self.comparable(title)
        let matches = result.recordings.filter { Self.comparable($0.title) == wanted }
        let pool = matches.isEmpty ? result.recordings : matches
        return pool.count == 1 ? pool[0].id : nil
    }

    private func relationships(recordingID: String) async throws -> SongCredits {
        guard let url = URL(string: "https://musicbrainz.org/ws/2/recording/\(recordingID)?inc=artist-rels+work-rels+work-level-rels&fmt=json")
        else { return SongCredits() }
        let recording = try JSONDecoder().decode(MBRecordingRels.self, from: try await get(url))
        var credits = SongCredits()
        for relation in recording.relations ?? [] {
            if let artist = relation.artist {
                Self.add(relation, name: artist.name, into: &credits)
            }
            for workRelation in relation.work?.relations ?? [] {
                if let artist = workRelation.artist {
                    Self.add(workRelation, name: artist.name, into: &credits)
                }
            }
        }
        return credits
    }

    nonisolated static func add(_ relation: MBRelation, name: String, into credits: inout SongCredits) {
        let type = relation.type.lowercased()
        let section = CreditRoleCatalog.section(forRelationship: type)
        let attributes = (relation.attributes ?? []).map { $0.lowercased() }
        switch type {
        case "instrument", "vocal":
            let roles = attributes.filter { !["solo", "guest", "additional", "minor"].contains($0) }
            if roles.isEmpty {
                credits.add(name: name, role: type == "vocal" ? "vocals" : "performer", section: section, source: .musicBrainz)
            }
            for role in roles {
                let label = type == "vocal" && !role.contains("vocal") ? role + " vocals" : role
                credits.add(name: name, role: label, section: section, source: .musicBrainz)
            }
            if attributes.contains("solo") { credits.add(name: name, role: "solo", section: section, source: .musicBrainz) }
        default:
            var role = type
            if attributes.contains("co") { role = "co-" + role }
            if attributes.contains("executive") { role = "executive " + role }
            if attributes.contains("assistant") { role = "assistant " + role }
            if attributes.contains("additional") { role = "additional " + role }
            credits.add(name: name, role: role, section: section, source: .musicBrainz)
        }
    }

    private func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(LumaURLs.metadataUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await gate.data(for: request) { [session] in try await session.data(for: $0) }
    }

    private nonisolated static func comparable(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    // MARK: Disk cache (relationships change rarely; 30-day expiry)

    private func fileURL(_ key: String) -> URL? {
        let name = Data(key.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return directory?.appendingPathComponent(name).appendingPathExtension("json")
    }

    private func readDisk(_ key: String) -> SongCredits? {
        guard let url = fileURL(key),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < 30 * 86_400,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SongCredits.self, from: data)
    }

    private func writeDisk(_ credits: SongCredits, key: String) {
        guard let url = fileURL(key), let data = try? JSONEncoder().encode(credits) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - MusicBrainz JSON (only the fields used)

nonisolated struct MBISRCLookup: Decodable, Sendable {
    struct Recording: Decodable, Sendable { let id: String; let title: String }
    let recordings: [Recording]
}

nonisolated struct MBRecordingRels: Decodable, Sendable {
    let relations: [MBRelation]?
}

nonisolated struct MBRelation: Decodable, Sendable {
    struct Artist: Decodable, Sendable { let name: String }
    struct Work: Decodable, Sendable { let relations: [MBRelation]? }
    let type: String
    let attributes: [String]?
    let artist: Artist?
    let work: Work?
}
