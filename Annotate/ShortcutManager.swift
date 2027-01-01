import AppKit
@preconcurrency import KeyboardShortcuts

extension Notification.Name {
    static let shortcutsDidChange = Notification.Name("shortcutsDidChange")
}

/// A logical key and its meaningful modifiers. Empty keys represent an explicitly cleared binding.
struct ShortcutBinding: Equatable, Hashable {
    let key: String
    let modifiers: NSEvent.ModifierFlags

    static let unassigned = ShortcutBinding("")
    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(_ key: String, modifiers: NSEvent.ModifierFlags = []) {
        self.key = Self.normalizedKey(key)
        self.modifiers = key.isEmpty ? [] : modifiers.intersection(Self.relevantModifiers)
    }

    static func normalizedKey(_ key: String) -> String {
        key == "\u{8}" || key == "\u{f728}" ? "\u{7f}" : key.lowercased()
    }

    init?(event: NSEvent) {
        guard let chord = KeyChord(event: event) else { return nil }
        self.init(chord: chord)
    }

    init?(globalShortcut: KeyboardShortcuts.Shortcut) {
        guard let keyCode = CGKeyCode(exactly: globalShortcut.carbonKeyCode),
            let cgEvent = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true)
        else { return nil }
        // Translate through the current layout, including Shift punctuation, without posting a key.
        cgEvent.flags = CGEventFlags(rawValue: UInt64(globalShortcut.modifiers.rawValue))
        guard let event = NSEvent(cgEvent: cgEvent) else { return nil }
        self.init(event: event)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(modifiers.rawValue)
    }

    /// Stands in for the space bar in keycaps, where "Space" would be the widest label by far.
    /// `Text(keycap:)` draws it, and `spokenLabel(for:)` turns it back into a word.
    static let spaceGlyph = "␣"

    /// A `displayValue` as VoiceOver and prose should say it.
    static func spokenLabel(for displayValue: String) -> String {
        displayValue.replacingOccurrences(of: spaceGlyph, with: "Space")
    }

    var displayValue: String {
        guard !key.isEmpty else { return "" }
        let label: String
        switch key {
        case " ": label = Self.spaceGlyph
        case "\u{7f}": label = "⌫"
        case "\r": label = "↩"
        case "\t": label = "⇥"
        case "\u{1b}": label = "Esc"
        case "\u{f700}": label = "↑"
        case "\u{f701}": label = "↓"
        case "\u{f702}": label = "←"
        case "\u{f703}": label = "→"
        case "\u{f729}": label = "Home"
        case "\u{f72b}": label = "End"
        case "\u{f72c}": label = "Page Up"
        case "\u{f72d}": label = "Page Down"
        default:
            if let scalar = key.unicodeScalars.first, (0xf704...0xf726).contains(scalar.value) {
                label = "F\(scalar.value - 0xf704 + 1)"
            } else {
                label = modifiers.isEmpty ? key : key.uppercased()
            }
        }
        return (modifiers.contains(.control) ? "⌃" : "")
            + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "")
            + (modifiers.contains(.command) ? "⌘" : "") + label
    }

    var menuKeyEquivalent: String { key == "\u{7f}" ? "\u{8}" : key }

    var isReserved: Bool {
        if key == "\u{1b}" || key == "\t" || key == "\r" { return true }
        // Exactly Command, or any chord with Option, is free for Clear All or another action.
        if key == "\u{7f}" { return modifiers != .command && !modifiers.contains(.option) }
        guard modifiers.contains(.command) else { return false }
        // Match the fixed handlers' modifier rules, including selection commands which
        // currently accept additional modifiers. Unrelated chords remain available.
        switch key {
        case "a", "c", "x", "v", "d", "w", "z": return true
        case "b", "=", "+", "-", "_": return modifiers.isDisjoint(with: [.option, .control])
        case "r": return modifiers.isDisjoint(with: [.option, .shift])
        case "q", ",": return modifiers == .command
        default: return false
        }
    }

}

enum ShortcutKey: String, CaseIterable {
    case pen = "p"
    case arrow = "a"
    case line = "l"
    case highlighter = "h"
    case rectangle = "r"
    case circle = "o"
    case filledRectangle
    case filledCircle
    case redact = "x"
    case counter = "n"
    case text = "t"
    case select = "v"
    case eraser = "e"
    case colorPicker = "c"
    case lineWidthPicker = "w"
    case toggleBoard = "b"
    case toggleClickEffects = "k"
    case toggleBackgroundDimming = "toggleBackgroundDimming"
    case toggleFade
    case toggleToolbar
    case decreaseSize
    case increaseSize
    case clearAll
    case captureScreen
    case captureArea
    // One per palette slot, in palette order. Unassigned by default (#147). The raw value names
    // the stored preference.
    case color1
    case color2
    case color3
    case color4
    case color5
    case color6
    case color7
    case color8
    case color9
    case color10

