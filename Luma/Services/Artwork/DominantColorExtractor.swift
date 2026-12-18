// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import CoreImage
import OSLog

import UIKit

/// Extracts the dominant color from cover art by **pixel proportion** (most frequent quantized
/// color), not a washed-out area average. Results are cached in memory keyed by coverArtId and
/// persisted to UserDefaults as packed 0xRRGGBB integers so colors are available at cold start.
///
/// TODO(v2.0): UserDefaults is used intentionally here for two reasons:
///   1. Synchronous cold-start hydration in init() — SwiftData requires async context.
///   2. cachedColors() feeds WidgetSyncService for App Group sharing, which UserDefaults
///      handles natively across process boundaries. Migrating requires an async init
///      refactor and a separate widget-sync write path.
@MainActor
@Observable
final class DominantColorExtractor {
    // v19: the page seed follows the artwork's largest colored field and its overall warm
    // tone, so warm covers keep their hue instead of averaging to a gray-brown.
    private static let userDefaultsKey = "luma.dominantColor.cache.v20"
    private static let legacyUserDefaultsKeys = [
        "luma.dominantColor.cache.v19",
        "luma.dominantColor.cache.v18",
        "luma.dominantColor.cache.v17",
        "luma.dominantColor.cache.v16",
        "luma.dominantColor.cache.v15",
        "luma.dominantColor.cache.v14",
        "luma.dominantColor.cache.v13",
        "luma.dominantColor.cache.v12",
        "luma.dominantColor.cache.v11",
        "luma.dominantColor.cache.v10",
        "luma.dominantColor.cache.v9",
        "luma.dominantColor.cache.v8",
        "luma.dominantColor.cache.v7",
        "luma.dominantColor.cache.v6",
        "luma.dominantColor.cache.v5",
        "luma.dominantColor.cache.v4",
        "luma.dominantColor.cache.v3",
        "luma.dominantColor.cache.v2",
    ]
    /// User-picked colour overrides (per coverArtId).
    private static let manualColorsDefaultsKey = "luma.dominantColor.overrides"

    // Pure memoization store — not UI state. @ObservationIgnored so a cache write (on a cold-cover miss)
    // never invalidates a view that called dominantColor() during its body. Colors that drive UI flow
    // through observed @State / view-model properties (e.g. FullPlayerViewModel.dominantColor), never this.
    @ObservationIgnored private var dominantByKey: [String: Color] = [:]
    /// Packed mirror of `dominantByKey`. Keeping it in memory avoids decoding and re-encoding the entire
    /// UserDefaults dictionary for every cover processed during a library preload.
    @ObservationIgnored private var packedCache: [String: Int] = [:]
    /// Coalesces a burst of cover analyses into one persistence write.
    @ObservationIgnored private var persistenceTask: Task<Void, Never>?
    /// Bottom-strip (lower 20%) colours — the ARTIST hero only. Keyed by coverArtId but DISTINCT from `dominantByKey`, so
    /// one cover can hold both a whole-image dominant (album/player) and a bottom-strip colour (artist) with no
    /// clobber. In-memory only — re-extracted per launch, never mirrored to widgets.
    @ObservationIgnored private var stripColorByKey: [String: Color] = [:]
    /// User-picked colour overrides (per coverArtId), persisted, taking precedence over the extracted dominant.
    /// OBSERVED (unlike `dominantByKey`) so themed surfaces re-render the instant the user changes a colour.
    private var manualColors: [String: Color] = [:]
    /// Appearance-independent raw artwork analysis, keyed by coverArtId. Kept in memory only:
    /// the persistent layer still stores the packed background 0xRRGGBB (the raw identity seed),
    /// from which `RawArtworkColorAnalysis(color:)` can be rebuilt without re-running image analysis.
    @ObservationIgnored private var rawAnalysisCache: [String: RawArtworkColorAnalysis] = [:]

    /// The legacy cleanup below is a one-time migration; it used to issue 26
    /// UserDefaults removals on the main thread at every launch.
    private static let legacyCleanupKey = "luma.dominantColor.legacyCleanup.v20"

