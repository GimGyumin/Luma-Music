// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

struct IPadNowPlayingLayout {
    let width: CGFloat
    let height: CGFloat

    var horizontalPadding: CGFloat { min(52, max(24, width * 0.038)) }
    var columnGap: CGFloat { min(52, max(24, width * 0.037)) }
    var coverTopInset: CGFloat { min(22, max(10, height * 0.022)) }
    var artToInfoGap: CGFloat { min(40, max(12, height * 0.048)) }

    var coverSize: CGFloat {
        let widthLimit = width * 0.402
        let controlStackHeight: CGFloat = 218
        let heightLimit = height - coverTopInset - artToInfoGap - controlStackHeight
        return max(0, min(widthLimit, heightLimit, LumaWideLayout.playerCoverMax))
    }

    var controlsWidth: CGFloat {
        min(max(0, width - 2 * horizontalPadding), max(240, coverSize))
    }
}
