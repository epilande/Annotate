import Cocoa

/// The nine annotation colors and which of them is selected. A slot holds its factory color
/// until the user edits it in Settings. The selection is the slot, not its color, so editing
/// the selected slot changes the color annotations are drawn with.
@MainActor
@Observable
final class PaletteStore {
    /// The running app's palette. Without an app delegate, as in some tests, one over the
    /// standard settings.
    static var current: PaletteStore { AppDelegate.shared?.palette ?? fallback }
    private static let fallback = PaletteStore(settings: .standard)

    private(set) var selectedSlot: PaletteSlot
    /// The colors of the edited slots, opaque and in sRGB.
    private(set) var editedColors: [PaletteSlot: NSColor]

    /// Runs when a slot is picked, and when the selected slot's color changes.
    @ObservationIgnored var onSelectedColorChange: (() -> Void)?
    /// Runs when any slot's color changes, after `onSelectedColorChange`.
    @ObservationIgnored var onColorsChange: (() -> Void)?

    /// How long edits wait to be stored. The color panel sends a color for every step of a
    /// drag, and they are stored together.
    @ObservationIgnored private let saveDelay: TimeInterval
    @ObservationIgnored private var pendingSave: DispatchWorkItem?
    @ObservationIgnored private let settings: SettingsStore

    init(settings: SettingsStore, saveDelay: TimeInterval = 0.5) {
        self.settings = settings
        self.saveDelay = saveDelay
        selectedSlot = settings[.selectedColorSlot]
        editedColors = settings[.paletteColors]
    }

    // MARK: - Reading

    var selectedColor: NSColor { color(of: selectedSlot) }

    func color(of slot: PaletteSlot) -> NSColor {
        editedColors[slot] ?? slot.factoryColor
    }

    func isEdited(_ slot: PaletteSlot) -> Bool {
        editedColors[slot] != nil
    }

    /// The color's name: the slot's own until it is edited, then one that describes the color.
    func name(of slot: PaletteSlot) -> String {
        editedColors[slot].map(ColorName.describe) ?? slot.factoryName
    }

    /// Names the slot itself, such as "Color 3 (Azure)", where a label has to say which it is.
    func label(for slot: PaletteSlot) -> String {
        "Color \(slot.rawValue) (\(name(of: slot)))"
    }

    // MARK: - Changing

    func select(_ slot: PaletteSlot) {
        selectedSlot = slot
        settings[.selectedColorSlot] = slot
        onSelectedColorChange?()
    }

    /// Edits a slot. The change shows right away and is stored within `saveDelay`.
    func setColor(_ color: NSColor, of slot: PaletteSlot) {
        guard let color = color.opaqueSRGB, color != editedColors[slot] else { return }
        editedColors[slot] = color
        scheduleSave()
        notifyColorsChanged(in: [slot])
    }

    /// Gives a slot its factory color back.
    func reset(_ slot: PaletteSlot) {
        reset([slot])
    }

    func resetAll() {
        reset(PaletteSlot.allCases)
    }

    private func reset(_ slots: [PaletteSlot]) {
        let edited = slots.filter(isEdited)
        guard !edited.isEmpty else { return }
        edited.forEach { editedColors[$0] = nil }
        save()
        notifyColorsChanged(in: edited)
    }

    private func notifyColorsChanged(in slots: [PaletteSlot]) {
        if slots.contains(selectedSlot) {
            onSelectedColorChange?()
        }
        onColorsChange?()
    }

    // MARK: - Storing

    /// Stores edits that are still waiting for `saveDelay`. The app calls it as it quits.
    func saveIfNeeded() {
        guard pendingSave != nil else { return }
        save()
    }

    private func scheduleSave() {
        guard pendingSave == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.save() }
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }

    private func save() {
        pendingSave?.cancel()
        pendingSave = nil
        if editedColors.isEmpty {
            settings.removeValue(for: .paletteColors)
        } else {
            settings[.paletteColors] = editedColors
        }
    }
}
