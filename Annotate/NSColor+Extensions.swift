import SwiftUI

extension NSColor {
    /// Returns a contrasting color (black or white) based on the brightness of the original color
    /// - Returns: White for dark colors, black for light colors
    func contrastingColor() -> NSColor {
        luminance < 0.6 ? .white : .black
    }

    /// Brightness from 0 (black) to 1 (white), weighting the sRGB components by the standard
    /// coefficients from the WCAG 2.0 specification. A color that can't be converted to sRGB
    /// reads as 0, so it is treated as dark.
    var luminance: CGFloat {
        guard let rgbColor = self.usingColorSpace(.sRGB) else { return 0 }
        return 0.2126 * rgbColor.redComponent + 0.7152 * rgbColor.greenComponent
            + 0.0722 * rgbColor.blueComponent
    }

    /// Whether the color is black or close enough to disappear on the blackboard. Saturated dark
    /// colors, such as navy, are not: they keep their hue.
    var isNearBlack: Bool {
        guard let rgb = usingColorSpace(.sRGB) else { return false }
        return max(rgb.redComponent, rgb.greenComponent, rgb.blueComponent) <= 0.25
    }

    /// Whether the color is white or close enough to disappear on the whiteboard.
    var isNearWhite: Bool {
        guard let rgb = usingColorSpace(.sRGB) else { return false }
        return min(rgb.redComponent, rgb.greenComponent, rgb.blueComponent) >= 0.8
    }

    /// The color as an edited palette slot stores it: sRGB, opaque, and rounded to 8 bits per
    /// component, so it reads back from `hex` unchanged. Nil for a color with no sRGB form,
    /// such as a pattern.
    var opaqueSRGB: NSColor? {
        usingColorSpace(.sRGB).flatMap { NSColor(hex: CaptureRecord.hex($0.withAlphaComponent(1))) }
    }

    /// An opaque sRGB color from `#RRGGBB`. Nil for anything else.
    convenience init?(hex: String) {
        let digits = hex.dropFirst()
        guard hex.hasPrefix("#"), digits.count == 6, digits.allSatisfy(\.isHexDigit),
            let value = Int(digits, radix: 16)
        else { return nil }
        self.init(
            srgbRed: CGFloat(value >> 16 & 0xff) / 255,
            green: CGFloat(value >> 8 & 0xff) / 255,
            blue: CGFloat(value & 0xff) / 255,
            alpha: 1)
    }

    /// Compares two colors for approximate equality within a small tolerance
    func isClose(to other: NSColor) -> Bool {
        guard let c1 = self.usingColorSpace(.deviceRGB),
            let c2 = other.usingColorSpace(.deviceRGB)
        else { return false }
        return abs(c1.redComponent - c2.redComponent) < 0.01
            && abs(c1.greenComponent - c2.greenComponent) < 0.01
            && abs(c1.blueComponent - c2.blueComponent) < 0.01
    }
}