    init() {
        if !UserDefaults.standard.bool(forKey: Self.legacyCleanupKey) {
            Self.removeLegacyEntries()
            UserDefaults.standard.set(true, forKey: Self.legacyCleanupKey)
        }
        // Only packed integers are meaningful; anything else in the stored dictionaries is ignored.
        let savedDominants = UserDefaults.standard.dictionary(forKey: Self.userDefaultsKey) ?? [:]
        let packedDominants = savedDominants.compactMapValues { $0 as? Int }
        packedCache = packedDominants
        let restoredDominants = packedDominants.mapValues { Self.unpack($0) }
        dominantByKey = restoredDominants

        let savedManual = UserDefaults.standard.dictionary(forKey: Self.manualColorsDefaultsKey) ?? [:]
        let restoredManual = savedManual.compactMapValues { entry -> Color? in
            guard let packedEntry = entry as? Int else { return nil }
            return Self.unpack(packedEntry)
        }
        manualColors = restoredManual
        Logger.dominantColor.debug("Hydrated \(restoredDominants.count) dominant colors + \(restoredManual.count) overrides.")
    }

    private static func removeLegacyEntries() {
        for key in Self.legacyUserDefaultsKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // Drop pre–matte-black palette entries.
        UserDefaults.standard.removeObject(forKey: "luma.artworkPalette.cache.v1")
        UserDefaults.standard.removeObject(forKey: "luma.artworkPalette.cache.v2")
        UserDefaults.standard.removeObject(forKey: "luma.artworkPalette.cache.v3")
        UserDefaults.standard.removeObject(forKey: "luma.artworkPalette.cache.v4")
        UserDefaults.standard.removeObject(forKey: "luma.artworkPalette.cache.v5")
        UserDefaults.standard.removeObject(forKey: "luma.artworkPalette.cache.v6")
        UserDefaults.standard.removeObject(forKey: "luma.artworkPalette.cache.v7")
        UserDefaults.standard.removeObject(forKey: "luma.artworkPalette.cache.v8")
        UserDefaults.standard.removeObject(forKey: "luma.artworkPalette.cache.v9")
    }

    /// Account scope for the derived colour caches. Overrides are user data and stay
    /// global; extracted colours are scoped so two servers that reuse a cover id cannot
    /// publish each other's page colour.
    private var accountScope: String?

    func setAccountScope(_ serverID: UUID?) {
        accountScope = serverID?.uuidString
    }

    private func scoped(_ id: String) -> String {
        ColorCache.scopedID(id, scope: accountScope)
    }

    private func scoped(_ id: String, scope: String?) -> String {
        ColorCache.scopedID(id, scope: scope ?? accountScope)
    }

    /// Returns the dominant color for the given image, or Color.clear if unavailable.
    /// Checks the in-memory cache (hydrated from UserDefaults at launch) before processing.
    func dominantColor(for coverArtId: String?, image: PlatformImage?) -> Color {
        guard let artID = coverArtId else { return .clear }
        if let chosen = manualColors[artID] { return chosen }
        let scopedKey = scoped(artID)
        if let known = dominantByKey[scopedKey] { return known }
        guard let image, let analysis = extract(from: image) else { return .clear }
        dominantByKey[scopedKey] = analysis.color
        rememberPacked(analysis.packed, under: scopedKey)
        ColorCache.store(analysis.palette, for: artID, scope: accountScope)
        return analysis.color
    }

    /// Records a palette analysed off the main thread, the same way `dominantColor(for:image:)`
    /// records its own analysis. A manual override still wins.
    func dominantColor(for coverArtId: String, analyzed palette: ArtworkPalette) -> Color {
        if let chosen = manualColors[coverArtId] { return chosen }
        let scopedKey = scoped(coverArtId)
        if let known = dominantByKey[scopedKey] { return known }
        let color = Self.unpack(palette.packedBackground)
        dominantByKey[scopedKey] = color
        rememberPacked(palette.packedBackground, under: scopedKey)
        ColorCache.store(palette, for: coverArtId, scope: accountScope)
        return color
    }

