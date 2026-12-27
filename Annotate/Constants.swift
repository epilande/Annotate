import Cocoa
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let toggleOverlay = Self("toggleOverlay")
    static let toggleAlwaysOnMode = Self("toggleAlwaysOnMode")
}

/// A position in the color palette, 1 to 10. Number keys, Shortcuts actions, links, and stored
/// color shortcuts all name a color by its slot, whatever color the slot holds. `PaletteStore`
/// has each slot's current color; the colors here are the ones Annotate ships with.
enum PaletteSlot: Int, CaseIterable, Sendable {
    case slot1 = 1, slot2, slot3, slot4, slot5, slot6, slot7, slot8, slot9, slot10

    /// The number key that picks the slot: its own number, or 0 for slot 10. Everywhere else,
    /// slot 10 goes by 10.
    var digit: Int { rawValue % 10 }

    /// The color the slot holds until the user edits it, and again after a reset.
    var factoryColor: NSColor {
        switch self {
        case .slot1: return .systemRed
        case .slot2: return .systemOrange
        case .slot3: return .systemYellow
        case .slot4: return .systemGreen
        case .slot5: return .cyan
        case .slot6: return .systemBlue
        case .slot7: return .systemIndigo
        case .slot8: return .magenta
        case .slot9: return .white
        case .slot10: return .black
        }
    }

    /// What `factoryColor` is called. An edited slot is named for its color: see
    /// `PaletteStore.name(of:)`.
    var factoryName: String {
        switch self {
        case .slot1: return "Red"
        case .slot2: return "Orange"
        case .slot3: return "Yellow"
        case .slot4: return "Green"
        case .slot5: return "Cyan"
        case .slot6: return "Blue"
        case .slot7: return "Indigo"
        case .slot8: return "Magenta"
        case .slot9: return "White"
        case .slot10: return "Black"
        }
    }
}

/// The palette Annotate ships with. The cursor's Effect Color presets always come from it, so
/// editing a slot never changes them.
let factoryPalette: [NSColor] = PaletteSlot.allCases.map(\.factoryColor)

/// Seconds an annotation stays at full opacity in Fade Mode before it starts to fade out.
/// The default is the hold Fade Mode has always used.
let defaultFadeDelay: TimeInterval = 0.625
let fadeDelayRange: ClosedRange<TimeInterval> = 0.25...5

/// Formats a fade delay for the Settings slider, e.g. "0.625s" or "2s".
func fadeDelayLabel(_ seconds: TimeInterval) -> String {
    String(format: "%gs", seconds)
}

let defaultTextAnnotationFontSize: CGFloat = 18
let textAnnotationFontSizeRange: ClosedRange<CGFloat> = 12...120

/// Matches the quick-picker stroke ladder (`QuickPickerView.widthOptions` max 24).
let lineWidthRange: ClosedRange<CGFloat> = 0.5...24

/// 14 pt reproduces counters' original 15 pt radius / 2.5 pt stroke; the badge
/// scales from here (see `CounterAnnotation.radius`).
let soundEffectVolume: Float = 0.2

let defaultCounterFontSize: CGFloat = 14
let counterFontSizeRange: ClosedRange<CGFloat> = 12...60
