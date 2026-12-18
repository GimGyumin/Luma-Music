// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftUI

/// Process-local + on-disk cache for artwork palettes keyed by cover / album id.
/// `DominantColorExtractor` remains the UI-facing store; this cache avoids re-running
/// `AlbumColorAnalyzer` when a full `ArtworkPalette` is needed repeatedly.
nonisolated enum ColorCache {
    /// One definition for the persisted palette map. Tests and the migration cleanup must
    /// use this instead of a literal, or a version bump silently leaves a test asserting
    /// against a key the app no longer writes.
    static let persistenceKey = "luma.artworkPalette.cache.v11"

    private static let cache = ArtworkPaletteCache(
        load: { loadPersistedEntries() },
        persist: { savePersistedEntries($0) }
    )

    /// The palette map is library-sized, so it lives in its own file in Caches rather than in
    /// UserDefaults. A defaults entry is read into memory at every launch and rewritten with the
    /// whole preferences file whenever any setting changes; the palettes can always be analysed
    /// again, so Caches (purgeable, not backed up) is the right home.
    static let persistenceURL: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("ArtworkPalettes", isDirectory: true)
            .appendingPathComponent("\(persistenceKey).plist")
    }()

    /// What the last persisted snapshot holds. Tests read it to check that palettes reach disk.
    static func persistedEntries() -> [String: Data] { readPaletteFile() ?? [:] }

    private static func loadPersistedEntries() -> [String: Data] {
        if let entries = readPaletteFile() { return entries }
        // One-time move from the previous home. The defaults key is dropped once the file exists.
        return UserDefaults.standard.dictionary(forKey: persistenceKey) as? [String: Data] ?? [:]
    }

    private static func readPaletteFile() -> [String: Data]? {
        guard let data = try? Data(contentsOf: persistenceURL) else { return nil }
        return (try? PropertyListDecoder().decode([String: Data].self, from: data)) ?? [:]
    }

    private static func savePersistedEntries(_ entries: [String: Data]) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(entries) else { return }
        do {
            try FileManager.default.createDirectory(at: persistenceURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: persistenceURL, options: .atomic)
        } catch {
            return
        }
        if UserDefaults.standard.object(forKey: persistenceKey) != nil {
            UserDefaults.standard.removeObject(forKey: persistenceKey)
        }
    }

    struct CachedPalette: Codable, Sendable, Equatable {
        let packedBackground: Int
        let packedText1: Int
        let packedText2: Int
        let packedText3: Int
        let packedText4: Int
        var edgeAnalysis: ArtworkEdgeAnalysis? = nil
        var isProvisional: Bool? = nil

        func asArtworkPalette() -> ArtworkPalette {
            ArtworkPalette(
                background: unpack(packedBackground),
                text1: unpack(packedText1),
                text2: unpack(packedText2),
                text3: unpack(packedText3),
                text4: unpack(packedText4),
                packedBackground: packedBackground,
                edgeAnalysis: edgeAnalysis,
                isProvisional: isProvisional
            )
        }

        static func from(_ palette: ArtworkPalette) -> CachedPalette? {
            guard let t1 = pack(palette.text1),
                  let t2 = pack(palette.text2),
                  let t3 = pack(palette.text3),
                  let t4 = pack(palette.text4) else { return nil }
            return CachedPalette(
                packedBackground: palette.packedBackground,
                packedText1: t1,
                packedText2: t2,
                packedText3: t3,
                packedText4: t4,
                edgeAnalysis: palette.edgeAnalysis,
                isProvisional: palette.isProvisional
            )
        }
    }

    /// Account scope is supplied by the caller that knows the server. A nil scope preserves
    /// the legacy global key for process-wide callers and tests.
    static func scopedID(_ id: String, scope: String?) -> String {
        guard let scope, !scope.isEmpty else { return id }
        return "\(scope)|\(id)"
    }

    static func palette(for id: String, scope: String? = nil) -> ArtworkPalette? {
        cache.palette(for: scopedID(id, scope: scope))?.asArtworkPalette()
    }

    static func store(_ palette: ArtworkPalette, for id: String, scope: String? = nil) {
        guard !id.isEmpty, let cached = CachedPalette.from(palette) else { return }
        cache.store(cached, for: scopedID(id, scope: scope))
    }

    static func clear() { cache.clear() }
    static func remove(for id: String, scope: String? = nil) { cache.remove(for: scopedID(id, scope: scope)) }

    static func persistPreparedPalettes() async { await cache.flush() }

    /// Loads the persisted palette map off the main thread. Otherwise the first
    /// lookup — typically the player or an album page on the main actor — pays
    /// for reading and bridging the whole library-sized dictionary.
    static func prewarm() { _ = cache.palette(for: "") }

    private static func unpack(_ packed: Int) -> Color {
        Color(
            red: Double((packed >> 16) & 0xFF) / 255.0,
            green: Double((packed >> 8) & 0xFF) / 255.0,
            blue: Double(packed & 0xFF) / 255.0
        )
    }

    private static func pack(_ color: Color) -> Int? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return (Int(max(0, min(1, r)) * 255) << 16)
            | (Int(max(0, min(1, g)) * 255) << 8)
            | Int(max(0, min(1, b)) * 255)
    }
}