    /// The per-color actions, in palette order.
    static let colorActions: [ShortcutKey] = PaletteSlot.allCases.map(ShortcutKey.color)

    /// The action that picks `slot`.
    static func color(_ slot: PaletteSlot) -> ShortcutKey {
        switch slot {
        case .slot1: return .color1
        case .slot2: return .color2
        case .slot3: return .color3
        case .slot4: return .color4
        case .slot5: return .color5
        case .slot6: return .color6
        case .slot7: return .color7
        case .slot8: return .color8
        case .slot9: return .color9
        case .slot10: return .color10
        }
    }

    /// The palette slot this action picks, or nil for every other action.
    var paletteSlot: PaletteSlot? {
        PaletteSlot.allCases.first { Self.color($0) == self }
    }

    /// Actions whose default binding arrived after users could already customize shortcuts.
    /// An existing custom binding on the same key wins over the new default (see `init`).
    static let newlyEditable: [ShortcutKey] = [
        .toggleFade, .toggleToolbar, .decreaseSize, .increaseSize, .clearAll, .redact, .captureScreen,
        .captureArea, .filledRectangle, .filledCircle,
    ] + colorActions

    var defaultBinding: ShortcutBinding {
        switch self {
        case .toggleBackgroundDimming: return .unassigned
        case .color1, .color2, .color3, .color4, .color5, .color6, .color7, .color8, .color9,
            .color10:
            return .unassigned
        case .filledRectangle: return ShortcutBinding("r", modifiers: .shift)
        case .filledCircle: return ShortcutBinding("o", modifiers: .shift)
        case .toggleFade: return ShortcutBinding(" ")
        case .toggleToolbar: return ShortcutBinding("t", modifiers: [.option, .command])
        case .decreaseSize: return ShortcutBinding("[")
        case .increaseSize: return ShortcutBinding("]")
        case .clearAll: return ShortcutBinding("\u{7f}", modifiers: .command)
        case .captureScreen: return ShortcutBinding("s", modifiers: .command)
        case .captureArea: return ShortcutBinding("s", modifiers: [.shift, .command])
        default: return ShortcutBinding(rawValue)
        }
    }

    var defaultKey: String { defaultBinding.key }

    /// What Settings and messages call the action. A color's follows its slot's current color.
    @MainActor
    var displayName: String {
        switch self {
        case .pen: return "Pen"
        case .arrow: return "Arrow"
        case .line: return "Line"
        case .highlighter: return "Highlighter"
        case .rectangle: return "Rectangle"
        case .circle: return "Oval"
        case .filledRectangle: return "Filled Rectangle"
        case .filledCircle: return "Filled Oval"
        case .redact: return "Redact"
        case .counter: return "Counter"
        case .text: return "Text"
        case .select: return "Select"
        case .eraser: return "Eraser"
        case .colorPicker: return "Color Picker"
        case .lineWidthPicker: return "Line Width"
        case .toggleBoard: return "Toggle Board"
        case .toggleClickEffects: return "Toggle Cursor Highlight"
        case .toggleBackgroundDimming: return "Toggle Background Dimming"
        case .toggleFade: return "Toggle Fade Mode"
        case .toggleToolbar: return "Toggle Toolbar"
        case .decreaseSize: return "Decrease Size"
        case .increaseSize: return "Increase Size"
        case .clearAll: return "Clear All"
        case .captureScreen: return "Capture Screen"
        case .captureArea: return "Capture Area"
        case .color1, .color2, .color3, .color4, .color5, .color6, .color7, .color8, .color9,
            .color10:
            return paletteSlot.map { PaletteStore.current.label(for: $0) } ?? ""
        }
    }
}

@MainActor
class ShortcutManager: @unchecked Sendable {
    static var shared = ShortcutManager()

