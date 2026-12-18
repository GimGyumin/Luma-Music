// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CryptoKit
import Synchronization

/// Content sharing preserves every public artwork path. Removing one hard link cannot
/// invalidate another track's artwork; atomic replacement never mutates shared bytes.
nonisolated enum ArtworkContentStore {
    private struct Index: Sendable {
        var files: [String: Set<URL>] = [:]
        var reconciled: Set<URL> = []
    }
    private static let index = Mutex(Index())

    static func write(_ data: Data, to destination: URL) throws {
        let digest = contentDigest(data)
        try index.withLock { state in
            try install(data, digest: digest, to: destination, files: &state.files)
        }
    }

    /// Run on a utility worker. Existing originals, derivatives and legacy artwork
    /// participate, but unrelated/invalid files are never treated as image sources.
    ///
    /// Listing, reading and hashing a library's worth of covers happens outside the lock; the
    /// lock is taken once per file to record it. Holding it for the whole directory stalled
    /// every cover download and offline save behind the scan for seconds.
    static func reconcile(directory: URL) throws {
        guard !index.withLock({ $0.reconciled.contains(directory) }) else { return }
        let files = try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        for file in files {
            try Task.checkCancellation()
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  LumaBackgroundDownloads.isValidArtwork(at: file),
                  let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
            let digest = contentDigest(data)
            try index.withLock { state in
                // A download may have replaced the file since it was read; recording the old
                // bytes would write them back over the new cover.
                guard (try? Data(contentsOf: file, options: .mappedIfSafe)) == data else { return }
                try install(data, digest: digest, to: file, files: &state.files)
            }
        }
        index.withLock { _ = $0.reconciled.insert(directory) }
    }

    private static func contentDigest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func install(_ data: Data, digest: String, to destination: URL,
                                files: inout [String: Set<URL>]) throws {
        let directory = destination.deletingLastPathComponent()
        let key = directory.standardizedFileURL.resolvingSymlinksInPath().path + "/" + digest
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        // Verify cached paths: clearing caches or replacing a cover must not link stale bytes.
        let source = files[key]?.first { candidate in
            (try? Data(contentsOf: candidate, options: .mappedIfSafe)) == data
        }
        if let source {
            if source == destination || fileIdentity(source) == fileIdentity(destination) {
                files[key, default: []].insert(destination)
                return
            }
            let staged = directory.appendingPathComponent(".artwork-link-\(UUID())")
            defer { StagedFileWrite.discard(staged) }
            try fm.linkItem(at: source, to: staged)
            try StagedFileWrite.commit(staged, to: destination)
        } else {
            // During migration the file already has the correct bytes; avoid rewriting it.
            if (try? Data(contentsOf: destination, options: .mappedIfSafe)) != data {
                try data.write(to: destination, options: .atomic)
            }
        }
        files[key, default: []].insert(destination)
    }

    static func fileIdentity(_ url: URL) -> String? {
        FileStat.read(url)?.identity
    }
}
