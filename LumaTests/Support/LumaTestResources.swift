// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Locates test fixtures in the test bundle, with a macOS source-tree fallback.
/// On a device, `#filePath` points at the Mac checkout and is not accessible
/// inside the test runner sandbox, so bundled resources are the primary path.
final class LumaTestBundleToken: NSObject {}

nonisolated enum LumaTestResources {
    static var bundle: Bundle { Bundle(for: LumaTestBundleToken.self) }

    static func fixture(_ relativePath: String, sourceFile: String = #filePath) -> URL {
        let path = relativePath as NSString
        let name = path.lastPathComponent
        let directory = path.deletingLastPathComponent
        if let url = bundle.url(
            forResource: name,
            withExtension: nil,
            subdirectory: directory.isEmpty ? nil : directory
        ) {
            return url
        }
        if let url = bundle.url(forResource: name, withExtension: nil) {
            return url
        }
        return URL(fileURLWithPath: sourceFile)
            .deletingLastPathComponent()
            .appendingPathComponent(relativePath)
    }

    /// A writable location inside the test runner's sandbox.
    static func temporaryFile(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(name)
    }
}