    private let settings: SettingsStore
    private let globalShortcutProvider: @MainActor (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut?
    private static let globalActions: [(name: KeyboardShortcuts.Name, label: String)] = [
        (.toggleOverlay, "Activation Shortcut"),
        (.toggleAlwaysOnMode, "Always-On Mode")
    ]

    init(userDefaults: UserDefaults = SettingsStore.standard.defaults,
         globalShortcutProvider: @escaping @MainActor (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? = KeyboardShortcuts.getShortcut) {
        self.settings = SettingsStore(defaults: userDefaults)
        self.globalShortcutProvider = globalShortcutProvider
        makeRoomForBlueShortcut()
        moveClearAllToCommandDelete()
        keepDimmingShortcutShowingSpotlight()
        // Existing assignments win over newly introduced defaults. Persist the unbound state
        // so clearing the old assignment later does not silently enable a second action.
        // Every other action counts, including other newly editable ones a user already customized.
        // An unassigned default can't conflict, so there is nothing to persist for it.
        for action in ShortcutKey.newlyEditable
        where !action.defaultBinding.key.isEmpty && !settings.hasValue(for: .shortcut(action)) {
            if ShortcutKey.allCases.contains(where: { $0 != action && binding(for: $0) == action.defaultBinding })
                || globalShortcutConflict(for: action.defaultBinding) != nil {
                settings[.shortcut(action)] = .unassigned
            }
        }
    }

    /// Moves the shortcuts 1.9.0 stored for indigo, magenta, white, and black from slots 6 to 9
    /// to 7 to 10, so each key still picks its color now that blue is slot 6. Runs once.
    private func makeRoomForBlueShortcut() {
        guard !settings[.colorShortcutsIncludeBlue] else { return }
        // Last slot first, so each one is read before it is overwritten.
        let moves: [(from: ShortcutKey, to: ShortcutKey)] = [
            (.color9, .color10), (.color8, .color9), (.color7, .color8), (.color6, .color7),
        ]
        for (from, to) in moves {
            if settings.hasValue(for: .shortcut(from)) {
                settings[.shortcut(to)] = settings[.shortcut(from)]
            } else {
                settings.removeValue(for: .shortcut(to))
            }
        }
        settings.removeValue(for: .shortcut(.color6))
        settings[.colorShortcutsIncludeBlue] = true
    }

    /// Moves Clear All from Option + Delete, its default up to 1.9.0, to the current default,
    /// whether the old one was stored or only implied. Custom and cleared bindings stay. When
    /// something else already has the new default, Clear All keeps Option + Delete. Runs once,
    /// so choosing Option + Delete afterwards sticks.
    private func moveClearAllToCommandDelete() {
        guard !settings[.clearAllUsesCommandDelete] else { return }
        let oldDefault = ShortcutBinding("\u{7f}", modifiers: .option)
        let newDefault = ShortcutKey.clearAll.defaultBinding
        // With nothing stored, `binding(for:)` already reads as the new default.
        if [oldDefault, newDefault].contains(binding(for: .clearAll)) {
            if isShortcutTaken(newDefault, excluding: .clearAll), !isShortcutTaken(oldDefault, excluding: .clearAll) {
                settings[.shortcut(.clearAll)] = oldDefault
            } else {
                settings.removeValue(for: .shortcut(.clearAll))
            }
        }
        settings[.clearAllUsesCommandDelete] = true
    }

    /// Up to 1.10.0 Toggle Background Dimming also turned the spotlight on. Keeps that for users
    /// who already have the shortcut. Runs once, so a shortcut assigned later only dims.
    private func keepDimmingShortcutShowingSpotlight() {
        guard !settings.hasValue(for: .dimmingShortcutShowsSpotlight) else { return }
        settings[.dimmingShortcutShowsSpotlight] = !binding(for: .toggleBackgroundDimming).key.isEmpty
    }

    func binding(for tool: ShortcutKey) -> ShortcutBinding {
        settings[.shortcut(tool)]
    }

    /// The logical key, for callers that do not need modifiers (such as picker release tracking).
    func getShortcut(for tool: ShortcutKey) -> String { binding(for: tool).key }

    @discardableResult
    func setShortcut(_ key: String, for tool: ShortcutKey) -> Bool {
        setShortcut(ShortcutBinding(key), for: tool)
    }

    @discardableResult
    func setShortcut(_ binding: ShortcutBinding, for tool: ShortcutKey) -> Bool {
        guard !binding.isReserved, !isShortcutTaken(binding, excluding: tool) else { return false }
        settings[.shortcut(tool)] = binding
        NotificationCenter.default.post(name: .shortcutsDidChange, object: nil)
        return true
    }

    func clearShortcut(tool: ShortcutKey) {
        setShortcut(.unassigned, for: tool)
    }

    func matches(_ key: String, tool: ShortcutKey) -> Bool {
        !key.isEmpty && binding(for: tool) == ShortcutBinding(key)
    }

    func matches(_ chord: KeyChord, tool: ShortcutKey) -> Bool {
        binding(for: tool).matches(chord)
    }

    func action(for chord: KeyChord) -> ShortcutKey? {
        ShortcutKey.allCases.first { binding(for: $0).matches(chord) }
    }

    @discardableResult
    func resetToDefault(tool: ShortcutKey) -> Bool {
        guard !isShortcutTaken(tool.defaultBinding, excluding: tool) else { return false }
        settings.removeValue(for: .shortcut(tool))
        NotificationCenter.default.post(name: .shortcutsDidChange, object: nil)
        return true
    }

    func resetAllToDefault() {
        ShortcutKey.allCases.forEach { tool in
            settings.removeValue(for: .shortcut(tool))
            if globalShortcutConflict(for: tool.defaultBinding) != nil {
                settings[.shortcut(tool)] = .unassigned
            }
        }
        NotificationCenter.default.post(name: .shortcutsDidChange, object: nil)
    }

    /// A digit that **Use number keys for colors** left alone because another action already had it.
    struct SkippedColorDigit: Equatable {
        let slot: PaletteSlot
        let digit: String
        /// The display name of the action or global shortcut that has the digit.
        let owner: String
    }

    /// Binds each palette color to its number key: 1 to 9, then 0 for color 10.
    /// It first clears every color's number key, so it always restores palette order, even
    /// after colors swapped numbers. A digit bound to any other action stays where it is, and
    /// that color keeps a binding that isn't a number key, or is left unassigned. Returns the
    /// digits that were left alone.
    @discardableResult
    func assignDigitsToColors() -> [SkippedColorDigit] {
        for action in ShortcutKey.colorActions where Self.pickerDigit(of: binding(for: action)) != nil {
            settings[.shortcut(action)] = .unassigned
        }
        var skipped: [SkippedColorDigit] = []
        for slot in PaletteSlot.allCases {
            let digit = ShortcutBinding(String(slot.digit))
            guard !setShortcut(digit, for: .color(slot)) else { continue }
            let owner = ShortcutKey.allCases.first { $0 != .color(slot) && binding(for: $0) == digit }
            skipped.append(
                SkippedColorDigit(
                    slot: slot,
                    digit: digit.key,
                    owner: owner?.displayName ?? globalShortcutConflict(for: digit) ?? ""))
        }
        NotificationCenter.default.post(name: .shortcutsDidChange, object: nil)
        return skipped
    }

    /// Records `newBinding` for a color action. When another color already has it, the two
    /// colors trade bindings, so a number moves between colors in one step. Any other conflict
    /// is rejected, as `setShortcut` rejects it.
    @discardableResult
    func setColorShortcut(_ newBinding: ShortcutBinding, for action: ShortcutKey) -> Bool {
        guard action.paletteSlot != nil, !newBinding.key.isEmpty, !newBinding.isReserved,
            globalShortcutConflict(for: newBinding) == nil,
            let other = ShortcutKey.colorActions.first(where: { $0 != action && binding(for: $0) == newBinding })
        else { return setShortcut(newBinding, for: action) }
        settings[.shortcut(other)] = binding(for: action)
        settings[.shortcut(action)] = newBinding
        NotificationCenter.default.post(name: .shortcutsDidChange, object: nil)
        return true
    }

    /// The digit a binding puts on a bare number key, or nil.
    static func pickerDigit(of binding: ShortcutBinding) -> Int? {
        guard binding.modifiers.isEmpty, binding.key.count == 1, let digit = Int(binding.key)
        else { return nil }
        return digit
    }

    func isShortcutTaken(_ key: String, excluding tool: ShortcutKey) -> Bool {
        isShortcutTaken(ShortcutBinding(key), excluding: tool)
    }

    func isShortcutTaken(_ binding: ShortcutBinding, excluding tool: ShortcutKey) -> Bool {
        guard !binding.key.isEmpty else { return false }
        return globalShortcutConflict(for: binding) != nil
            || ShortcutKey.allCases.contains { $0 != tool && self.binding(for: $0) == binding }
    }

    func globalShortcutConflict(for binding: ShortcutBinding, excluding name: KeyboardShortcuts.Name? = nil) -> String? {
        guard !binding.key.isEmpty else { return nil }
        return Self.globalActions.first { action in
            guard action.name != name, let shortcut = globalShortcutProvider(action.name) else { return false }
            return ShortcutBinding(globalShortcut: shortcut) == binding
        }?.label
    }

    func conflictForGlobalShortcut(_ shortcut: KeyboardShortcuts.Shortcut, excluding name: KeyboardShortcuts.Name) -> String? {
        guard let candidate = ShortcutBinding(globalShortcut: shortcut) else { return nil }
        if let tool = ShortcutKey.allCases.first(where: { binding(for: $0) == candidate }) {
            return tool.displayName
        }
        return globalShortcutConflict(for: candidate, excluding: name)
    }

    /// Formatted keycaps shared by settings and the floating toolbar.
    var allShortcuts: [ShortcutKey: String] {
        Dictionary(uniqueKeysWithValues: ShortcutKey.allCases.map { ($0, binding(for: $0).displayValue) })
    }
}
