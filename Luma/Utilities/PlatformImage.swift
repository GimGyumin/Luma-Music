// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import UIKit
typealias PlatformImage = UIImage

import SwiftUI

extension PlatformImage {
    /// Compressed JPEG size is not representative of the retained pixel buffer.
    nonisolated var decodedMemoryCost: Int {
        if let cgImage { return cgImage.bytesPerRow * cgImage.height }
        return Int(ceil(size.width * scale)) * Int(ceil(size.height * scale)) * 4
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        self.init(uiImage: platformImage)
    }
}