    /// Synchronously returns the memoized color for an id, or nil if not yet extracted. No work.
    func cachedColor(for coverArtId: String) -> Color? {
        if let chosen = manualColors[coverArtId] { return chosen }
        return dominantByKey[scoped(coverArtId)]
    }

    /// Synchronously returns the memoized raw analysis for an id, or nil if not yet analyzed.
    /// No artwork work is performed.
    func cachedRawAnalysis(for coverArtId: String) -> RawArtworkColorAnalysis? {
        rawAnalysisCache[scoped(coverArtId)]
            ?? dominantByKey[scoped(coverArtId)].map { RawArtworkColorAnalysis(color: $0) }
    }

    /// Appearance-independent analysis of an artwork image, cached after first extraction.
    /// Does NOT apply manual color override — that is the caller's concern.
    func rawAnalysis(for coverArtId: String, image: PlatformImage?) -> RawArtworkColorAnalysis? {
        let key = scoped(coverArtId)
        if let hit = rawAnalysisCache[key] { return hit }
        guard let image, let result = AlbumColorAnalyzer.analyze(from: image) else {
            return dominantByKey[key].map { RawArtworkColorAnalysis(color: $0) }
        }
        rawAnalysisCache[key] = result.raw
        return result.raw
    }

    /// The user-picked colour override for a cover, if any (nil → the extracted dominant is used).
    func colorOverride(for coverArtId: String) -> Color? {
        manualColors[coverArtId]
    }

    /// Stores a packed color produced off-main by `packedAverageColor(from:)` and returns the Color,
    /// so callers that already extracted off the main actor don't repeat the work here.
    func storeColor(packed: Int?, for coverArtId: String, scope: String? = nil) -> Color {
        let scopedKey = scoped(coverArtId, scope: scope)
        if let known = dominantByKey[scopedKey] { return known }
        guard let packedValue = packed else { return .clear }
        let unpacked = Self.unpack(packedValue)
        dominantByKey[scopedKey] = unpacked
        rememberPacked(packedValue, under: scopedKey)
        return unpacked
    }

    /// The preload's saved palette is authoritative, including when an older
    /// thumbnail analysis already populated this cache. Manual overrides stay separate.
    func storePreparedBackground(_ packed: Int, for coverArtId: String, scope: String? = nil) {
        let scopedKey = scoped(coverArtId, scope: scope)
        dominantByKey[scopedKey] = Self.unpack(packed)
        rawAnalysisCache.removeValue(forKey: scopedKey)
        rememberPacked(packed, under: scopedKey)
    }

    /// Finish persistence before declaring initial asset preparation complete.
    /// Normal on-demand writes remain coalesced to avoid a write per image.
    ///
    /// The dictionary can hold one entry per cover in a large library. Encoding
    /// and handing it to UserDefaults on the main actor made the preparation
    /// screen freeze at the finish line; snapshot it (copy-on-write) and write
    /// on a utility worker instead.
    func persistPreparedBackgrounds() async {
        persistenceTask?.cancel()
        persistenceTask = nil
        let snapshot = packedCache
        let defaults = UserDefaults.standard
        let key = Self.userDefaultsKey
        await Task.detached(priority: .utility) {
            defaults.set(snapshot, forKey: key)
        }.value
    }

    /// Stores a bottom-strip packed color in the in-memory artist/album hero cache (not the whole-image
    /// dominant used by the full player / widgets).
    func storeBottomStripColor(packed: Int?, for coverArtId: String) -> Color {
        let scopedKey = scoped(coverArtId)
        if let known = stripColorByKey[scopedKey] { return known }
        guard let packedValue = packed else { return .clear }
        let unpacked = Self.unpack(packedValue)
        stripColorByKey[scopedKey] = unpacked
        return unpacked
    }

