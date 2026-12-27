import Cocoa

/// Names a color for labels, tooltips, and VoiceOver.
@MainActor
enum ColorName {
    /// A color's red, green, and blue in sRGB, 0 to 255.
    private typealias Components = [Int]

    /// The name of the matching palette, system, Apple, or Crayons color, or AppKit's rough
    /// description of the color ("Azure") when none matches.
    static func describe(_ color: NSColor) -> String {
        if let target = components(of: color),
            let match = known.first(where: { isMatch($0.components, target) })
        {
            return match.name
        }
        return color.accessibilityName.capitalized
    }

    /// Named colors in the order they are tried, so the palette's own names come first.
    private static let known: [(name: String, components: Components)] = {
        let palette = PaletteSlot.allCases.map { ($0.factoryName, $0.factoryColor) }
        let system: [(String, NSColor)] = [
            ("Mint", .systemMint), ("Teal", .systemTeal), ("Cyan", .systemCyan), ("Blue", .systemBlue),
            ("Purple", .systemPurple), ("Pink", .systemPink), ("Brown", .systemBrown), ("Gray", .systemGray),
        ]
        let lists: [(String, NSColor)] = ["Apple", "Crayons"].flatMap { listName in
            let list = NSColorList(named: listName)
            return (list?.allKeys ?? []).compactMap { key in list?.color(withKey: key).map { (key, $0) } }
        }
        return (palette + system).flatMap { name, color in variants(of: color).map { (name, $0) } }
            + lists.compactMap { name, color in components(of: color).map { (name, $0) } }
    }()

    /// A system color differs in Dark Mode and with Increase Contrast on.
    private static func variants(of color: NSColor) -> [Components] {
        let appearances: [NSAppearance.Name] = [
            .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
        ]
        return appearances.compactMap { name in
            var resolved: Components?
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance { resolved = components(of: color) }
            return resolved
        }
    }

    private static func components(of color: NSColor) -> Components? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int(($0 * 255).rounded()) }
    }

    /// Allows for rounding between color spaces.
    private static func isMatch(_ first: Components, _ second: Components) -> Bool {
        zip(first, second).allSatisfy { abs($0 - $1) <= 2 }
    }
}
