import SwiftUI
import XCTest

@testable import Annotate

@MainActor
final class ToolbarTests: XCTestCase {
    private var defaults: UserDefaults!
    private var appDelegate: AppDelegate!
    private var window: OverlayWindow!
    private var installedStatusItem = false

    override func setUp() {
        super.setUp()
        TestWindows.recordOpenWindows()
        defaults = TestUserDefaults.create()
        appDelegate = AppDelegate(userDefaults: defaults)
        AppDelegate.shared = appDelegate
        ShortcutManager.shared = ShortcutManager(userDefaults: defaults)
        window = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_200, height: 800),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView?.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        if installedStatusItem {
            NSStatusBar.system.removeStatusItem(appDelegate.statusItem)
        }
        window.close()
        window = nil
        AppDelegate.shared = nil
        appDelegate = nil
        ShortcutManager.shared = ShortcutManager()
        TestUserDefaults.removeSuite()
        defaults = nil
        assertNoLeakedWindows()
        super.tearDown()
    }

    func testToolbarUsesRequiredPersistenceKeyAndIsVisibleByDefault() {
        XCTAssertEqual(SettingKey.toolbarVisible.name, "ToolbarVisible")
        XCTAssertTrue(appDelegate.toolbarVisible)
        XCTAssertTrue(window.toolbarPanel?.isAttached ?? false)
        XCTAssertFalse(window.toolbarFrame.isEmpty)
        XCTAssertEqual(window.toolbarFrame.minY, 20, accuracy: 0.5)
        XCTAssertEqual(
            window.toolbarFrame.midX, window.frame.width / 2, accuracy: 0.5,
            "With nothing stored the bar keeps its historic bottom-center resting place")
        XCTAssertFalse(
            defaults.settings.hasValue(for: .toolbarPositions),
            "Placing the bar at its default must not be recorded as the user parking it there")
    }

    func testToolbarLivesInANonKeyChildPanelOfTheOverlay() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)

        XCTAssertTrue(panel.parent === window)
        XCTAssertTrue(window.childWindows?.contains { $0 === panel } ?? false)
        XCTAssertFalse(
            panel.canBecomeKey,
            "A key toolbar would steal the keystrokes that belong to the canvas")
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(
            panel.isMovable,
            "The panel moves itself; a window server move on top would move a press twice")
        XCTAssertFalse(panel.isMovableByWindowBackground)
        XCTAssertEqual(panel.level, window.level)
        // AppKit adds bits of its own once the panel is a child, so check what we asked for.
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(panel.collectionBehavior.contains(.transient))
    }

    func testTheBarRidesAlongWhenTheOverlayMoves() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        try showBarForPointerEvents(panel)
        let offset = NSPoint(x: panel.frame.minX - window.frame.minX, y: panel.frame.minY - window.frame.minY)

        // The panel turns off window server moves of its own; a child window still follows its parent.
        window.setFrameOrigin(NSPoint(x: window.frame.minX + 100, y: window.frame.minY + 50))

        XCTAssertEqual(panel.frame.minX - window.frame.minX, offset.x, accuracy: 0.5)
        XCTAssertEqual(panel.frame.minY - window.frame.minY, offset.y, accuracy: 0.5)
    }

    func testConstrainFrameRectKeepsTheBarInsideTheOverlay() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let size = panel.frame.size

        let clamped = panel.constrainFrameRect(
            NSRect(origin: NSPoint(x: 5_000, y: -400), size: size), to: nil)

        XCTAssertEqual(clamped.size, size, "Clamping moves the bar, it never resizes it")
        XCTAssertEqual(clamped.maxX, window.frame.maxX, accuracy: 0.5)
        XCTAssertEqual(clamped.minY, window.frame.minY, accuracy: 0.5)
    }

    func testAUserMoveIsStoredAsAnOffsetKeyedByDisplay() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))

        panel.setFrameOrigin(NSPoint(x: window.frame.minX + 140, y: window.frame.minY + 500))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: panel)

        let stored = try XCTUnwrap(
            defaults.settings[.toolbarPositions][key],
            "The bar's offset must be stored under this display's number")
        XCTAssertEqual(
            stored, [140, 500],
            "An offset, not a screen coordinate, so it survives a resolution change")
    }

    func testADragWritesOnceAtTheEndRatherThanOnEveryFrame() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))
        // Below the bar in the panel's own coordinates, so the press reaches no chip. The moves
        // come without pointer events, so only the panel's save bookkeeping runs.
        let miss = NSPoint(x: panel.frame.width / 2, y: -50)

        panel.sendEvent(
            try XCTUnwrap(
                TestEvents.createMouseEvent(
                    type: .leftMouseDown, location: miss, windowNumber: panel.windowNumber)))

        panel.setFrameOrigin(NSPoint(x: window.frame.minX + 100, y: window.frame.minY + 300))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: panel)
        panel.setFrameOrigin(NSPoint(x: window.frame.minX + 200, y: window.frame.minY + 350))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: panel)

        XCTAssertFalse(
            defaults.settings.hasValue(for: .toolbarPositions),
            "A drag reports a move per frame; none of them is worth a write of its own")

        panel.sendEvent(
            try XCTUnwrap(
                TestEvents.createMouseEvent(
                    type: .leftMouseUp, location: miss, windowNumber: panel.windowNumber)))

        let stored = try XCTUnwrap(
            defaults.settings[.toolbarPositions][key],
            "Letting go of the bar is what records where the user parked it")
        XCTAssertEqual(stored, [200, 350])
    }

    func testADragDoesNotChangeTheToolEvenWhenThePointerStaysOnTheChip() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let host = try XCTUnwrap(panel.hostingView)
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }

        // Same miss as the persistence drag test, so only the bookkeeping runs.
        let miss = NSPoint(x: panel.frame.width / 2, y: -50)
        panel.sendEvent(
            try XCTUnwrap(
                TestEvents.createMouseEvent(
                    type: .leftMouseDown, location: miss, windowNumber: panel.windowNumber)))

        let origin = panel.frame.origin
        panel.setFrameOrigin(NSPoint(x: origin.x + 80, y: origin.y + 50))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: panel)

        XCTAssertTrue(
            panel.isSuppressingChipAction,
            "The bar moved with the press; a chip mouse-up must not count as choosing a tool")
        host.rootView.perform(.tool(.highlighter))
        XCTAssertNil(
            spy.selectedTool,
            "A drag that started on a chip must not switch tools — the chip rides with the pointer")

        panel.sendEvent(
            try XCTUnwrap(
                TestEvents.createMouseEvent(
                    type: .leftMouseUp, location: miss, windowNumber: panel.windowNumber)))

        XCTAssertFalse(panel.isSuppressingChipAction)
        host.rootView.perform(.tool(.highlighter))
        XCTAssertEqual(
            spy.selectedTool, .highlighter,
            "A chip click after the drag has ended must still switch tools")
    }

    func testABarHeldAtTheOverlayEdgeStillTreatsTheTravelAsADragAndComesBackUnderThePointer() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let host = try XCTUnwrap(panel.hostingView)
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }
        // Below the bar in the panel's own coordinates, so the press reaches no chip.
        let press = NSPoint(x: panel.frame.width / 2, y: -50)
        let start = panel.frame.origin
        XCTAssertEqual(start.y, window.frame.minY + ToolbarPanel.edgeInset, accuracy: 0.5)

        // Down past the bottom edge: the bar stops there while the pointer carries on.
        drag(panel, from: press, through: [CGVector(dx: 0, dy: -60)], release: false)
        XCTAssertEqual(panel.frame.minY, window.frame.minY, accuracy: 0.5, "The bar stays inside the overlay")
        XCTAssertTrue(
            panel.isSuppressingChipAction,
            "A bar held at the edge that cannot follow the pointer still has to treat this as a drag")
        host.rootView.perform(.tool(.rectangle))
        XCTAssertNil(spy.selectedTool)

        // Back up to 30 pt above where the press began, still holding the button.
        let pointer = NSPoint(x: start.x + press.x, y: start.y + press.y + 30)
        func pointerInPanel() -> NSPoint {
            NSPoint(x: pointer.x - panel.frame.minX, y: pointer.y - panel.frame.minY)
        }
        send(.leftMouseDragged, at: pointerInPanel(), to: panel)
        XCTAssertEqual(
            panel.frame.minY,
            start.y + 30,
            accuracy: 0.5,
            "Back out, the bar is under the same spot of the pointer as when the press began")
        send(.leftMouseUp, at: pointerInPanel(), to: panel)
        XCTAssertFalse(panel.isSuppressingChipAction, "Letting go closes the gesture")
    }

    func testAChipClickWithoutADragStillChangesTheTool() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let host = try XCTUnwrap(panel.hostingView)
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }

        let miss = NSPoint(x: panel.frame.width / 2, y: -50)
        panel.sendEvent(
            try XCTUnwrap(
                TestEvents.createMouseEvent(
                    type: .leftMouseDown, location: miss, windowNumber: panel.windowNumber)))
        panel.sendEvent(
            try XCTUnwrap(
                TestEvents.createMouseEvent(
                    type: .leftMouseUp, location: miss, windowNumber: panel.windowNumber)))

        XCTAssertFalse(panel.isSuppressingChipAction)
        host.rootView.perform(.tool(.arrow))
        XCTAssertEqual(spy.selectedTool, .arrow)
    }

    // MARK: - Dragging the bar

    // No stand-in mover here. On macOS 27.2 `performDrag` stopped moving the panel, so a bar
    // that relied on it would pass a test that fakes the window server and still never move.

    func testDraggingAToolChipMovesTheBar() throws {
        try assertADragMovesTheBar(layout: .horizontal, from: .chip)
    }

    func testDraggingTheBarBackgroundMovesTheBar() throws {
        try assertADragMovesTheBar(layout: .horizontal, from: .background)
    }

    func testDraggingAToolChipMovesTheColumn() throws {
        try assertADragMovesTheBar(layout: .vertical, from: .chip)
    }

    func testDraggingTheColumnBackgroundMovesTheColumn() throws {
        try assertADragMovesTheBar(layout: .vertical, from: .background)
    }

    func testTravelUnderTheThresholdIsStillAChipClick() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }
        try showBarForPointerEvents(panel)
        let chip = try chipPoint(
            in: panel,
            where: { spy.selectedTool == .pen },
            reset: { spy.selectedTool = nil })

        let start = panel.frame.origin
        drag(panel, from: chip, through: [CGVector(dx: ToolbarPress.dragThreshold - 1, dy: 0)])

        XCTAssertEqual(panel.frame.origin, start, "A press that barely moved leaves the bar where it was")
        XCTAssertEqual(spy.selectedTool, .pen, "and still counts as a click on the chip")
    }

    func testDraggingTheColorChipMovesTheBarWithoutOpeningThePicker() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        // Scanning for the color chip clicks every tool chip on the way.
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }
        try showBarForPointerEvents(panel)
        let chip = try chipPoint(
            in: panel,
            where: { window.isQuickPickerOpen },
            reset: { window.cancelQuickPicker() })

        let start = panel.frame.origin
        drag(panel, from: chip, through: [CGVector(dx: -50, dy: 30)])

        XCTAssertEqual(panel.frame.minX, start.x - 50, accuracy: 0.5)
        XCTAssertEqual(panel.frame.minY, start.y + 30, accuracy: 0.5)
        XCTAssertFalse(window.isQuickPickerOpen, "Dragging the bar by the color chip must not open the picker")
        XCTAssertFalse(panel.isSuppressingChipAction)
    }

    func testHidingTheBarMidDragStillSavesWhereItLanded() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }
        try showBarForPointerEvents(panel)
        let chip = try chipPoint(
            in: panel,
            where: { spy.selectedTool == .pen },
            reset: { spy.selectedTool = nil })

        let start = panel.frame.origin
        // The overlay can take the bar away before the mouse-up (Capture Area, closing the
        // overlay), and the mouse-up then goes nowhere near the panel.
        drag(panel, from: chip, through: [CGVector(dx: 30, dy: 20), CGVector(dx: 60, dy: 50)], release: false)
        XCTAssertTrue(panel.isSuppressingChipAction, "The drag is still running")
        XCTAssertFalse(
            defaults.settings.hasValue(for: .toolbarPositions),
            "Moves during the drag are still folded into one write at the end")

        panel.detach()

        // A wide row has little room to the side, so the travel stays inside the overlay.
        let landed = NSPoint(x: start.x + 60, y: start.y + 50)
        XCTAssertFalse(panel.isSuppressingChipAction, "Hiding the bar closes the gesture")
        XCTAssertEqual(
            defaults.settings[.toolbarPositions][key],
            [Double(landed.x - window.frame.minX), Double(landed.y - window.frame.minY)],
            "The spot the bar landed on is saved even though no mouse-up came")

        panel.attach(to: window)
        XCTAssertEqual(panel.frame.minX, landed.x, accuracy: 0.5, "Reopening puts the bar where it landed")
        XCTAssertEqual(panel.frame.minY, landed.y, accuracy: 0.5)

        XCTAssertNil(spy.selectedTool, "The drag did not choose a tool")
        send(.leftMouseDown, at: chip, to: panel)
        send(.leftMouseUp, at: chip, to: panel)
        XCTAssertEqual(spy.selectedTool, .pen, "The next click on the chip works as a click")
    }

    private enum PressSpot {
        case chip, background
    }

    private func assertADragMovesTheBar(
        layout: ToolbarLayout, from spot: PressSpot, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        defaults.settings[.toolbarLayout] = layout
        window.refreshToolbarAppearance()
        let panel = try XCTUnwrap(window.toolbarPanel)
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }
        try showBarForPointerEvents(panel)
        let press: NSPoint
        switch spot {
        case .chip:
            press = try chipPoint(
                in: panel,
                where: { spy.selectedTool == .pen },
                reset: { spy.selectedTool = nil })
        case .background:
            // Inside the first segment's padding: on its glass, outside every chip.
            let size = panel.frame.size
            press = layout == .vertical
                ? NSPoint(x: size.width / 2, y: size.height - 2.5)
                : NSPoint(x: 2.5, y: size.height / 2)
            send(.leftMouseDown, at: press, to: panel)
            send(.leftMouseUp, at: press, to: panel)
            XCTAssertNil(spy.selectedTool, "The press has to miss every chip", file: file, line: line)
        }

        let start = panel.frame.origin
        drag(panel, from: press, through: [CGVector(dx: 60, dy: 40)])

        XCTAssertEqual(panel.frame.minX, start.x + 60, accuracy: 0.5, "The bar follows the pointer", file: file, line: line)
        XCTAssertEqual(panel.frame.minY, start.y + 40, accuracy: 0.5, file: file, line: line)
        XCTAssertNil(spy.selectedTool, "A drag must not choose a tool", file: file, line: line)
        XCTAssertFalse(window.isQuickPickerOpen, file: file, line: line)
        XCTAssertFalse(panel.isSuppressingChipAction, "Letting go closes the gesture", file: file, line: line)
        XCTAssertEqual(
            defaults.settings[ToolbarPanel.positionsKey(for: layout)][key],
            [Double(start.x + 60 - window.frame.minX), Double(start.y + 40 - window.frame.minY)],
            "Letting go records where the user parked the bar",
            file: file,
            line: line)

        if spot == .chip {
            let moved = panel.frame.origin
            send(.leftMouseDown, at: press, to: panel)
            send(.leftMouseUp, at: press, to: panel)
            XCTAssertEqual(spy.selectedTool, .pen, "A click after the drag still chooses the chip", file: file, line: line)
            XCTAssertEqual(panel.frame.origin, moved, "A click does not move the bar", file: file, line: line)
        }
    }

    /// Presses at `local`, moves the pointer to each offset from the press in turn, and lets go
    /// at the last one unless `release` is false. Each event is made at a fixed screen point and converted to the panel's
    /// coordinates as the panel stands when it is sent, which is what the window server does.
    /// Points relative to where the bar started would add every move of the bar to the next one.
    private func drag(
        _ panel: ToolbarPanel, from local: NSPoint, through offsets: [CGVector], release: Bool = true,
        modifierFlags: NSEvent.ModifierFlags = []
    ) {
        let start = NSPoint(x: panel.frame.minX + local.x, y: panel.frame.minY + local.y)
        func inPanel(_ offset: CGVector) -> NSPoint {
            NSPoint(x: start.x + offset.dx - panel.frame.minX, y: start.y + offset.dy - panel.frame.minY)
        }
        send(.leftMouseDown, at: inPanel(.zero), to: panel, modifierFlags: modifierFlags)
        var last = CGVector.zero
        for offset in offsets {
            // Several small steps, like a real drag, so the threshold is crossed partway.
            for step in 1...8 {
                let fraction = CGFloat(step) / 8
                send(
                    .leftMouseDragged,
                    at: inPanel(
                        CGVector(
                            dx: last.dx + (offset.dx - last.dx) * fraction,
                            dy: last.dy + (offset.dy - last.dy) * fraction)),
                    to: panel,
                    modifierFlags: modifierFlags)
            }
            last = offset
        }
        if release {
            send(.leftMouseUp, at: inPanel(last), to: panel, modifierFlags: modifierFlags)
        }
    }

    /// Synthetic mouse events only reach the SwiftUI chips once the bar is on screen.
    private func showBarForPointerEvents(_ panel: ToolbarPanel) throws {
        window.orderFrontRegardless()
        let deadline = Date().addingTimeInterval(5)
        while !panel.isVisible && Date() < deadline {
            _ = CFRunLoopRunInMode(.defaultMode, 0.01, false)
        }
        try XCTSkipUnless(panel.isVisible, "The toolbar cannot be shown in this test environment")
    }

    /// The first point along the middle of the bar where a click does what `isHit` checks for,
    /// nudged further in so a press there is well inside the chip. SwiftUI lays out the chips
    /// and nothing outside it names their frames, so the test asks the chips themselves, which
    /// also proves the later press lands on a chip rather than on the bar around it.
    private func chipPoint(
        in panel: ToolbarPanel, where isHit: () -> Bool, reset: () -> Void
    ) throws -> NSPoint {
        let size = panel.frame.size
        let vertical = window.toolbarModel.layout == .vertical
        let length = vertical ? size.height : size.width
        func point(at distance: CGFloat) -> NSPoint {
            vertical
                ? NSPoint(x: size.width / 2, y: size.height - distance)
                : NSPoint(x: distance, y: size.height / 2)
        }
        func clickHits(_ location: NSPoint) -> Bool {
            send(.leftMouseDown, at: location, to: panel)
            send(.leftMouseUp, at: location, to: panel)
            defer { reset() }
            return isHit()
        }
        // The chips can take a run-loop pass or two to answer after the bar comes on screen, and
        // CI can stall one pass for seconds, so keep scanning until a deadline.
        let deadline = Date().addingTimeInterval(5)
        repeat {
            for distance in stride(from: CGFloat(1), to: length, by: 3) where clickHits(point(at: distance)) {
                let inside = point(at: distance + 8)
                if clickHits(inside) { return inside }
                break
            }
            _ = CFRunLoopRunInMode(.defaultMode, 0.05, false)
        } while Date() < deadline
        return try XCTUnwrap(nil as NSPoint?, "No chip answered a click; synthetic events did not reach the bar")
    }

    @discardableResult
    private func send(
        _ type: NSEvent.EventType,
        at location: NSPoint,
        to panel: ToolbarPanel,
        modifierFlags: NSEvent.ModifierFlags = []
    ) -> NSEvent? {
        guard let event = TestEvents.createMouseEvent(
            type: type, location: location, modifierFlags: modifierFlags, windowNumber: panel.windowNumber)
        else {
            XCTFail("Could not build a \(type) event")
            return nil
        }
        panel.sendEvent(event)
        return event
    }

    // MARK: - Shape chips (Rectangle and Circle, each with its filled version)

    /// Clicks `point` on the bar, with Shift held or not.
    private func click(_ point: NSPoint, on panel: ToolbarPanel, shift: Bool = false) {
        let flags: NSEvent.ModifierFlags = shift ? .shift : []
        send(.leftMouseDown, at: point, to: panel, modifierFlags: flags)
        send(.leftMouseUp, at: point, to: panel, modifierFlags: flags)
    }

    func testEveryToolIsOnAToolbarChip() {
        XCTAssertEqual(
            ToolType.toolbarChips,
            [.pen, .arrow, .line, .highlighter, .rectangle, .circle, .redact, .text, .counter, .select, .eraser])
        for tool in ToolType.allCases {
            XCTAssertTrue(ToolType.toolbarChips.contains(tool.toolbarChip), "\(tool) has no chip")
        }
        XCTAssertEqual(ToolType.filledRectangle.toolbarChip, .rectangle)
        XCTAssertEqual(ToolType.filledCircle.toolbarChip, .circle)
        XCTAssertEqual(ToolType.rectangle.filledVersion, .filledRectangle)
        XCTAssertEqual(ToolType.circle.filledVersion, .filledCircle)
        XCTAssertNil(ToolType.pen.filledVersion)
        XCTAssertNil(ToolType.filledCircle.filledVersion)
        XCTAssertEqual(ToolType.circle.symbolName, "oval", "The Oval chip shows an oval, not a circle")
        XCTAssertEqual(ToolType.filledCircle.symbolName, "oval.fill")
    }

    func testAClickOnAShapeChipSelectsTheOutlineToolAndAShiftClickTheFilledOne() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }
        try showBarForPointerEvents(panel)

        for (outline, filled) in [(ToolType.rectangle, ToolType.filledRectangle), (.circle, .filledCircle)] {
            let chip = try chipPoint(
                in: panel,
                where: { spy.selectedTool == outline },
                reset: { spy.selectedTool = nil })

            click(chip, on: panel)
            XCTAssertEqual(spy.selectedTool, outline)
            click(chip, on: panel, shift: true)
            XCTAssertEqual(spy.selectedTool, filled)

            // Whatever the chip shows, a click is the outline tool and a Shift-click the filled one.
            window.overlayView.currentTool = filled
            window.refreshToolbar()
            wait(for: 0.05)
            click(chip, on: panel)
            XCTAssertEqual(spy.selectedTool, outline, "A click on a chip showing \(filled)")
            click(chip, on: panel, shift: true)
            XCTAssertEqual(spy.selectedTool, filled, "A Shift-click on a chip showing \(filled)")

            window.overlayView.currentTool = .pen
            window.refreshToolbar()
            wait(for: 0.05)
            spy.selectedTool = nil
        }
    }

    func testAShiftClickOnAnyOtherChipIsANormalClick() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }
        try showBarForPointerEvents(panel)
        let pen = try chipPoint(
            in: panel,
            where: { spy.selectedTool == .pen },
            reset: { spy.selectedTool = nil })

        click(pen, on: panel, shift: true)
        XCTAssertEqual(spy.selectedTool, .pen)
    }

    func testAShapeChipShowsTheVersionSelectedLast() {
        let model = window.toolbarModel
        func select(_ tool: ToolType) {
            window.overlayView.currentTool = tool
            window.refreshToolbar()
        }
        XCTAssertEqual(model.shownTool(on: .rectangle), .rectangle)
        XCTAssertEqual(model.shownTool(on: .circle), .circle)

        select(.filledRectangle)
        XCTAssertEqual(model.shownTool(on: .rectangle), .filledRectangle)
        XCTAssertEqual(model.shownTool(on: .rectangle).symbolName, "rectangle.fill")
        XCTAssertEqual(model.activeTool.toolbarChip, .rectangle, "The Rectangle chip is the active one")
        XCTAssertEqual(model.shownTool(on: .circle), .circle, "The other shape chip is untouched")

        select(.pen)
        XCTAssertEqual(model.shownTool(on: .rectangle), .filledRectangle, "The chip keeps its last version")

        select(.filledCircle)
        XCTAssertEqual(model.shownTool(on: .circle), .filledCircle)
        XCTAssertEqual(model.shownTool(on: .circle).symbolName, "oval.fill")
        XCTAssertEqual(model.shownTool(on: .rectangle), .filledRectangle)

        select(.rectangle)
        XCTAssertEqual(model.shownTool(on: .rectangle), .rectangle)
        XCTAssertEqual(model.shownTool(on: .rectangle).symbolName, "rectangle")
        select(.circle)
        XCTAssertEqual(model.shownTool(on: .circle), .circle)
        XCTAssertEqual(model.shownTool(on: .circle).symbolName, "oval")
    }

    func testTheShapeShortcutsUpdateTheChip() throws {
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }
        let model = window.toolbarModel
        let presses: [(key: String, keyCode: UInt16, shift: Bool, tool: ToolType)] = [
            ("r", 15, true, .filledRectangle), ("r", 15, false, .rectangle),
            ("o", 31, true, .filledCircle), ("o", 31, false, .circle)
        ]
        for press in presses {
            spy.selectedTool = nil
            window.sendEvent(try shortcutEvent(press.key, keyCode: press.keyCode, modifiers: press.shift ? .shift : []))
            XCTAssertEqual(spy.selectedTool, press.tool, "\(press.shift ? "Shift+" : "")\(press.key)")
            // The app applies the tool to every overlay, which is what the chip follows.
            window.overlayView.currentTool = press.tool
            window.refreshToolbar()
            XCTAssertEqual(model.shownTool(on: press.tool.toolbarChip), press.tool)
            XCTAssertEqual(model.activeTool.toolbarChip, press.tool.toolbarChip)
        }
    }

    func testAShapeChipKeepsItsWidthWhenItSwapsVersions() throws {
        let wideWindow = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_920, height: 1_080),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        defer { wideWindow.close() }
        let panel = try XCTUnwrap(wideWindow.toolbarPanel)
        let available = 1_920 - ToolbarPanel.edgeInset * 2

        // Each shape chip reserves room for both keycaps (R and ⇧R), so swapping versions
        // never changes the bar. The tool arrives the way the app applies it to every overlay.
        func assertSwapsKeepTheBar(_ context: String) throws {
            wideWindow.overlayView.currentTool = .rectangle
            wideWindow.refreshToolbar()
            let initial = try realizedToolbarFrame(wideWindow)
            for tool in [ToolType.filledRectangle, .filledCircle, .circle, .filledCircle, .rectangle] {
                wideWindow.overlayView.currentTool = tool
                wideWindow.refreshToolbar()
                let frame = try realizedToolbarFrame(wideWindow)
                XCTAssertEqual(frame.size.width, initial.width, accuracy: 0.5, "\(context): \(tool) keeps the width")
                XCTAssertEqual(frame.size.height, initial.height, accuracy: 0.5, "\(context): \(tool) keeps one row")
                let measured = panel.measuredSize(availableWidth: available)
                XCTAssertEqual(frame.size.width, measured.width, accuracy: 1, "\(context): \(tool) fits the panel")
            }
        }
        try assertSwapsKeepTheBar("Default shortcuts")

        // A custom shortcut far longer than its pair still keeps both versions one width.
        wideWindow.toolbarModel.shortcuts[.filledCircle] = "⌃⌥⇧O"
        panel.fitToContent()
        try assertSwapsKeepTheBar("Custom Filled Oval shortcut")
    }

    func testAShiftDragFromAShapeChipMovesTheBarAndSelectsNothing() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }
        try showBarForPointerEvents(panel)
        let chip = try chipPoint(
            in: panel,
            where: { spy.selectedTool == .rectangle },
            reset: { spy.selectedTool = nil })

        let start = panel.frame.origin
        drag(panel, from: chip, through: [CGVector(dx: 60, dy: 40)], modifierFlags: .shift)
        wait(for: 0.05)

        XCTAssertNil(spy.selectedTool, "A Shift-drag selects neither version")
        XCTAssertEqual(panel.frame.origin.x, start.x + 60, accuracy: 0.5)
        XCTAssertEqual(panel.frame.origin.y, start.y + 40, accuracy: 0.5)

        click(chip, on: panel)
        XCTAssertEqual(spy.selectedTool, .rectangle, "The next plain click is not taken as shifted")
    }

    func testVoiceOverSelectsTheVersionEachShapeChipAnnounces() throws {
        let wasAttached = TestAccessibility.setAssistiveAppAttached(true)
        defer { TestAccessibility.setAssistiveAppAttached(wasAttached) }
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        defer { AppDelegate.shared = appDelegate }
        let host = try XCTUnwrap(window.toolbarPanel?.hostingView)

        let cases: [(shown: ToolType, other: ToolType, chip: String)] = [
            (.rectangle, .filledRectangle, "toolbar.tool.rectangle"),
            (.filledRectangle, .rectangle, "toolbar.tool.rectangle"),
            (.circle, .filledCircle, "toolbar.tool.circle"),
            (.filledCircle, .circle, "toolbar.tool.circle")
        ]
        for testCase in cases {
            window.overlayView.currentTool = testCase.shown
            window.refreshToolbar()
            host.layoutSubtreeIfNeeded()
            let label = TestAccessibility.elements(in: host)[testCase.chip]?.label
            XCTAssertEqual(label, testCase.shown.displayName)

            spy.selectedTool = nil
            TestAccessibility.press(in: host, identifier: testCase.chip)
            XCTAssertEqual(spy.selectedTool, testCase.shown, "Pressing the chip announced as \(label ?? "nil")")

            spy.selectedTool = nil
            let offered = TestAccessibility.customActions(in: host, identifier: testCase.chip)
            XCTAssertEqual(offered.map(\.name), [testCase.other.displayName], "On the chip showing \(testCase.shown)")
            XCTAssertEqual(offered.first?.handler?(), true)
            XCTAssertEqual(spy.selectedTool, testCase.other, "The named action on the chip showing \(testCase.shown)")
        }

        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(
            TestAccessibility.customActions(in: host, identifier: "toolbar.tool.pen").isEmpty,
            "Only the shape chips have a second version")
    }

    func testAStoredPositionIsRestoredOnAFreshOverlayForTheSameDisplay() throws {
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))
        defaults.settings[.toolbarPositions] = [key: [140.0, 500.0]]

        let reopened = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_200, height: 800),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        defer { reopened.close() }

        XCTAssertEqual(reopened.toolbarFrame.minX, 140, accuracy: 0.5)
        XCTAssertEqual(reopened.toolbarFrame.minY, 500, accuracy: 0.5)
    }

    func testMovingTheOverlayDoesNotPersistAPositionTheUserNeverChose() throws {
        window.setFrame(NSRect(x: 0, y: 0, width: 1_000, height: 700), display: false)

        XCTAssertFalse(
            defaults.settings.hasValue(for: .toolbarPositions),
            "Resizing the overlay carries the bar along with it; that is not the user parking it")
        XCTAssertEqual(window.toolbarFrame.minY, 20, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(window.toolbarFrame.minX, 0)
        XCTAssertLessThanOrEqual(
            window.toolbarFrame.maxX, 1_000,
            "A narrower overlay has to pull the bar back inside it")
    }

    func testAToolbarActionDismissesAnOpenQuickPicker() {
        window.performToolbarAction(.colorPicker)
        XCTAssertTrue(window.isQuickPickerOpen)

        window.performToolbarAction(.tool(.pen))

        XCTAssertFalse(
            window.isQuickPickerOpen,
            "A click on the bar no longer reaches the canvas, so the action has to close the picker")
    }

    func testASavedPositionOutsideTheOverlayIsClampedBackIn() throws {
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))
        defaults.settings[.toolbarPositions] = [key: [10_000.0, 10_000.0]]

        let reopened = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_200, height: 800),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        defer { reopened.close() }

        XCTAssertEqual(reopened.toolbarFrame.maxX, 1_200, accuracy: 0.5)
        XCTAssertEqual(reopened.toolbarFrame.maxY, 800, accuracy: 0.5)
    }

    func testReShowingTheBarAfterAResizeRestoresTheSavedOffset() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        appDelegate.overlayWindows[screen] = window
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))
        defaults.settings[.toolbarPositions] = [key: [20.0, 300.0]]

        appDelegate.setToolbarVisible(false)
        window.setFrame(NSRect(x: 0, y: 0, width: 1_000, height: 700), display: false)
        appDelegate.setToolbarVisible(true)

        XCTAssertEqual(
            window.toolbarFrame.minX, 20, accuracy: 0.5,
            "A hidden bar is not carried along by the overlay, so showing it has to place it "
                + "from the saved offset rather than from wherever it was left")
        XCTAssertEqual(window.toolbarFrame.minY, 300, accuracy: 0.5)
    }

    func testAnUnreadableSavedPositionFallsBackToTheDefaultPlacement() throws {
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))
        defaults.setRawValue([key: ["nonsense"]], for: .toolbarPositions)

        let reopened = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_200, height: 800),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        defer { reopened.close() }

        XCTAssertEqual(reopened.toolbarFrame.minY, 20, accuracy: 0.5)
        XCTAssertEqual(reopened.toolbarFrame.midX, 600, accuracy: 0.5)
    }

    func testABarWithNoAppBehindItNeitherReadsNorWritesTheStandardSuite() throws {
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))
        let standard = SettingsStore.standard
        let saved = standard.hasValue(for: .toolbarPositions) ? standard[.toolbarPositions] : nil
        defer {
            if let saved {
                standard[.toolbarPositions] = saved
            } else {
                standard.removeValue(for: .toolbarPositions)
            }
            AppDelegate.shared = appDelegate
        }

        let planted = [key: [140.0, 500.0]]
        standard[.toolbarPositions] = planted
        AppDelegate.shared = nil

        let detachedFromAnyApp = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_200, height: 800),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        defer { detachedFromAnyApp.close() }
        // Whether the bar starts attached is read from a suite this test does not own, so ask
        // for it rather than assuming it. Attaching is also what places it from a saved offset.
        let panel = try XCTUnwrap(detachedFromAnyApp.toolbarPanel)
        panel.attach(to: detachedFromAnyApp)

        XCTAssertEqual(
            detachedFromAnyApp.toolbarFrame.minY, 20, accuracy: 0.5,
            "With no app behind it the bar has no stored position to honor, so it takes the "
                + "default placement rather than the developer's own")
        XCTAssertEqual(detachedFromAnyApp.toolbarFrame.midX, 600, accuracy: 0.5)

        panel.setFrameOrigin(NSPoint(x: 300, y: 400))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: panel)

        XCTAssertEqual(
            standard[.toolbarPositions][key],
            [140, 500],
            "A bar with no user behind it must not rewrite the developer's own suite")
    }

    func testVisibilityPersistsAndUpdatesEveryOverlay() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        appDelegate.overlayWindows[screen] = window

        appDelegate.setToolbarVisible(false)

        XCTAssertEqual(defaults.settings[.toolbarVisible], false)
        XCTAssertFalse(
            window.toolbarPanel?.isAttached ?? true,
            "A hidden bar leaves the overlay's window group; a hidden view would still be clickable")
        XCTAssertFalse(window.toolbarPanel?.isVisible ?? true)
        XCTAssertTrue(window.toolbarFrame.isEmpty)
        XCTAssertEqual(window.toolbarClearance, 0)
        XCTAssertEqual(window.feedbackBottomPadding, 20)

        appDelegate.setToolbarVisible(true)

        XCTAssertTrue(window.toolbarPanel?.isAttached ?? false)
        XCTAssertGreaterThan(window.toolbarClearance, 20)
        XCTAssertEqual(window.feedbackBottomPadding, window.toolbarClearance + 8)
    }

    func testStatusMenuToolbarToggleFlipsItsTitle() throws {
        appDelegate.setupStatusBarItem()
        installedStatusItem = true

        let item = try XCTUnwrap(
            appDelegate.statusItem.menu?.items.first {
                $0.action == #selector(AppDelegate.toggleToolbar)
            }
        )
        XCTAssertEqual(item.title, "Hide Toolbar")
        XCTAssertEqual(item.keyEquivalent, "t")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .option])

        appDelegate.setToolbarVisible(false)
        XCTAssertEqual(item.title, "Show Toolbar")

        appDelegate.setToolbarVisible(true)
        XCTAssertEqual(item.title, "Hide Toolbar")
    }

    func testToolbarModelTracksLiveOverlayStateAndShortcutChanges() throws {
        window.overlayView.currentTool = .highlighter
        window.overlayView.currentColor = .systemBlue
        window.overlayView.currentLineWidth = 16
        window.overlayView.fadeMode = false

        XCTAssertEqual(window.toolbarModel.activeTool, .highlighter)
        XCTAssertTrue(window.toolbarModel.currentColor.isClose(to: .systemBlue))
        XCTAssertEqual(window.toolbarModel.currentWidth, 16)
        XCTAssertFalse(window.toolbarModel.fadeMode)

        XCTAssertEqual(window.toolbarModel.shortcuts[.pen], ShortcutKey.pen.defaultKey)

        ShortcutManager.shared.setShortcut("g", for: .pen)
        XCTAssertEqual(
            window.toolbarModel.shortcuts[.pen], "g",
            "The toolbar snapshot must refresh on .shortcutsDidChange")
    }

    func testHidingShortcutsDropsTheKeycapsAndNarrowsTheBar() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        XCTAssertTrue(window.toolbarModel.showsShortcuts)
        let withKeycaps = panel.frame.size

        defaults.settings[.toolbarShowsShortcuts] = false
        appDelegate.overlayWindows[try XCTUnwrap(NSScreen.main)] = window
        appDelegate.applyToolbarAppearance()

        XCTAssertFalse(window.toolbarModel.showsShortcuts)
        XCTAssertLessThan(panel.frame.width, withKeycaps.width, "Without keycaps the chips are icon-only")
        // The window server rounds the frame to whole points, hence the 1 pt tolerance.
        let barCenter = panel.frame.midX - window.frame.minX
        XCTAssertEqual(barCenter, window.frame.width / 2, accuracy: 1, "A row re-measured in place stays centered")
        XCTAssertEqual(window.toolbarFrame.minY, 20, accuracy: 0.5)
    }

    func testAParkedBarKeepsItsSpotWhenShortcutsToggleAcrossAHide() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))
        appDelegate.overlayWindows[try XCTUnwrap(NSScreen.main)] = window
        panel.setFrameOrigin(NSPoint(x: window.frame.minX + 140, y: window.frame.minY + 500))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: panel)

        defaults.settings[.toolbarShowsShortcuts] = false
        appDelegate.applyToolbarAppearance()
        let narrowed = window.toolbarFrame
        XCTAssertGreaterThan(narrowed.minX, 140, "The narrower bar is re-centered on its old spot")

        appDelegate.setToolbarVisible(false)
        appDelegate.setToolbarVisible(true)

        XCTAssertEqual(
            window.toolbarFrame.minX,
            narrowed.minX,
            accuracy: 0.5,
            "Showing the bar again must not jump it back by half the width change")
        XCTAssertEqual(window.toolbarFrame.minY, 500, accuracy: 0.5)
        let stored = try XCTUnwrap(defaults.settings[.toolbarPositions][key])
        XCTAssertEqual(stored[0], Double(narrowed.minX), accuracy: 0.5)
    }

    func testTogglingShortcutsDoesNotSaveABarThatWasNeverMoved() throws {
        appDelegate.overlayWindows[try XCTUnwrap(NSScreen.main)] = window

        defaults.settings[.toolbarShowsShortcuts] = false
        appDelegate.applyToolbarAppearance()

        XCTAssertFalse(
            defaults.settings.hasValue(for: .toolbarPositions),
            "A bar at its default keeps following the default instead of being pinned there")
    }

    func testWidthPickerClearsAVerticalBarParkedMidScreenOnANarrowDisplay() throws {
        let narrow = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 900),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        defer { narrow.close() }
        defaults.settings[.toolbarLayout] = .vertical
        narrow.refreshToolbarAppearance()
        let panel = try XCTUnwrap(narrow.toolbarPanel)
        panel.setFrameOrigin(
            NSPoint(
                x: narrow.frame.midX - panel.frame.width / 2,
                y: narrow.frame.midY - panel.frame.height / 2))
        let bar = narrow.toolbarFrame
        let picker = QuickPickerView.pickerSize(for: .width)
        XCTAssertLessThan(bar.minX - ToolbarPanel.pickerGap - 16, picker.width, "The side areas must be too narrow")

        narrow.beginQuickPicker(.width, anchor: NSPoint(x: bar.midX, y: bar.midY))
        defer { narrow.cancelQuickPicker() }
        let shown = try XCTUnwrap(narrow.overlayView.subviews.compactMap { $0 as? QuickPickerView }.first)

        XCTAssertFalse(shown.frame.intersects(bar), "The picker must not land on the column")
        XCTAssertTrue(narrow.overlayView.bounds.contains(shown.frame), "Nor off the edge of the display")
    }

    func testVerticalLayoutIsAColumnRestingAlongTheLeftEdge() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let row = panel.frame.size

        defaults.settings[.toolbarLayout] = .vertical
        appDelegate.overlayWindows[try XCTUnwrap(NSScreen.main)] = window
        appDelegate.applyToolbarAppearance()

        XCTAssertEqual(window.toolbarModel.layout, .vertical)
        XCTAssertGreaterThan(panel.frame.height, panel.frame.width, "A column is taller than wide")
        XCTAssertLessThan(panel.frame.width, row.width)
        XCTAssertEqual(window.toolbarFrame.minX, ToolbarPanel.edgeInset, accuracy: 0.5)
        XCTAssertEqual(window.toolbarFrame.midY, window.frame.height / 2, accuracy: 0.5)
        XCTAssertFalse(
            defaults.settings.hasValue(for: .verticalToolbarPositions),
            "Placing the column at its default must not be recorded as the user parking it there")
    }

    func testEachLayoutRemembersItsOwnPosition() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        let key = try XCTUnwrap(ToolbarPanel.displayKey(for: window))
        appDelegate.overlayWindows[try XCTUnwrap(NSScreen.main)] = window

        panel.setFrameOrigin(NSPoint(x: window.frame.minX + 140, y: window.frame.minY + 500))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: panel)

        defaults.settings[.toolbarLayout] = .vertical
        appDelegate.applyToolbarAppearance()
        panel.setFrameOrigin(NSPoint(x: window.frame.minX + 900, y: window.frame.minY + 100))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: panel)

        XCTAssertEqual(defaults.settings[.toolbarPositions][key], [140, 500])
        XCTAssertEqual(defaults.settings[.verticalToolbarPositions][key], [900, 100])

        defaults.settings[.toolbarLayout] = .horizontal
        appDelegate.applyToolbarAppearance()
        XCTAssertEqual(window.toolbarFrame.minX, 140, accuracy: 0.5)
        XCTAssertEqual(window.toolbarFrame.minY, 500, accuracy: 0.5)
    }

    func testWidthChipSizeFollowsCanonicalWidthLadder() {
        window.toolbarModel.currentWidth = QuickPickerView.widthOptions.first!
        let smallest = window.toolbarModel.widthDotDiameter
        window.toolbarModel.currentWidth = QuickPickerView.widthOptions.last!
        let largest = window.toolbarModel.widthDotDiameter

        XCTAssertEqual(smallest, 4)
        XCTAssertEqual(largest, 14)
        XCTAssertGreaterThan(largest, smallest)
    }

    func testToolbarActionsUseExistingToolFadePickerAndCanvasAuthorities() {
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy

        window.performToolbarAction(.tool(.rectangle))
        window.performToolbarAction(.toggleFade)
        XCTAssertEqual(spy.selectedTool, .rectangle)
        XCTAssertTrue(spy.didToggleFade)

        window.performToolbarAction(.colorPicker)
        XCTAssertTrue(window.isQuickPickerOpen)
        window.cancelQuickPicker()
        window.performToolbarAction(.widthPicker)
        XCTAssertTrue(window.isQuickPickerOpen)
        window.cancelQuickPicker()

        let path = TestFactory.createDrawingPath(
            points: [TestFactory.createTimedPoint(x: 20, y: 20)]
        )
        window.overlayView.currentTool = .pen
        window.overlayView.paths.append(path)
        // Delete Last means the current tool's newest item, not the newest item overall.
        window.overlayView.arrows.append(TestFactory.createArrow())
        window.performToolbarAction(.deleteLast)
        XCTAssertTrue(window.overlayView.paths.isEmpty)
        XCTAssertEqual(window.overlayView.arrows.count, 1, "The newer arrow belongs to another tool")
        window.overlayView.arrows.removeAll()

        window.overlayView.paths.append(path)
        window.performToolbarAction(.clearAll)
        XCTAssertTrue(window.overlayView.paths.isEmpty)

        window.undoManager?.removeAllActions()

        window.overlayView.registerUndo(action: .addPath(path))
        window.overlayView.paths.append(path)
        window.performToolbarAction(.undo)
        XCTAssertTrue(window.overlayView.paths.isEmpty)

        AppDelegate.shared = appDelegate
    }

    func testToolbarClearAllCommitsTheLabelBeingTypedSoUndoRestoresIt() throws {
        let view = try XCTUnwrap(window.overlayView)
        let point = NSPoint(x: 100, y: 100)
        view.currentTextAnnotation = TextAnnotation(
            text: "", position: point, color: .red, fontSize: defaultTextAnnotationFontSize)
        view.createTextField(at: point, withText: "")
        try XCTUnwrap(view.activeTextField).stringValue = "Draft"
        // Typing and the click on Clear All are separate events, each with its own undo group.
        wait(for: 0.01)

        window.performToolbarAction(.clearAll)
        wait(for: 0.01)
        XCTAssertNil(view.activeTextField)
        XCTAssertTrue(view.textAnnotations.isEmpty)

        window.performToolbarAction(.undo)
        XCTAssertEqual(view.textAnnotations.map(\.text), ["Draft"])
    }

    func testQuickPickerPlacementAndFeedbackClearVisibleToolbar() throws {
        let clearance = window.toolbarClearance
        XCTAssertGreaterThan(clearance, 0)

        window.beginQuickPicker(.color, anchor: NSPoint(x: 600, y: 0))
        let picker = try XCTUnwrap(
            window.overlayView.subviews.compactMap { $0 as? QuickPickerView }.first
        )

        XCTAssertGreaterThanOrEqual(picker.frame.minY, clearance)
        XCTAssertEqual(window.feedbackBottomPadding, clearance + 8)
        window.cancelQuickPicker()
    }

    func testQuickPickerClearsAToolbarParkedAtTheTop() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        panel.setFrameOrigin(
            NSPoint(
                x: window.frame.midX - panel.frame.width / 2,
                y: window.frame.maxY - panel.frame.height - 20))
        let bar = window.toolbarFrame
        XCTAssertGreaterThan(bar.minY, window.frame.height / 2)

        window.beginQuickPicker(.color, anchor: NSPoint(x: 600, y: 780))
        defer { window.cancelQuickPicker() }
        let picker = try XCTUnwrap(
            window.overlayView.subviews.compactMap { $0 as? QuickPickerView }.first
        )

        XCTAssertLessThanOrEqual(
            picker.frame.maxY, bar.minY,
            "The picker has to clear the bar wherever the user parked it, not just at the bottom")
    }

    func testFeedbackKeepsItsUsualLiftWhenTheBarIsAwayFromTheBottom() throws {
        let panel = try XCTUnwrap(window.toolbarPanel)
        panel.setFrameOrigin(NSPoint(x: 100, y: window.frame.minY + 400))

        XCTAssertEqual(
            window.toolbarClearance, 0,
            "A bar parked mid-canvas is nowhere near the feedback pill")
        XCTAssertEqual(window.feedbackBottomPadding, 20)
    }

    func testOptionCommandTTogglesPersistedVisibility() throws {
        window.sendEvent(try XCTUnwrap(toolbarToggleEvent()))

        XCTAssertFalse(appDelegate.toolbarVisible)
    }

    func testHoldingOptionCommandTTogglesOnlyOnce() throws {
        window.sendEvent(try XCTUnwrap(toolbarToggleEvent()))
        XCTAssertFalse(appDelegate.toolbarVisible)

        window.sendEvent(try XCTUnwrap(toolbarToggleEvent(isARepeat: true)))

        XCTAssertEqual(
            defaults.settings[.toolbarVisible], false,
            "An auto-repeat of the held chord must not toggle the toolbar back on")
        XCTAssertFalse(appDelegate.toolbarVisible)
    }

    func testCommandTAloneLeavesTheToolbarAlone() throws {
        window.sendEvent(try XCTUnwrap(toolbarToggleEvent(modifierFlags: [.command])))

        XCTAssertTrue(
            appDelegate.toolbarVisible,
            "The toggle is Option+Command+T; Command+T alone must not claim it")
    }

    func testToolbarToggleDoesNotFireWhileEditingAnnotationText() throws {
        _ = try XCTUnwrap(startEditingAnnotationText())

        XCTAssertTrue(appDelegate.toolbarVisible)

        window.sendEvent(try XCTUnwrap(toolbarToggleEvent()))
        XCTAssertTrue(
            appDelegate.toolbarVisible,
            "Option+Command+T must not toggle the toolbar from sendEvent while editing")
    }

    func testEscapeKeepsClosingTheOverlay() throws {
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy

        window.sendEvent(try XCTUnwrap(escapeEvent()))

        XCTAssertTrue(spy.didToggleOverlay, "Escape closes the overlay, as it always has")
    }

    func testToolbarHostAcceptsFirstMouse() throws {
        let host = try XCTUnwrap(window.toolbarPanel?.hostingView)

        XCTAssertTrue(
            host.acceptsFirstMouse(for: nil),
            "Chips live in a nonactivating panel; the host must take the first click")
    }

    func testAlwaysOnModePassesClicksThroughAndHidesToolbar() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        appDelegate.overlayWindows[screen] = window
        appDelegate.alwaysOnMode = false
        window.overlayView.currentTool = .pen
        appDelegate.toggleAlwaysOnMode()
        defer {
            if appDelegate.alwaysOnMode {
                appDelegate.toggleAlwaysOnMode()
            }
        }
        window.contentView?.layoutSubtreeIfNeeded()

        XCTAssertTrue(
            window.ignoresMouseEvents,
            "Always-On is a read-only overlay; every click belongs to the app underneath")
        XCTAssertTrue(window.overlayView.isReadOnlyMode)
        XCTAssertFalse(
            window.toolbarPanel?.isAttached ?? true,
            "A parent that ignores mouse events does not make a child click-through, so "
                + "Always-On has to take the bar out of the window group entirely")
        XCTAssertFalse(window.toolbarPanel?.isVisible ?? true)

        let canvasStart = NSPoint(x: 100, y: 300)
        let canvasEnd = NSPoint(x: 180, y: 360)
        sendMouse(.leftMouseDown, at: canvasStart)
        sendMouse(.leftMouseDragged, at: canvasEnd)
        sendMouse(.leftMouseUp, at: canvasEnd)

        XCTAssertTrue(window.overlayView.paths.isEmpty, "Always-On must never draw")
        XCTAssertEqual(window.anchorPoint, .zero)

        appDelegate.toggleAlwaysOnMode()

        XCTAssertFalse(window.ignoresMouseEvents)
        XCTAssertFalse(window.overlayView.isReadOnlyMode)
        XCTAssertTrue(
            window.toolbarPanel?.isAttached ?? false,
            "Leaving Always-On restores the toolbar")
    }

    func testToolbarActionFinalizesActiveTextAnnotation() throws {
        let field = try XCTUnwrap(startEditingAnnotationText())
        field.stringValue = "Keep me"
        field.currentEditor()?.string = "Keep me"

        window.performToolbarAction(.tool(.pen))

        XCTAssertNil(window.overlayView.activeTextField)
        XCTAssertEqual(window.overlayView.textAnnotations.last?.text, "Keep me")
    }

    func testCanvasStrokeCrossingToolbarIsNotCaptured() throws {
        window.overlayView.currentTool = .pen
        let canvasStart = NSPoint(x: 100, y: 300)
        let overBar = NSPoint(x: window.toolbarFrame.midX, y: window.toolbarFrame.midY)

        sendMouse(.leftMouseDown, at: canvasStart)
        XCTAssertEqual(window.anchorPoint, canvasStart)

        sendMouse(.leftMouseDragged, at: overBar)
        sendMouse(.leftMouseUp, at: overBar)

        XCTAssertFalse(
            window.overlayView.paths.isEmpty,
            "A canvas-origin stroke must finish even if drag/up cross the toolbar")
        XCTAssertEqual(window.anchorPoint, canvasStart)
    }

    func testToolbarViewWrapsToASecondRowWhenWidthIsTight() {
        let wide = NSHostingController(rootView: ToolbarView(model: window.toolbarModel) { _ in })
            .sizeThatFits(in: CGSize(width: 1_200, height: 200))
        let narrow = NSHostingController(rootView: ToolbarView(model: window.toolbarModel) { _ in })
            .sizeThatFits(in: CGSize(width: 700, height: 200))

        XCTAssertGreaterThan(
            narrow.height, wide.height,
            "A narrow proposal must take the stacked ViewThatFits layout")
    }

    func testToolbarWrapsToASecondRowInANarrowWindow() throws {
        let narrowWindow = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 800),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        defer { narrowWindow.close() }

        let wideFrame = try realizedToolbarFrame(window)
        let narrowFrame = try realizedToolbarFrame(narrowWindow)

        XCTAssertEqual(narrowWindow.frame.width, 700, accuracy: 0.5)
        XCTAssertLessThanOrEqual(
            narrowFrame.width, 700 - 40,
            "Toolbar width \(narrowFrame.width) must stay inside the 20pt margins")
        XCTAssertGreaterThan(
            narrowFrame.height, wideFrame.height,
            "Narrow height \(narrowFrame.height) must exceed wide height \(wideFrame.height)")

        let panel = try XCTUnwrap(window.toolbarPanel)
        XCTAssertGreaterThan(
            panel.measuredSize(availableWidth: 700).height,
            panel.measuredSize(availableWidth: 1_880).height,
            "The production measurer must still wrap after a wide proposal")
    }

    func testAttachedToolbarStaysSingleRowOnA1920Overlay() throws {
        let wideWindow = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_920, height: 1_080),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        defer { wideWindow.close() }
        let panel = try XCTUnwrap(wideWindow.toolbarPanel)
        let host = try XCTUnwrap(panel.hostingView)
        let wideFrame = try realizedToolbarFrame(wideWindow)

        XCTAssertTrue(
            host.sizingOptions.isEmpty,
            "The displayed host must not publish stacked min/ideal/max sizes to the panel")
        XCTAssertEqual(
            host.frame.size.width, wideFrame.width, accuracy: 0.5,
            "The attached host has to occupy the measured panel, not a leftover stacked frame")
        XCTAssertEqual(host.frame.size.height, wideFrame.height, accuracy: 0.5)

        let available = 1_920 - ToolbarPanel.edgeInset * 2
        let measured = panel.measuredSize(availableWidth: available)
        XCTAssertEqual(
            wideFrame.width, measured.width, accuracy: 1,
            "Live panel width \(wideFrame.width) must match production measurement \(measured.width)")
        XCTAssertEqual(
            wideFrame.height, measured.height, accuracy: 1,
            "Live panel height \(wideFrame.height) must match production measurement \(measured.height)")

        let oneRow = NSHostingController(rootView: ToolbarView(model: wideWindow.toolbarModel) { _ in })
            .sizeThatFits(in: CGSize(width: available, height: 200))
        let stacked = NSHostingController(rootView: ToolbarView(model: wideWindow.toolbarModel) { _ in })
            .sizeThatFits(in: CGSize(width: 700, height: 200))

        XCTAssertEqual(
            wideFrame.height, oneRow.height, accuracy: 1,
            "A 1920pt overlay must keep the one-row height \(oneRow.height), not stacked \(stacked.height)")
        XCTAssertLessThan(wideFrame.height, stacked.height)
        XCTAssertGreaterThan(
            wideFrame.width, stacked.width,
            "One-row width \(wideFrame.width) must exceed the stacked width \(stacked.width)")
        XCTAssertLessThanOrEqual(wideFrame.width, available)
        // Do not assert `host.fittingSize` here: with `sizingOptions = []` it reports
        // 0×0. The live frame vs `measuredSize` / `sizeThatFits` checks above are the
        // production path.
    }

    func testToolbarFollowsOverlayWidthAfterAttachAndResize() throws {
        let wideWindow = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_920, height: 1_080),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        defer { wideWindow.close() }

        let initial = try realizedToolbarFrame(wideWindow)
        wideWindow.setFrame(NSRect(x: 0, y: 0, width: 700, height: 800), display: true)
        let wrapped = try realizedToolbarFrame(wideWindow)
        wideWindow.setFrame(NSRect(x: 0, y: 0, width: 1_920, height: 1_080), display: true)
        let restored = try realizedToolbarFrame(wideWindow)

        XCTAssertGreaterThan(
            wrapped.height, initial.height,
            "Resizing to 700pt must take the stacked layout")
        XCTAssertLessThanOrEqual(wrapped.width, 700 - ToolbarPanel.edgeInset * 2)
        XCTAssertEqual(
            restored.height, initial.height, accuracy: 1,
            "Growing back to 1920pt must return to one row, not keep the stacked height")
        XCTAssertGreaterThan(restored.width, wrapped.width)
    }

    func testPlacementBoundsPicksTheLargestSlabLeftByTheBar() {
        let bounds = NSRect(x: 0, y: 0, width: 1_200, height: 800)
        let gap: CGFloat = 8
        let cases: [(name: String, bar: NSRect, expected: NSRect)] = [
            (
                "a bar resting at the bottom leaves the canvas above it",
                NSRect(x: 400, y: 20, width: 400, height: 60),
                NSRect(x: 0, y: 88, width: 1_200, height: 712)
            ),
            (
                "a bar parked at the top leaves the canvas below it",
                NSRect(x: 400, y: 720, width: 400, height: 60),
                NSRect(x: 0, y: 0, width: 1_200, height: 712)
            ),
            (
                "a bar against the left edge leaves the canvas to its right",
                NSRect(x: 0, y: 300, width: 200, height: 60),
                NSRect(x: 208, y: 0, width: 992, height: 800)
            ),
            (
                "a bar against the right edge leaves the canvas to its left",
                NSRect(x: 1_000, y: 300, width: 200, height: 60),
                NSRect(x: 0, y: 0, width: 992, height: 800)
            ),
            (
                "a bar somewhere else entirely costs the bounds nothing",
                NSRect(x: 2_000, y: 2_000, width: 400, height: 60),
                bounds
            ),
            ("a hidden bar costs the bounds nothing", .zero, bounds),
            ("a bar that covers everything leaves the bounds as they were", bounds, bounds),
        ]

        for testCase in cases {
            XCTAssertEqual(
                OverlayWindow.placementBounds(bounds, clearing: testCase.bar, gap: gap, fitting: .zero),
                testCase.expected,
                testCase.name)
        }
    }

    func testPlacementBoundsSkipsSlabsThePickerDoesNotFit() {
        let bounds = NSRect(x: 0, y: 0, width: 800, height: 900)
        let column = NSRect(x: 360, y: 100, width: 50, height: 600)
        let widthPicker = QuickPickerView.pickerSize(for: .width)
        XCTAssertGreaterThan(widthPicker.width, 382 - 16, "The side slabs must be too narrow for this to test anything")

        XCTAssertEqual(
            OverlayWindow.placementBounds(bounds, clearing: column, gap: 8, fitting: .zero),
            NSRect(x: 418, y: 0, width: 382, height: 900),
            "With no size to fit, the tall side slab still wins on area")
        XCTAssertEqual(
            OverlayWindow.placementBounds(bounds, clearing: column, gap: 8, fitting: widthPicker),
            NSRect(x: 0, y: 708, width: 800, height: 192),
            "The width picker fits only above or below the column, so the larger of those wins")
    }

    func testAToolbarActionNeverSwitchesToSelectAfterCommittingText() throws {
        defaults.settings[.selectAfterPlacingText] = true
        let field = try XCTUnwrap(startEditingAnnotationText())
        field.stringValue = "Keep me"
        field.currentEditor()?.string = "Keep me"

        window.performToolbarAction(.undo)

        XCTAssertNil(window.overlayView.activeTextField)
        XCTAssertEqual(
            window.overlayView.currentTool, .text,
            "Pressing a toolbar button is not the user finishing a label, so the opt-in switch "
                + "to Select must not fire here")
    }

    func testRemappedFadeAndToolbarReplaceTheirOldKeys() throws {
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        let shortcuts = ShortcutManager.shared
        XCTAssertTrue(shortcuts.setShortcut("j", for: .toggleFade))
        XCTAssertTrue(shortcuts.setShortcut(ShortcutBinding("u", modifiers: [.command, .shift]), for: .toggleToolbar))

        window.sendEvent(try shortcutEvent(" ", keyCode: 49))
        XCTAssertFalse(spy.didToggleFade)
        window.sendEvent(try shortcutEvent("j", keyCode: 38))
        XCTAssertTrue(spy.didToggleFade)
        window.sendEvent(try XCTUnwrap(toolbarToggleEvent()))
        XCTAssertTrue(spy.toolbarVisible)
        window.sendEvent(try shortcutEvent("u", keyCode: 32, modifiers: [.command, .shift]))
        XCTAssertFalse(spy.toolbarVisible)
        window.sendEvent(try shortcutEvent("u", keyCode: 32, modifiers: [.command, .shift], repeatKey: true))
        XCTAssertFalse(spy.toolbarVisible, "Holding the new toolbar binding must only toggle once")

        spy.didToggleFade = false
        shortcuts.clearShortcut(tool: .toggleFade)
        window.sendEvent(try shortcutEvent("j", keyCode: 38))
        XCTAssertFalse(spy.didToggleFade)
    }

    func testRemappedClearAllDoesNotLeaveCommandDeleteActive() throws {
        let shortcuts = ShortcutManager.shared
        XCTAssertTrue(shortcuts.setShortcut(ShortcutBinding("j", modifiers: .option), for: .clearAll))
        window.overlayView.fadeMode = false
        window.overlayView.currentTool = .pen
        window.overlayView.paths.append(TestFactory.createDrawingPath())
        window.overlayView.paths.append(TestFactory.createDrawingPath())
        window.keyDown(with: try shortcutEvent("", keyCode: 51, modifiers: .command))
        XCTAssertEqual(window.overlayView.paths.count, 2, "Unbound, it doesn't fall back to Delete")
        window.sendEvent(try shortcutEvent("j", keyCode: 38, modifiers: .option))
        XCTAssertTrue(window.overlayView.paths.isEmpty)
        window.overlayView.undo()
        XCTAssertEqual(window.overlayView.paths.count, 2)
        window.keyDown(with: try shortcutEvent("", keyCode: 51))
        XCTAssertEqual(window.overlayView.paths.count, 1, "Bare Delete stays fixed")
    }

    func testCommandDeleteEditsTheLabelBeingTypedInsteadOfClearing() throws {
        appDelegate.setupStatusBarItem()
        installedStatusItem = true
        appDelegate.overlayKeyWindowOverride = true
        window.overlayView.fadeMode = false
        window.overlayView.paths.append(TestFactory.createDrawingPath())
        let field = try XCTUnwrap(startEditingAnnotationText())
        let editor = try XCTUnwrap(field.currentEditor())
        editor.string = "first\nsecond line"
        editor.selectedRange = NSRange(location: 12, length: 0)
        let commandDelete = try shortcutEvent("\u{7f}", keyCode: 51, modifiers: .command)

        // Returning true is what keeps AppKit from offering the key to the status menu.
        XCTAssertTrue(window.performKeyEquivalent(with: commandDelete))
        XCTAssertEqual(editor.string, "first\n line")
        XCTAssertEqual(window.overlayView.paths.count, 1)
        XCTAssertNotNil(window.overlayView.activeTextField, "The label is still being typed")

        window.overlayView.cancelTextAnnotation()
        XCTAssertTrue(window.performKeyEquivalent(with: commandDelete))
        XCTAssertTrue(window.overlayView.paths.isEmpty)
    }

    func testRemappedSizeStepsRepeatAndUseTheActiveToolLadder() throws {
        XCTAssertTrue(ShortcutManager.shared.setShortcut("j", for: .decreaseSize))
        XCTAssertTrue(ShortcutManager.shared.setShortcut(ShortcutBinding("u", modifiers: .option), for: .increaseSize))
        window.overlayView.currentTool = .pen
        window.overlayView.currentLineWidth = 3
        window.sendEvent(try shortcutEvent("[", keyCode: 33))
        XCTAssertEqual(window.overlayView.currentLineWidth, 3)
        window.sendEvent(try shortcutEvent("j", keyCode: 38))
        XCTAssertEqual(window.overlayView.currentLineWidth, 2)
        window.sendEvent(try shortcutEvent("u", keyCode: 32, modifiers: .option))
        window.sendEvent(try shortcutEvent("u", keyCode: 32, modifiers: .option, repeatKey: true))
        XCTAssertEqual(window.overlayView.currentLineWidth, 5)

        window.overlayView.currentTool = .text
        defaults.settings[.textFontSize] = QuickPickerView.fontSizeOptions[1]
        window.sendEvent(try shortcutEvent("j", keyCode: 38))
        XCTAssertEqual(defaults.settings[.textFontSize], QuickPickerView.fontSizeOptions[0])
        window.overlayView.currentTool = .counter
        defaults.settings[.counterFontSize] = QuickPickerView.counterSizeOptions[1]
        window.sendEvent(try shortcutEvent("u", keyCode: 32, modifiers: .option))
        XCTAssertEqual(defaults.settings[.counterFontSize], QuickPickerView.counterSizeOptions[2])
    }

    func testRemappedActionsYieldToPickerAndTextEditing() throws {
        let spy = ToolbarAppDelegateSpy(userDefaults: defaults)
        AppDelegate.shared = spy
        XCTAssertTrue(ShortcutManager.shared.setShortcut("j", for: .toggleFade))
        XCTAssertTrue(ShortcutManager.shared.setShortcut("u", for: .clearAll))
        XCTAssertTrue(ShortcutManager.shared.setShortcut("i", for: .increaseSize))
        window.overlayView.paths.append(TestFactory.createDrawingPath())
        let originalWidth = window.overlayView.currentLineWidth
        window.beginQuickPicker(.color)
        for (key, code): (String, UInt16) in [("j", 38), ("u", 32), ("i", 34)] {
            window.sendEvent(try shortcutEvent(key, keyCode: code))
        }
        XCTAssertTrue(window.isQuickPickerOpen)
        XCTAssertFalse(spy.didToggleFade)
        XCTAssertEqual(window.overlayView.paths.count, 1)
        XCTAssertEqual(window.overlayView.currentLineWidth, originalWidth)
        window.cancelQuickPicker()

        _ = try XCTUnwrap(startEditingAnnotationText())
        for (key, code): (String, UInt16) in [("j", 38), ("u", 32), ("i", 34)] {
            window.sendEvent(try shortcutEvent(key, keyCode: code))
        }
        XCTAssertFalse(spy.didToggleFade)
        XCTAssertEqual(window.overlayView.paths.count, 1)
        XCTAssertEqual(window.overlayView.currentLineWidth, originalWidth)
    }

    func testPickerChordReleaseWorksAfterModifierRelease() async throws {
        XCTAssertTrue(ShortcutManager.shared.setShortcut(ShortcutBinding("{", modifiers: .shift), for: .colorPicker))
        window.sendEvent(try shortcutEvent("{", keyCode: 33, modifiers: .shift))
        XCTAssertTrue(window.isQuickPickerOpen)
        try await Task.sleep(for: .milliseconds(300))
        // Releasing Shift first changes "{" to "[" on key-up; the physical key is unchanged.
        window.sendEvent(try XCTUnwrap(TestEvents.createKeyEvent(type: .keyUp, keyCode: 33,
            characters: "[", windowNumber: window.windowNumber)))
        let dismissDeadline = Date().addingTimeInterval(10)
        while window.isQuickPickerOpen && Date() < dismissDeadline {
            // Yield the main actor so the picker's main-queue dismissal can run.
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(window.isQuickPickerOpen, "The held picker must commit on release of its activation key")
    }

    func testMenuAndToolbarReflectChordsClearingAndRestoring() throws {
        appDelegate.setupStatusBarItem()
        installedStatusItem = true
        let shortcuts = ShortcutManager.shared
        let cases: [(ShortcutKey, Selector, ShortcutBinding)] = [
            (.toggleFade, #selector(AppDelegate.toggleFadeMode(_:)), ShortcutBinding("j", modifiers: .option)),
            (.toggleToolbar, #selector(AppDelegate.toggleToolbar), ShortcutBinding("u", modifiers: .command)),
            (.clearAll, #selector(AppDelegate.clearAllAnnotations), ShortcutBinding("i", modifiers: [.control, .shift]))
        ]
        for (action, selector, binding) in cases {
            XCTAssertTrue(shortcuts.setShortcut(binding, for: action))
            appDelegate.refreshMenuKeyEquivalents()
            let item = try XCTUnwrap(appDelegate.statusItem.menu?.items.first { $0.action == selector })
            XCTAssertEqual(item.keyEquivalent, binding.menuKeyEquivalent)
            XCTAssertEqual(item.keyEquivalentModifierMask, binding.modifiers)
            XCTAssertEqual(window.toolbarModel.shortcuts[action], binding.displayValue)
            shortcuts.clearShortcut(tool: action)
            appDelegate.refreshMenuKeyEquivalents()
            XCTAssertEqual(item.keyEquivalent, "")
            XCTAssertEqual(item.keyEquivalentModifierMask, [])
            XCTAssertEqual(window.toolbarModel.shortcuts[action], "")
            XCTAssertTrue(shortcuts.resetToDefault(tool: action))
            appDelegate.refreshMenuKeyEquivalents()
            XCTAssertEqual(item.keyEquivalent, action.defaultBinding.menuKeyEquivalent)
            XCTAssertEqual(item.keyEquivalentModifierMask, action.defaultBinding.modifiers)
        }
    }

    /// Orders the overlay and its toolbar on screen and lays out the displayed host, which is
    /// the production path the 1200/700 wrap tests used to skip. Off-screen `toolbarFrame`
    /// reads the measurer's `setFrame` result and never sees NSHostingView snap the panel
    /// back to a stacked size.
    private func realizedToolbarFrame(_ overlay: OverlayWindow) throws -> NSRect {
        let panel = try XCTUnwrap(overlay.toolbarPanel)
        let host = try XCTUnwrap(panel.hostingView)
        overlay.orderFrontRegardless()
        panel.orderFrontRegardless()
        overlay.contentView?.layoutSubtreeIfNeeded()
        host.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(0.15)
        while Date() < deadline {
            _ = CFRunLoopRunInMode(.defaultMode, 0.01, false)
        }
        return overlay.toolbarFrame
    }

    private func shortcutEvent(_ key: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [],
                               repeatKey: Bool = false) throws -> NSEvent {
        try XCTUnwrap(TestEvents.createKeyEvent(type: .keyDown, keyCode: keyCode,
            modifierFlags: modifiers, characters: key, windowNumber: window.windowNumber, isARepeat: repeatKey))
    }

    private func toolbarToggleEvent(
        modifierFlags: NSEvent.ModifierFlags = [.command, .option],
        isARepeat: Bool = false
    ) -> NSEvent? {
        TestEvents.createKeyEvent(
            type: .keyDown,
            keyCode: 17,
            modifierFlags: modifierFlags,
            characters: modifierFlags.contains(.option) ? "\u{2020}" : "t",
            charactersIgnoringModifiers: "t",
            windowNumber: window.windowNumber,
            isARepeat: isARepeat
        )
    }

    private func escapeEvent() -> NSEvent? {
        TestEvents.createKeyEvent(
            type: .keyDown,
            keyCode: 53,
            characters: "\u{1b}",
            windowNumber: window.windowNumber
        )
    }

    private func sendMouse(_ type: NSEvent.EventType, at location: NSPoint) {
        window.sendEvent(
            TestEvents.createMouseEvent(
                type: type, location: location, windowNumber: window.windowNumber)!)
    }

    private func startEditingAnnotationText() throws -> NSTextField? {
        window.overlayView.currentTool = .text
        window.overlayView.currentTextAnnotation = TextAnnotation(
            text: "",
            position: NSPoint(x: 120, y: 120),
            color: .black,
            fontSize: defaultTextAnnotationFontSize
        )
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        window.overlayView.createTextField(
            at: NSPoint(x: 120, y: 120), withText: "")
        let field = try XCTUnwrap(
            window.overlayView.activeTextField, "Expected an annotation text field")
        if window.firstResponder !== field && window.firstResponder !== field.currentEditor() {
            window.makeFirstResponder(field)
        }
        if field.currentEditor() == nil {
            field.becomeFirstResponder()
        }
        return field
    }
}

@MainActor
private final class ToolbarAppDelegateSpy: AppDelegate {
    var selectedTool: ToolType?
    var didToggleFade = false
    var didToggleOverlay = false

    override func toggleOverlay() {
        didToggleOverlay = true
    }

    override func switchTool(to tool: ToolType, persist: Bool = true) {
        selectedTool = tool
    }

    override func toggleFadeMode(_ sender: Any?) {
        didToggleFade = true
    }
}

@MainActor
final class ToolbarPressTests: XCTestCase {
    func testAStationaryPressIsAClick() {
        let press = ToolbarPress()
        press.begin(screenPoint: NSPoint(x: 100, y: 80), windowOrigin: NSPoint(x: 40, y: 20))
        press.consider(screenPoint: NSPoint(x: 100, y: 80), windowOrigin: NSPoint(x: 40, y: 20))
        XCTAssertFalse(press.isDrag)
    }

    func testPointerTravelAtTheThresholdIsADrag() {
        let press = ToolbarPress()
        press.begin(screenPoint: .zero, windowOrigin: .zero)
        press.consider(
            screenPoint: NSPoint(x: ToolbarPress.dragThreshold, y: 0), windowOrigin: .zero)
        XCTAssertTrue(press.isDrag)
    }

    func testPointerTravelJustBelowTheThresholdIsAClick() {
        let press = ToolbarPress()
        press.begin(screenPoint: .zero, windowOrigin: .zero)
        press.consider(
            screenPoint: NSPoint(x: ToolbarPress.dragThreshold - 0.5, y: 0), windowOrigin: .zero)
        XCTAssertFalse(press.isDrag)
    }

    func testTheBarMovingAtTheThresholdIsADragEvenIfThePointerStaysInTheChip() {
        let press = ToolbarPress()
        let pointer = NSPoint(x: 50, y: 20)
        press.begin(screenPoint: pointer, windowOrigin: NSPoint(x: 100, y: 80))
        press.consider(
            screenPoint: pointer,
            windowOrigin: NSPoint(x: 100 + ToolbarPress.dragThreshold, y: 80))
        XCTAssertTrue(
            press.isDrag,
            "The chip rides with the bar, so a drag cannot be judged by the pointer staying inside it")
    }

    func testEndClearsTheDragSoTheNextClickCanFire() {
        let press = ToolbarPress()
        press.begin(screenPoint: .zero, windowOrigin: .zero)
        press.consider(screenPoint: NSPoint(x: 40, y: 0), windowOrigin: .zero)
        XCTAssertTrue(press.isDrag)

        press.end()
        XCTAssertFalse(press.isDrag)

        press.begin(screenPoint: .zero, windowOrigin: .zero)
        press.consider(screenPoint: .zero, windowOrigin: .zero)
        XCTAssertFalse(press.isDrag)
    }

    func testDeliverSkipsTheActionDuringADragAndRunsItOnAClick() {
        let press = ToolbarPress()
        var delivered: ToolType?

        press.begin(screenPoint: .zero, windowOrigin: .zero)
        press.consider(screenPoint: NSPoint(x: 40, y: 0), windowOrigin: .zero)
        press.deliver { delivered = .highlighter }
        XCTAssertNil(delivered)

        press.end()
        press.begin(screenPoint: .zero, windowOrigin: .zero)
        press.deliver { delivered = .arrow }
        XCTAssertEqual(delivered, .arrow)
    }
}
