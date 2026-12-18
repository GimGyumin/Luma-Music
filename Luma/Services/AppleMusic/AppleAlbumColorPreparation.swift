// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation
import SwiftSonic

@MainActor
enum AppleAlbumColorPreparation {
    /// The provider persists matched palettes under the same account and album ID used by album pages.
    static func prepare(
        albums: [AlbumID3], serverID: UUID, storefront: String, defaults: UserDefaults = .standard,
        canContinue: () -> Bool,
        lookup: @escaping @Sendable (AppleAlbumMatch, String) async -> Void,
        progress: (Int, Int) -> Void
    ) async {
        let key = "luma.artwork.appleAlbumColorsPrepared.\(serverID.uuidString).\(storefront)"
        guard !defaults.bool(forKey: key), !albums.isEmpty, !Task.isCancelled, canContinue() else { return }

        var seen = Set<String>()
        let entries = albums.filter { seen.insert($0.id).inserted }
        progress(0, entries.count)
        guard !Task.isCancelled, canContinue() else { return }
        let reportStride = max(1, entries.count / 100)
        let completed = await withTaskGroup(of: Void.self) { group in
            var remaining = entries.makeIterator()
            func enqueue(_ album: AlbumID3) {
                group.addTask {
                    guard !Task.isCancelled, let match = AppleAlbumMatch(album: album) else { return }
                    await lookup(match, "\(serverID.uuidString)|\(album.id)")
                }
            }
            for _ in 0..<2 {
                if let album = remaining.next() { enqueue(album) }
            }
            var completed = 0
            while await group.next() != nil {
                guard !Task.isCancelled, canContinue() else {
                    group.cancelAll()
                    break
                }
                completed += 1
                if completed % reportStride == 0 || completed == entries.count {
                    progress(completed, entries.count)
                }
                guard !Task.isCancelled, canContinue() else {
                    group.cancelAll()
                    break
                }
                if let album = remaining.next() { enqueue(album) }
            }
            return completed
        }
        if completed == entries.count, !Task.isCancelled, canContinue() {
            defaults.set(true, forKey: key)
        }
    }
}
