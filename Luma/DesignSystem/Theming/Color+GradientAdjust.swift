// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Colour helpers behind the playlist gradient covers: reading a colour back as sRGB so a derived base can
/// be stored, and making hue/saturation/brightness variants so a whole gradient can grow from one colour.
/// Both go through UIKit, which resolves asset and wide-gamut colours reliably.
extension Color {
    /// sRGB components in `0...1`, or `nil` if the color can't be resolved to RGB.
    var rgbComponents: (red: Double, green: Double, blue: Double)? {
        var redChannel: CGFloat = 0
        var greenChannel: CGFloat = 0
        var blueChannel: CGFloat = 0
        var alphaChannel: CGFloat = 0
        let platformColor = UIColor(self)
        let resolved = platformColor.getRed(&redChannel, green: &greenChannel, blue: &blueChannel, alpha: &alphaChannel)
        return resolved ? (Double(redChannel), Double(greenChannel), Double(blueChannel)) : nil
    }

    /// Shifts the colour in HSB space: the hue wraps around the wheel while saturation and brightness are
    /// held inside `0...1`. Gradient stops (lighter, darker, hue-rotated) are built this way. A colour that
    /// can't be read as HSB comes back unchanged.
    func adjusted(hue dh: Double = 0, saturation ds: Double = 0, brightness db: Double = 0) -> Color {
        guard let hsb = hsbComponents else { return self }
        let turned = (hsb.hue + dh).truncatingRemainder(dividingBy: 1)
        return Color(
            hue: turned < 0 ? turned + 1 : turned,
            saturation: Self.unitClamped(hsb.saturation + ds),
            brightness: Self.unitClamped(hsb.brightness + db)
        )
    }

    /// Livens up a derived base colour (an average of artwork pixels is often dull). Saturation moves part of
    /// the way towards full, `s + (1 - s) * k`, so grey colours gain a lot and vivid ones barely change, and it
    /// can never overshoot. Brightness gets a floor of 0.30 so dark averages don't turn to mud. The brand
    /// default never goes through here. A colour that can't be read as HSB comes back unchanged.
    func vibranceBoosted(_ k: Double = 0.5) -> Color {
        guard let hsb = hsbComponents else { return self }
        let strength = max(0, k)
        let saturation = hsb.saturation + (1 - hsb.saturation) * strength
        let brightness = max(hsb.brightness, 0.30)
        return Color(hue: hsb.hue, saturation: min(saturation, 1), brightness: min(brightness, 1))
    }

    private static func unitClamped(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}
