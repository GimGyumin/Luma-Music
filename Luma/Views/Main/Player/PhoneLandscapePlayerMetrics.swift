// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Full-screen landscape geometry in viewport-relative units.
nonisolated struct PhoneLandscapePlayerMetrics {
    private static let controlsLeadingFraction: CGFloat = 0.4922
    private static let controlsTrailingGutterFraction: CGFloat = 0.071
    private static let referenceControlHeight: CGFloat = 706
    private static let referenceControlWidth: CGFloat = 1536
    private static let titleVerticalPoints: CGFloat = 3
    private static let scrubberTopPoints: CGFloat = 10
    private static let transportTopPoints: CGFloat = -15
    private static let volumeTopPoints: CGFloat = 1
    private static let volumeTrackPoints: CGFloat = 12
    private static let headerTrailingPoints: CGFloat = 9
    private static let footerHorizontalPoints: CGFloat = 5

    let size: CGSize
    var safeAreaInsets: EdgeInsets

    init(size: CGSize, safeAreaInsets: EdgeInsets = EdgeInsets()) {
        self.size = size
        self.safeAreaInsets = safeAreaInsets
    }

    /// Layout is expressed as fractions of the *usable* viewport, not a fixed
    /// device resolution. Dynamic Island, camera housing and the home indicator
    /// shrink the content rectangle instead of being covered by controls.
    private var contentWidth: CGFloat {
        max(0, size.width - safeAreaInsets.leading - safeAreaInsets.trailing)
    }

    private var contentHeight: CGFloat {
        max(0, size.height - safeAreaInsets.top - safeAreaInsets.bottom)
    }

    var artworkFrame: CGRect {
        let side = min(contentHeight * (420.0 / 588.0), contentWidth * (420.0 / 1280.0))
        return CGRect(x: safeAreaInsets.leading + contentWidth * (126.0 / 1280.0),
                      y: safeAreaInsets.top + contentHeight * (85.0 / 588.0),
                      width: side, height: side)
    }

    var controlsFrame: CGRect {
        let left = safeAreaInsets.leading
        let x = max(left + contentWidth * (600.0 / 1280.0), artworkFrame.maxX + 24)
        let top = safeAreaInsets.top + contentHeight * (100.0 / 588.0)
        return CGRect(x: x, y: top,
                      width: max(0, left + contentWidth - x - contentWidth * (106.0 / 1280.0)),
                      height: max(0, safeAreaInsets.top + contentHeight - top))
    }

    var immersivePhoneControlsFrame: CGRect {
        let left = max(safeAreaInsets.leading, size.width * Self.controlsLeadingFraction)
        // The safe area and the visual gutter protect the same edge.
        let right = size.width - max(safeAreaInsets.trailing, size.width * Self.controlsTrailingGutterFraction)
        let top = safeAreaInsets.top + contentHeight * 0.191
        return CGRect(x: left, y: top, width: max(0, right - left),
                      height: max(0, size.height - safeAreaInsets.bottom - top))
    }

    func immersivePhoneArtworkFrame(imageSize: CGSize) -> CGRect {
        let left = max(safeAreaInsets.leading, size.width * 0.064)
        let right = immersivePhoneControlsFrame.minX - contentWidth * 0.015
        let slot = CGRect(x: left, y: 0, width: max(0, right - left), height: size.height)
        let fitted = Self.fittedArtworkFrame(imageSize: imageSize, in: slot)
        guard !fitted.isEmpty else { return .zero }

        // Keep the visual zoom independent of the position. The leading edge
        // stays by the color extension, and any overscan is limited to the foot.
        let zoom = min(1.10, slot.width / fitted.width)
        let width = fitted.width * zoom
        let height = fitted.height * zoom
        let top = max(0, (slot.height - height) / 2)
        return CGRect(x: slot.minX, y: top, width: width, height: height)
    }

    var immersiveTitleOffset: CGFloat { size.height * (Self.titleVerticalPoints / Self.referenceControlHeight) }
    // Include the height reduction from the more compact track title.
    var immersiveScrubberTopInset: CGFloat { size.height * (Self.scrubberTopPoints / Self.referenceControlHeight) }
    var immersiveTransportTopAdjustment: CGFloat { size.height * (Self.transportTopPoints / Self.referenceControlHeight) }
    var immersiveVolumeTopAdjustment: CGFloat { size.height * (Self.volumeTopPoints / Self.referenceControlHeight) }
    var immersiveVolumeTrackHeight: CGFloat { size.height * (Self.volumeTrackPoints / Self.referenceControlHeight) }
    var immersiveHeaderTrailingOutset: CGFloat { size.width * (Self.headerTrailingPoints / Self.referenceControlWidth) }
    var immersiveFooterHorizontalOutset: CGFloat { size.width * (Self.footerHorizontalPoints / Self.referenceControlWidth) }

    static func fittedArtworkFrame(imageSize: CGSize, in slot: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, !slot.isEmpty else { return .zero }
        let scale = min(slot.width / imageSize.width, slot.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(x: slot.midX - width / 2, y: slot.midY - height / 2, width: width, height: height)
    }

    var immersiveArtworkFrame: CGRect {
        let left = max(safeAreaInsets.leading, size.width * 0.055)
        let right = min(size.width, controlsFrame.minX - contentWidth * 0.04)
        return CGRect(x: left, y: 0, width: max(0, right - left), height: size.height)
    }
}

struct LandscapePlayerInk {
    let usesDarkInk: Bool
    let primary: Color
    let secondary: Color
    let artist: Color
    let timing: Color

    init(hasBackdrop: Bool, refined: Bool, highContrast: Bool, brightArtwork: Bool, background: Color,
         defaultPrimary: Color, defaultSecondary: Color) {
        usesDarkInk = refined && (brightArtwork || background.luminance > 0.74)
        primary = hasBackdrop ? (usesDarkInk ? .black : ImmersivePlayerInk.primary) : defaultPrimary
        secondary = hasBackdrop ? (usesDarkInk ? .black.opacity(0.79) : ImmersivePlayerInk.controls) : defaultSecondary
        artist = refined && !highContrast ? (usesDarkInk ? .black.opacity(0.72) : ImmersivePlayerInk.artist) : secondary
        timing = refined && !highContrast ? (usesDarkInk ? .black.opacity(0.67) : ImmersivePlayerInk.timing) : secondary
    }
}