/// All external persistence and palette coding runs outside the memory lock. The
/// serial writer snapshots revisions so an old delayed write cannot undo a clear.
nonisolated final class ArtworkPaletteCache: @unchecked Sendable {
    typealias Palette = ColorCache.CachedPalette
    private let lock = NSLock()
    private var memory: [String: Palette] = [:]
    private var stored: [String: Data]?
    private var revision: UInt64 = 0
    private var persistedRevision: UInt64 = 0
    private var pendingWrite: DispatchWorkItem?
    private let persistenceQueue = DispatchQueue(label: "app.luma.palette-persistence", qos: .utility)
    private let load: @Sendable () -> [String: Data]
    private let persist: @Sendable ([String: Data]) -> Void

    init(load: @escaping @Sendable () -> [String: Data],
         persist: @escaping @Sendable ([String: Data]) -> Void) {
        self.load = load
        self.persist = persist
    }

    func palette(for id: String) -> Palette? {
        if let cached = lock.withLock({ memory[id] }) { return cached }
        hydrate()
        guard let data = lock.withLock({ stored?[id] }),
              let cached = try? JSONDecoder().decode(Palette.self, from: data) else { return nil }
        lock.withLock {
            if stored?[id] == data { memory[id] = cached }
        }
        return cached
    }

    func store(_ palette: Palette, for id: String) {
        guard !id.isEmpty, lock.withLock({ memory[id] != palette }) else { return }
        hydrate()
        // Legacy JSON dictionaries need not have the same key order as a newly
        // encoded value. Compare the palette before deciding that disk is dirty.
        if let previous = lock.withLock({ stored?[id] }),
           (try? JSONDecoder().decode(Palette.self, from: previous)) == palette {
            let unchanged = lock.withLock {
                guard stored?[id] == previous else { return false }
                memory[id] = palette
                return true
            }
            if unchanged { return }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(palette) else { return }
        lock.withLock {
            guard memory[id] != palette else { return }
            memory[id] = palette
            guard stored?[id] != data else { return }
            stored?[id] = data
            revision &+= 1
            schedulePersistenceLocked()
        }
    }

    func clear() {
        lock.withLock {
            memory.removeAll()
            stored = [:]
            revision &+= 1
            schedulePersistenceLocked()
        }
    }

    func remove(for id: String) {
        hydrate()
        lock.withLock {
            memory[id] = nil
            guard stored?.removeValue(forKey: id) != nil else { return }
            revision &+= 1
            schedulePersistenceLocked()
        }
    }

    func flush() async {
        await withCheckedContinuation { continuation in
            persistenceQueue.async {
                self.persistSnapshot()
                continuation.resume()
            }
        }
    }

    private func hydrate() {
        guard lock.withLock({ stored == nil }) else { return }
        // UserDefaults may synchronously notify observers. Never hold our lock here,
        // including on a cold miss. A concurrent clear/store wins over this disk read.
        let loaded = load()
        lock.withLock {
            if stored == nil { stored = loaded }
        }
    }

    private func schedulePersistenceLocked() {
        pendingWrite?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.persistSnapshot() }
        pendingWrite = work
        persistenceQueue.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func persistSnapshot() {
        let snapshot: (data: [String: Data], revision: UInt64)? = lock.withLock {
            pendingWrite?.cancel()
            pendingWrite = nil
            guard revision != persistedRevision else { return nil }
            return (stored ?? [:], revision)
        }
        guard let snapshot else { return }
        persist(snapshot.data)
        lock.withLock { persistedRevision = snapshot.revision }
    }
}

import UIKit