    /// Off-main majority-color extraction (packed 0xRRGGBB). `nonisolated` so it runs inside `Task.detached`.
    nonisolated static func packedAverageColor(from image: PlatformImage) -> Int? {
        AlbumColorAnalyzer.packedBackground(from: image, bottomStrip: false)
    }

    /// Returns all persisted packed 0xRRGGBB colors keyed by coverArtId.
    /// Used by WidgetSyncService to mirror the cache to the App Group shared container.
    func cachedColors() -> [String: Int] {
        guard let prefix = accountScope.map({ "\($0)|" }) else { return packedCache }
        var result: [String: Int] = [:]
        for (key, value) in packedCache where key.hasPrefix(prefix) {
            result[String(key.dropFirst(prefix.count))] = value
        }
        return result
    }

    /// Drops every derived value for one cover. The whole-image dominant, the artist
    /// bottom-strip colour, the raw analysis and the palette cache are separate stores;
    /// leaving any of them behind makes a replaced cover keep its old tint on one surface.
    func invalidate(for coverArtId: String?) {
        guard let artID = coverArtId else { return }
        let scopedKey = scoped(artID)
        dominantByKey.removeValue(forKey: scopedKey)
        stripColorByKey.removeValue(forKey: scopedKey)
        rawAnalysisCache.removeValue(forKey: scopedKey)
        forgetPacked(under: scopedKey)
        ColorCache.remove(for: artID, scope: accountScope)
    }

    func clearCache() {
        persistenceTask?.cancel()
        persistenceTask = nil
        dominantByKey.removeAll()
        packedCache.removeAll()
        stripColorByKey.removeAll()
        rawAnalysisCache.removeAll()
        let store = UserDefaults.standard
        store.removeObject(forKey: Self.userDefaultsKey)
        ColorCache.clear()
    }

    // MARK: - Private

    /// Splits a packed 0xRRGGBB value into its three 8-bit channels, each scaled to 0...1.
    static func unpack(_ packed: Int) -> Color {
        func channel(shiftedBy bits: Int) -> Double {
            Double((packed >> bits) & 0xFF) / 255.0
        }
        return Color(red: channel(shiftedBy: 16), green: channel(shiftedBy: 8), blue: channel(shiftedBy: 0))
    }

    private func rememberPacked(_ packed: Int, under key: String) {
        // Every track change re-stores the prepared background. Rewriting the
        // whole library-sized dictionary for an unchanged value was pure waste.
        guard packedCache[key] != packed else { return }
        packedCache[key] = packed
        schedulePersistence()
    }

    private func forgetPacked(under key: String) {
        guard packedCache.removeValue(forKey: key) != nil else { return }
        schedulePersistence()
    }

    private func schedulePersistence() {
        persistenceTask?.cancel()
        persistenceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return }
            guard let self else { return }
            // Snapshot (copy-on-write) on the main actor; encode and write the
            // one-entry-per-cover dictionary on a utility worker.
            let snapshot = self.packedCache
            let key = Self.userDefaultsKey
            self.persistenceTask = nil
            await Task.detached(priority: .utility) {
                UserDefaults.standard.set(snapshot, forKey: key)
            }.value
        }
    }

    /// Direct lookups for a few covers. `cachedColors()` walks every stored
    /// colour, which the widget sync used to do on each track start.
    func cachedColors(for coverArtIds: [String]) -> [String: Int] {
        var found: [String: Int] = [:]
        for coverID in coverArtIds {
            guard let packed = packedCache[scoped(coverID)] else { continue }
            found[coverID] = packed
        }
        return found
    }

    private func extract(from image: PlatformImage, bottomStrip: Bool = false) -> (color: Color, packed: Int, palette: ArtworkPalette)? {
        guard let palette = AlbumColorAnalyzer.generateArtworkPalette(from: image, bottomStrip: bottomStrip) else {
            return nil
        }
        return (
            color: Self.unpack(palette.packedBackground),
            packed: palette.packedBackground,
            palette: palette
        )
    }
}
