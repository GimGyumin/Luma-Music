// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Darwin
import Foundation

/// Bulk I/O is staged on a worker in the destination filesystem. The owner may then
/// validate its account/generation and perform a single atomic rename without copying bytes.
nonisolated enum StagedFileWrite {
    static func stage(_ data: Data, beside destination: URL) throws -> URL {
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appendingPathComponent(".luma-staged-\(UUID().uuidString)")
        do { try data.write(to: staged, options: .withoutOverwriting); return staged }
        catch { discard(staged); throw error }
    }

    static func commit(_ staged: URL, to destination: URL) throws {
        let result = staged.withUnsafeFileSystemRepresentation { source in
            destination.withUnsafeFileSystemRepresentation { target in
                guard let source, let target else { return Int32(-1) }
                return Darwin.rename(source, target)
            }
        }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    static func discard(_ staged: URL) { try? FileManager.default.removeItem(at: staged) }
}
