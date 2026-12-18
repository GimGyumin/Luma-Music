// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import AppIntents
import OSLog
import UIKit

extension AlbumDetailContentView {
    var usesDesktopDetail: Bool {
        LumaWideLayout.usesDesktopDetail(horizontalSizeClass: horizontalSizeClass)
    }

    var usesWideIPadAlbum: Bool {
        LumaDashboardLayout.usesIPadLayout(for: horizontalSizeClass)
    }

    var usesExpandedPhoneAlbum: Bool {
        LumaDashboardLayout.isExpandedPhoneCanvas(horizontal: horizontalSizeClass, vertical: verticalSizeClass)
    }

    var usesSwiftUIAlbumLifecycle: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    var albumContentVisible: Bool { didRevealAlbumContent }

    var albumContentReady: Bool {
        guard let viewModel, viewModel.isPrimaryContentReady || !viewModel.isLoading else { return false }
        if usesSwiftUIAlbumLifecycle || appleArtworkWaitExpired { return true }
        guard let request = appleArtworkRequest else { return true }
        return appleArtworkResolution?.request == request
    }

    func adoptPageWidth(_ width: CGFloat) {
        guard viewModel?.acceptsPresentationUpdates != false else { return }
        pageWidth = width
    }
}
