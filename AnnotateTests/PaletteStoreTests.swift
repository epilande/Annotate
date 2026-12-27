import SwiftUI
import XCTest

@testable import Annotate

@MainActor
final class PaletteStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let ocean = NSColor(srgbRed: 0, green: 0.4, blue: 0.8, alpha: 1)

    override func setUp() {
        super.setUp()
        defaults = TestUserDefaults.create()
    }

    override func tearDown() {
        TestUserDefaults.removeSuite()
        defaults = nil
        super.tearDown()
    }

    private func makeStore(saveDelay: TimeInterval = 60) -> PaletteStore {
        PaletteStore(settings: defaults.settings, saveDelay: saveDelay)
    }

    // MARK: - Slots

    func testSlotsCountFromOneAndStartOnTheFactoryPalette() {
        XCTAssertEqual(PaletteSlot.allCases.map(\.rawValue), Array(1...10))
        let store = makeStore()
        XCTAssertEqual(PaletteSlot.allCases.map(store.color), factoryPalette)
        XCTAssertEqual(
            PaletteSlot.allCases.map(store.name),
            ["Red", "Orange", "Yellow", "Green", "Cyan", "Blue", "Indigo", "Magenta", "White", "Black"])
        XCTAssertEqual(store.selectedSlot, .slot1)
        XCTAssertTrue(store.editedColors.isEmpty)
    }

    func testTheSelectedSlotIsStored() {
        makeStore().select(.slot7)

        XCTAssertEqual(defaults.rawValue(for: .selectedColorSlot) as? Int, 7)
        XCTAssertEqual(makeStore().selectedSlot, .slot7)
    }

    func testTheSelectionFollowsTheSlotNotTheColor() {
        let store = makeStore()
        store.select(.slot2)
        store.setColor(.systemRed, of: .slot2)
        XCTAssertEqual(store.selectedSlot, .slot2, "Slot 1 has the same color")

        store.setColor(ocean, of: .slot2)
        XCTAssertEqual(store.selectedSlot, .slot2)
        assertColor(store.selectedColor, isCloseTo: ocean)
    }

    /// Versions before editable palettes stored the color itself.
    func testTheColorAnEarlierVersionStoredPicksItsSlot() {
        for slot in PaletteSlot.allCases {
            defaults.settings[.selectedColor] = slot.factoryColor
            XCTAssertEqual(makeStore().selectedSlot, slot)
        }
        defaults.settings[.selectedColor] = NSColor(srgbRed: 0.3, green: 0.2, blue: 0.1, alpha: 1)
        XCTAssertEqual(makeStore().selectedSlot, .slot1, "A color from outside the palette")
    }

    func testColorsStoredBeforeBlueKeepTheirColor() {
        let expected: [(NSColor, PaletteSlot)] = [
            (.cyan, .slot5), (.systemIndigo, .slot7), (.magenta, .slot8), (.white, .slot9), (.black, .slot10),
        ]
        for (color, slot) in expected {
            defaults.settings[.selectedColor] = color
            XCTAssertEqual(makeStore().selectedSlot, slot)
        }
    }

    func testAStoredSlotWinsOverTheEarlierColor() {
        defaults.settings[.selectedColor] = .systemGreen
        makeStore().select(.slot9)
        XCTAssertEqual(makeStore().selectedSlot, .slot9)

        defaults.setRawValue(12, for: .selectedColorSlot)
        XCTAssertEqual(makeStore().selectedSlot, .slot4, "An unknown slot reads as unset")
    }

    // MARK: - Edits

    func testAnEditIsStoredAsOpaqueSRGB() throws {
        let store = makeStore()
        store.setColor(NSColor(displayP3Red: 0.2, green: 0.4, blue: 0.6, alpha: 0.3), of: .slot3)
        store.saveIfNeeded()

        XCTAssertEqual(store.color(of: .slot3).colorSpace, .sRGB)
        XCTAssertEqual(store.color(of: .slot3).alphaComponent, 1)
        let stored = try XCTUnwrap(defaults.rawValue(for: .paletteColors) as? [String: String])
        XCTAssertEqual(stored, ["3": CaptureRecord.hex(store.color(of: .slot3))])

        let reloaded = makeStore()
        XCTAssertEqual(reloaded.color(of: .slot3), store.color(of: .slot3))
        XCTAssertTrue(reloaded.isEdited(.slot3))
        XCTAssertFalse(reloaded.isEdited(.slot4))
    }

    func testAColorWithoutAnSRGBFormIsIgnored() {
        let store = makeStore()
        store.setColor(NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2))), of: .slot3)
        XCTAssertFalse(store.isEdited(.slot3))
    }

    func testUnusableStoredColorsAreDropped() {
        let stored: [String: Any] = [
            "1": "#112233", "2": "blue", "3": "#12345", "4": 7, "0": "#112233", "11": "#112233", "5": "#+12345",
        ]
        defaults.setRawValue(stored, for: .paletteColors)
        XCTAssertEqual(makeStore().editedColors, [.slot1: NSColor(hex: "#112233")])

        defaults.setRawValue("nonsense", for: .paletteColors)
        XCTAssertEqual(makeStore().editedColors, [:])
    }

    /// What a version with nine slots stored: an edit to each of them, and slot 9 selected.
    func testNineSlotEditsSurviveAndSlotTenStartsBlack() {
        let stored = Dictionary(uniqueKeysWithValues: (1...9).map { ("\($0)", "#00000\($0)") })
        defaults.setRawValue(stored, for: .paletteColors)
        defaults.setRawValue(9, for: .selectedColorSlot)

        let store = makeStore()
        XCTAssertEqual(store.selectedSlot, .slot9)
        XCTAssertEqual(store.color(of: .slot10), .black)
        XCTAssertFalse(store.isEdited(.slot10))
        XCTAssertEqual(store.label(for: .slot10), "Color 10 (Black)")

        store.setColor(ocean, of: .slot10)
        store.saveIfNeeded()
        XCTAssertEqual(
            defaults.rawValue(for: .paletteColors) as? [String: String],
            stored.merging(["10": "#0066CC"]) { old, _ in old })
    }

    func testADragIsStoredOnce() {
        let store = makeStore(saveDelay: 0.05)
        for step in 0...20 {
            store.setColor(NSColor(srgbRed: CGFloat(step) / 20, green: 0, blue: 0, alpha: 1), of: .slot1)
        }
        XCTAssertEqual(CaptureRecord.hex(store.color(of: .slot1)), "#FF0000", "Shown right away")
        XCTAssertNil(defaults.rawValue(for: .paletteColors), "Stored only after the delay")

        let deadline = CACurrentMediaTime() + 3
        while defaults.rawValue(for: .paletteColors) == nil, CACurrentMediaTime() < deadline {
            wait(for: 0.02)
        }
        XCTAssertEqual(defaults.rawValue(for: .paletteColors) as? [String: String], ["1": "#FF0000"])
    }

    func testResettingOneSlotKeepsTheOthers() {
        let store = makeStore()
        store.setColor(ocean, of: .slot1)
        store.setColor(ocean, of: .slot2)

        store.reset(.slot1)

        XCTAssertEqual(store.color(of: .slot1), .systemRed)
        XCTAssertEqual(store.name(of: .slot1), "Red")
        XCTAssertEqual(makeStore().editedColors.map(\.key), [.slot2], "A reset is stored at once")
    }

    func testResetAllForgetsEveryEditAndKeepsTheSelection() {
        let store = makeStore()
        store.select(.slot5)
        PaletteSlot.allCases.forEach { store.setColor(ocean, of: $0) }

        store.resetAll()

        XCTAssertEqual(PaletteSlot.allCases.map(store.color), factoryPalette)
        XCTAssertEqual(store.selectedSlot, .slot5)
        XCTAssertNil(defaults.rawValue(for: .paletteColors))
    }

    // MARK: - Callbacks

    func testOnlyTheSelectedSlotsColorReportsASelectedColorChange() {
        let store = makeStore()
        var selectedChanges = 0
        var colorChanges = 0
        store.onSelectedColorChange = { selectedChanges += 1 }
        store.onColorsChange = { colorChanges += 1 }

        store.setColor(ocean, of: .slot2)
        XCTAssertEqual([selectedChanges, colorChanges], [0, 1])

        store.setColor(ocean, of: .slot1)
        XCTAssertEqual([selectedChanges, colorChanges], [1, 2])

        store.setColor(ocean, of: .slot1)
        store.reset(.slot8)
        XCTAssertEqual([selectedChanges, colorChanges], [1, 2], "Nothing changed")

        store.resetAll()
        XCTAssertEqual([selectedChanges, colorChanges], [2, 3])
    }

    // MARK: - Names

    func testAnEditedSlotIsNamedForItsColor() {
        let store = makeStore()
        XCTAssertEqual(store.label(for: .slot3), "Color 3 (Yellow)")

        store.setColor(.systemBlue, of: .slot3)
        XCTAssertEqual(store.label(for: .slot3), "Color 3 (Blue)")

        // Crayons' Cantaloupe.
        store.setColor(NSColor(hex: "#FFD479")!, of: .slot3)
        XCTAssertEqual(store.label(for: .slot3), "Color 3 (Cantaloupe)")
    }

    func testAColorNoListHasGetsARoughName() {
        let color = NSColor(hex: "#3380FF")!
        XCTAssertEqual(ColorName.describe(color), color.accessibilityName.capitalized)
        XCTAssertFalse(ColorName.describe(color).isEmpty)
    }

    // MARK: - Effect Color

    func testEffectColorPresetsStayOnTheFactoryPalette() {
        let store = makeStore()
        store.setColor(ocean, of: .slot1)
        XCTAssertEqual(factoryPalette, PaletteSlot.allCases.map(\.factoryColor))
        XCTAssertEqual(factoryPalette.first, .systemRed)
    }

    // MARK: - Color well

    func testTheColorWellReportsPicksButNotTheColorItWasGiven() {
        let well = NSColorWell(style: .default)
        let coordinator = PaletteColorWell.Coordinator()
        var picks: [NSColor] = []
        coordinator.onPick = { picks.append($0) }

        coordinator.show(.systemRed, in: well)
        coordinator.colorPicked(well)
        XCTAssertEqual(picks, [], "Opening the color panel sends the well's color back")

        well.color = ocean
        coordinator.colorPicked(well)
        coordinator.colorPicked(well)
        XCTAssertEqual(picks.map(CaptureRecord.hex), [CaptureRecord.hex(ocean)])

        // The reset arrives while the well may still be open, and isn't a pick either.
        coordinator.show(.systemRed, in: well)
        coordinator.colorPicked(well)
        XCTAssertEqual(picks.count, 1)
        assertColor(well.color, isCloseTo: .systemRed)
    }

    func testTheColorPanelClosesWithTheWindowItWasOpenedFrom() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let well = PanelClosingColorWell(frame: .zero)
        window.contentView?.addSubview(well)
        window.orderFront(nil)
        // Used once before: deactivating a well drops the notifications it observes.
        well.activate(true)
        well.deactivate()
        well.activate(true)
        XCTAssertTrue(NSColorPanel.shared.isVisible)

        window.close()

        XCTAssertFalse(NSColorPanel.shared.isVisible)
    }

    func testAClosedWindowWithAColorWellIsReleased() {
        weak var closed: NSWindow?
        autoreleasepool {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(PanelClosingColorWell(frame: .zero))
            window.close()
            closed = window
        }
        XCTAssertNil(closed)
    }

    func testShiftClickingAWellDeactivatesTheOthers() {
        let first = PanelClosingColorWell(frame: .zero)
        let second = PanelClosingColorWell(frame: .zero)
        defer {
            second.deactivate()
            PanelClosingColorWell.closePanel()
        }
        first.activate(true)

        // What AppKit calls for a Shift-click.
        second.activate(false)

        XCTAssertFalse(first.isActive)
        XCTAssertTrue(second.isActive)
    }

    func testClickingTheActiveWellClosesTheColorPanel() {
        let first = PanelClosingColorWell(frame: .zero)
        let second = PanelClosingColorWell(frame: .zero)
        defer {
            second.deactivate()
            PanelClosingColorWell.closePanel()
        }

        first.performClick(nil)
        XCTAssertTrue(first.isActive)
        XCTAssertTrue(NSColorPanel.shared.isVisible)

        second.performClick(nil)
        XCTAssertTrue(second.isActive)
        XCTAssertTrue(NSColorPanel.shared.isVisible, "Moving to another well keeps the panel open")

        second.performClick(nil)
        XCTAssertFalse(second.isActive)
        XCTAssertFalse(NSColorPanel.shared.isVisible)
    }

    func testAWellsMenuResetsOnlyAnEditedSlot() throws {
        let appDelegate = AppDelegate(userDefaults: defaults)
        let originalAppDelegate = AppDelegate.shared
        AppDelegate.shared = appDelegate
        defer { AppDelegate.shared = originalAppDelegate }
        appDelegate.palette.setColor(ocean, of: .slot1)
        let host = NSHostingView(rootView: Form { PaletteSettingsSection() }.formStyle(.grouped))
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 400)
        host.layoutSubtreeIfNeeded()

        func menuItem(_ slot: PaletteSlot) throws -> NSMenuItem {
            func wells(in view: NSView) -> [NSColorWell] {
                view.subviews.flatMap { [$0 as? NSColorWell].compactMap { $0 } + wells(in: $0) }
            }
            let well = wells(in: host).first { $0.accessibilityIdentifier() == "palette.slot\(slot.rawValue)" }
            return try XCTUnwrap(well?.menu?.items.first)
        }
        let edited = try menuItem(.slot1)
        XCTAssertEqual(edited.title, "Reset to Red")
        XCTAssertTrue(edited.isEnabled)
        XCTAssertFalse(try menuItem(.slot2).isEnabled)

        let menu = try XCTUnwrap(edited.menu)
        menu.performActionForItem(at: 0)
        XCTAssertFalse(appDelegate.palette.isEdited(.slot1))
    }

    func testTheToolsPaneShowsAWellAndAResetForEachSlot() {
        let host = NSHostingView(rootView: Form { PaletteSettingsSection() }.formStyle(.grouped))
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 400)
        host.layoutSubtreeIfNeeded()

        func wells(in view: NSView) -> [NSColorWell] {
            view.subviews.flatMap { [$0 as? NSColorWell].compactMap { $0 } + wells(in: $0) }
        }
        let found = wells(in: host)
        XCTAssertEqual(
            Set(found.map { $0.accessibilityIdentifier() }), Set((1...10).map { "palette.slot\($0)" }))
        XCTAssertTrue(found.allSatisfy { !$0.supportsAlpha })

        // At the pane's narrowest, the wells keep their size, give or take a point of pixel
        // rounding, and stay clear of each other.
        let frames = found.map { $0.convert($0.bounds, to: host) }.sorted { $0.minX < $1.minX }
        XCTAssertTrue(frames.allSatisfy { abs($0.width - 32) <= 1 && host.bounds.contains($0) }, "\(frames)")
        for (left, right) in zip(frames, frames.dropFirst()) {
            XCTAssertGreaterThanOrEqual(right.minX - left.maxX, 6, "\(frames)")
        }
    }
}
