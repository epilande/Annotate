import XCTest

@testable import Annotate

/// Always-On overlays are read-only: entering the mode gives the keyboard back to the app the user
/// was in, and no key edits the annotations until the overlay is interactive again.
@MainActor
final class AlwaysOnFocusTests: XCTestCase {
    private var appDelegate: AppDelegate!
    private var testDefaults: UserDefaults!
    private var overlay: AlwaysOnRecordingOverlayWindow!
    /// Apps `appDelegate.linkFocusHandoff` gave focus back to.
    private var activated: [NSRunningApplication] = []
    private var isAnnotateActive = false

    override func setUp() {
        super.setUp()
        TestWindows.recordOpenWindows()
        testDefaults = TestUserDefaults.create()
        BoardManager.shared = BoardManager(userDefaults: testDefaults)
        ShortcutManager.shared = ShortcutManager(userDefaults: testDefaults)

        appDelegate = AppDelegate(userDefaults: testDefaults)
        appDelegate.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification))
        waitForLaunch()
        activated = []
        isAnnotateActive = false
        appDelegate.linkFocusHandoff = makeHandoff()

        let screen = NSScreen.screens[0]
        appDelegate.pointerLocationOverride = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
        appDelegate.overlayWindows[screen]?.close()
        overlay = AlwaysOnRecordingOverlayWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false)
        appDelegate.overlayWindows[screen] = overlay
        // Delete removes what the current tool draws.
        appDelegate.overlayWindows.values.forEach { $0.overlayView.currentTool = .arrow }
    }

    override func tearDown() {
        SettingsWindowManager.shared.settingsWindow?.close()
        appDelegate.overlayWindows.values.forEach { $0.stopFadeLoop() }
        appDelegate.tearDownAfterLaunch()
        appDelegate = nil
        overlay = nil
        assertNoLeakedWindows()
        TestUserDefaults.removeSuite()
        testDefaults = nil
        super.tearDown()
    }

    private func makeHandoff() -> LinkFocusHandoff {
        let handoff = LinkFocusHandoff(
            workspaceCenter: NotificationCenter(),
            appCenter: NotificationCenter(),
            ownProcessIdentifier: -1,
            isActive: { [unowned self] in isAnnotateActive },
            activate: { [unowned self] in activated.append($0) })
        handoff.noteLaunch(previousApp: .current)
        return handoff
    }

    /// Launch finishes on a later run-loop pass, after it restores Always-On.
    private func waitForLaunch() {
        let deadline = Date().addingTimeInterval(10)
        while !appDelegate.isReadyForActions && Date() < deadline { wait(for: 0.01) }
        XCTAssertTrue(appDelegate.isReadyForActions)
    }

    /// Opens the interactive overlay as its shortcut does, holding the keyboard. XCTest can't make
    /// an overlay key, so this one says it is until it is ordered out.
    private func openOverlayWithTheKeyboard() {
        appDelegate.toggleOverlay()
        overlay.reportsKey = true
    }

    /// Runs `edit` as an undo step of its own. AppKit groups by event, and inside Annotate.app
    /// running the run loop doesn't end the test's event.
    private func undoStep(_ edit: () -> Void) {
        overlay.undoManager?.groupsByEvent = false
        overlay.undoManager?.beginUndoGrouping()
        edit()
        overlay.undoManager?.endUndoGrouping()
        overlay.undoManager?.groupsByEvent = true
    }

    private func addArrow() {
        undoStep {
            let arrow = TestFactory.createArrow()
            overlay.overlayView.arrows.append(arrow)
            overlay.overlayView.registerUndo(action: .addArrow(arrow))
        }
    }

    private func key(_ characters: String, _ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(TestEvents.createKeyEvent(
            type: .keyDown,
            keyCode: keyCode,
            modifierFlags: modifiers,
            characters: characters,
            windowNumber: overlay.windowNumber))
    }

    private var arrowCount: Int { overlay.overlayView.arrows.count }

    // MARK: - Keyboard focus

    func testShiftEscapeGivesUpTheKeyboardAndKeepsTheOverlayUp() throws {
        openOverlayWithTheKeyboard()
        XCTAssertTrue(overlay.canBecomeKey)

        overlay.sendEvent(try key("\u{1B}", 53, .shift))

        XCTAssertTrue(appDelegate.alwaysOnMode)
        XCTAssertEqual(
            overlay.overlaysThatCouldTakeTheKeyboard,
            0,
            "The key overlay is ordered out, once no other display's overlay could become key instead")
        XCTAssertFalse(overlay.isKeyWindow)
        XCTAssertTrue(overlay.isVisible)
        XCTAssertFalse(overlay.canBecomeKey)
        XCTAssertTrue(activated.isEmpty, "The user's app was active all along")
    }

    func testEnteringAlwaysOnClearsTheSelection() throws {
        openOverlayWithTheKeyboard()
        addArrow()
        let view = try XCTUnwrap(overlay.overlayView)
        view.textAnnotations = [TestFactory.createTextAnnotation(text: "Label", position: NSPoint(x: 300, y: 300))]
        for object in [SelectedObject.arrow(index: 0), .text(index: 0)] {
            view.currentTool = .select
            view.selectedObjects = [object]
            overlay.keyDown(with: try key("\u{1b}", 53, .shift))
            XCTAssertTrue(appDelegate.alwaysOnMode)
            XCTAssertTrue(view.selectedObjects.isEmpty)
            XCTAssertEqual(view.handleSpots(), [])
            appDelegate.toggleAlwaysOnMode()
            XCTAssertTrue(view.selectedObjects.isEmpty, "Leaving Always-On brings no selection back")
        }
        XCTAssertEqual(view.arrows.count, 1)
        XCTAssertEqual(view.textAnnotations.count, 1)
    }

    func testEnteringAlwaysOnMidMoveKeepsTheMoveUndoable() throws {
        openOverlayWithTheKeyboard()
        let view = try XCTUnwrap(overlay.overlayView)
        view.rectangles = [TestFactory.createRectangle(start: NSPoint(x: 200, y: 200), end: NSPoint(x: 400, y: 300))]
        let before = view.rectangles[0].bounds
        view.currentTool = .select
        overlay.mouseDown(with: try XCTUnwrap(
            TestEvents.createMouseEvent(type: .leftMouseDown, location: NSPoint(x: 200, y: 250))))
        overlay.mouseDragged(with: try XCTUnwrap(
            TestEvents.createMouseEvent(type: .leftMouseDragged, location: NSPoint(x: 230, y: 250))))
        undoStep { appDelegate.toggleAlwaysOnMode() }
        XCTAssertEqual(view.rectangles[0].bounds, before.offsetBy(dx: 30, dy: 0))
        view.undo()
        XCTAssertEqual(view.rectangles[0].bounds, before)
    }

    func testEnteringAlwaysOnMidMarqueeDropsIt() throws {
        openOverlayWithTheKeyboard()
        let view = try XCTUnwrap(overlay.overlayView)
        view.currentTool = .select
        overlay.mouseDown(with: try XCTUnwrap(
            TestEvents.createMouseEvent(type: .leftMouseDown, location: NSPoint(x: 200, y: 250))))
        XCTAssertTrue(view.isDrawingSelectionRect)
        appDelegate.toggleAlwaysOnMode()
        XCTAssertFalse(view.isDrawingSelectionRect)
        XCTAssertNil(view.selectionRectStart)
    }

    func testEnteringAlwaysOnMidDrawDropsThePreview() throws {
        let view = try XCTUnwrap(overlay.overlayView)
        view.redactionSampler = StubRedactionSampler()
        let entries: [(name: String, run: () throws -> Void)] = [
            ("Shift+Esc", { self.overlay.sendEvent(try self.key("\u{1B}", 53, .shift)) }),
            ("The hotkey or menu", { self.appDelegate.toggleAlwaysOnMode() }),
        ]
        let tools: [ToolType] = [
            .pen, .highlighter, .arrow, .line, .rectangle, .filledRectangle, .redact, .circle, .filledCircle,
        ]
        for (name, enter) in entries {
            for tool in tools {
                let message = "\(name), \(tool)"
                openOverlayWithTheKeyboard()
                view.currentTool = tool
                overlay.mouseDown(with: try XCTUnwrap(
                    TestEvents.createMouseEvent(type: .leftMouseDown, location: NSPoint(x: 200, y: 200))))
                overlay.mouseDragged(with: try XCTUnwrap(
                    TestEvents.createMouseEvent(type: .leftMouseDragged, location: NSPoint(x: 300, y: 280))))
                XCTAssertTrue(hasPreview(view), message)

                try enter()

                XCTAssertTrue(appDelegate.alwaysOnMode, message)
                XCTAssertFalse(hasPreview(view), message)
                XCTAssertFalse(view.isRedactionDragActive, message)

                // The rest of the drag draws nothing either.
                overlay.mouseDragged(with: try XCTUnwrap(
                    TestEvents.createMouseEvent(type: .leftMouseDragged, location: NSPoint(x: 350, y: 300))))
                overlay.mouseUp(with: try XCTUnwrap(
                    TestEvents.createMouseEvent(type: .leftMouseUp, location: NSPoint(x: 350, y: 300))))
                XCTAssertFalse(hasPreview(view), message)
                XCTAssertTrue(view.paths.isEmpty && view.highlightPaths.isEmpty, message)
                XCTAssertTrue(view.arrows.isEmpty && view.lines.isEmpty, message)
                XCTAssertTrue(view.rectangles.isEmpty && view.circles.isEmpty, message)
                XCTAssertNotEqual(overlay.undoManager?.canUndo, true, message)
                appDelegate.toggleAlwaysOnMode()
            }
        }
    }

    private func hasPreview(_ view: OverlayView) -> Bool {
        view.currentPath != nil || view.currentHighlight != nil || view.currentArrow != nil
            || view.currentLine != nil || view.currentRectangle != nil || view.currentCircle != nil
    }

    func testEnteringAlwaysOnMidMoveOfARedactionEndsItsPreview() throws {
        openOverlayWithTheKeyboard()
        let view = try XCTUnwrap(overlay.overlayView)
        view.redactionSampler = StubRedactionSampler()
        var redaction = TestFactory.createRectangle(start: NSPoint(x: 200, y: 200), end: NSPoint(x: 400, y: 300))
        redaction.style = .pixelate
        view.rectangles = [redaction]
        view.currentTool = .select
        overlay.mouseDown(with: try XCTUnwrap(
            TestEvents.createMouseEvent(type: .leftMouseDown, location: NSPoint(x: 300, y: 250))))
        overlay.mouseDragged(with: try XCTUnwrap(
            TestEvents.createMouseEvent(type: .leftMouseDragged, location: NSPoint(x: 330, y: 250))))
        XCTAssertTrue(view.isRedactionDragActive)
        undoStep { appDelegate.toggleAlwaysOnMode() }
        XCTAssertFalse(view.isRedactionDragActive)
    }

    /// Shift+Esc hands the keyboard over with Shift still down, so the overlay never sees its
    /// release. The next drag has to notice Shift anyway.
    func testShiftConstrainsTheFirstDragAfterShiftEscape() throws {
        func shiftDown() throws -> NSEvent {
            try XCTUnwrap(TestEvents.createKeyEvent(type: .flagsChanged, keyCode: 56, modifierFlags: .shift))
        }
        openOverlayWithTheKeyboard()
        overlay.flagsChanged(with: try shiftDown())
        overlay.sendEvent(try key("\u{1B}", 53, .shift))
        appDelegate.toggleOverlay()
        overlay.overlayView.currentTool = .line

        overlay.mouseDown(
            with: try XCTUnwrap(TestEvents.createMouseEvent(type: .leftMouseDown, location: NSPoint(x: 100, y: 100))))
        overlay.flagsChanged(with: try shiftDown())
        overlay.mouseDragged(
            with: try XCTUnwrap(
                TestEvents.createMouseEvent(
                    type: .leftMouseDragged, location: NSPoint(x: 200, y: 110), modifierFlags: .shift)))

        XCTAssertEqual(try XCTUnwrap(overlay.overlayView.currentLine).endPoint.y, 100, accuracy: 0.01)
    }

    func testEnteringAlwaysOnWithoutTheKeyboardNeverOrdersTheOverlayOut() {
        appDelegate.toggleAlwaysOnMode()

        XCTAssertNil(overlay.overlaysThatCouldTakeTheKeyboard)
        XCTAssertTrue(overlay.isVisible)
        XCTAssertTrue(activated.isEmpty, "The user's app was active all along")
    }

    /// A link or the Dock icon activates Annotate, so giving up the key window isn't enough.
    func testEnteringAlwaysOnWhileAnnotateIsActiveHandsFocusBack() {
        isAnnotateActive = true
        openOverlayWithTheKeyboard()

        appDelegate.toggleAlwaysOnMode()

        XCTAssertEqual(activated, [NSRunningApplication.current])
    }

    /// Annotate can be active with no overlay open: from the Dock icon, or a Control+Option
    /// click on the status item.
    func testEnteringAlwaysOnFromTheMenuWithTheOverlayClosedHandsFocusBack() throws {
        isAnnotateActive = true
        XCTAssertFalse(overlay.isVisible)
        let row = try menuItem(#selector(AppDelegate.toggleAlwaysOnMode))

        appDelegate.perform(try XCTUnwrap(row.action))

        XCTAssertTrue(appDelegate.alwaysOnMode)
        XCTAssertTrue(overlay.isVisible)
        XCTAssertEqual(activated, [NSRunningApplication.current])
    }

    /// A link that launches Annotate opens the overlay right after launch restores Always-On, so
    /// handing focus back in between would take the keyboard from it.
    func testRestoringAlwaysOnAtLaunchHandsNothingBack() throws {
        appDelegate.tearDownAfterLaunch()
        testDefaults.settings[.alwaysOnMode] = true
        isAnnotateActive = true
        appDelegate = AppDelegate(userDefaults: testDefaults)
        appDelegate.linkFocusHandoff = makeHandoff()
        appDelegate.pendingCommandURLs = [try XCTUnwrap(URL(string: "\(AnnotateCommand.urlScheme)://show"))]

        appDelegate.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification))
        waitForLaunch()

        XCTAssertTrue(appDelegate.isInteractiveOverlayOpen)
        XCTAssertTrue(activated.isEmpty)
    }

    func testLeavingAlwaysOnHandsNothingBack() {
        appDelegate.toggleAlwaysOnMode()
        isAnnotateActive = true

        appDelegate.toggleAlwaysOnMode()

        XCTAssertFalse(appDelegate.alwaysOnMode)
        XCTAssertTrue(activated.isEmpty)
    }

    func testEnteringAlwaysOnLeavesFocusWithAnOpenSettingsWindow() {
        SettingsWindowManager.shared.show()
        isAnnotateActive = true
        openOverlayWithTheKeyboard()

        appDelegate.toggleAlwaysOnMode()

        XCTAssertFalse(overlay.isKeyWindow)
        XCTAssertTrue(activated.isEmpty)

        appDelegate.toggleAlwaysOnMode()
        XCTAssertFalse(overlay.isVisible)
        appDelegate.toggleAlwaysOnMode()
        XCTAssertTrue(activated.isEmpty, "Also with the overlay closed")
    }

    /// Dropping the sample would show a solid fill until the display is captured again.
    func testEnteringAlwaysOnKeepsRedactionSamples() throws {
        openOverlayWithTheKeyboard()
        overlay.overlayView.redactionSampler = StubRedactionSampler()
        var redaction = Rectangle(
            startPoint: .zero, endPoint: NSPoint(x: 80, y: 60), color: .red, lineWidth: 3, style: .pixelate)
        redaction.sample = RedactionSample(
            image: CaptureTestImages.solid(width: 8, height: 6, RGBA(r: 0, g: 0, b: 255, a: 255)),
            bounds: redaction.bounds,
            key: RedactionSampleKey(redaction))
        overlay.overlayView.rectangles = [redaction]

        appDelegate.toggleAlwaysOnMode()

        XCTAssertFalse(overlay.isKeyWindow)
        XCTAssertNotNil(overlay.overlayView.rectangles.first?.sample)
    }

    // MARK: - Keys on a read-only overlay

    func testNoKeyActsOnAReadOnlyOverlay() throws {
        openOverlayWithTheKeyboard()
        addArrow()
        addArrow()
        overlay.overlayView.undo()
        XCTAssertEqual(arrowCount, 1, "One arrow to undo and one to redo")
        appDelegate.toggleAlwaysOnMode()
        let tool = overlay.overlayView.currentTool

        let keys: [(name: String, event: NSEvent)] = [
            ("Delete", try key("\u{7F}", 51)),
            ("Forward Delete", try key("\u{F728}", 117)),
            ("Command+Z", try key("z", 6, .command)),
            ("Shift+Command+Z", try key("Z", 6, [.command, .shift])),
            ("Escape", try key("\u{1B}", 53)),
            ("Shift+Escape", try key("\u{1B}", 53, .shift)),
            ("Command+A", try key("a", 0, .command)),
            ("Command+W", try key("w", 13, .command)),
        ]
        for (name, event) in keys {
            XCTAssertFalse(overlay.performKeyEquivalent(with: event), name)
            overlay.keyDown(with: event)
            overlay.sendEvent(event)

            XCTAssertEqual(arrowCount, 1, name)
            XCTAssertTrue(overlay.overlayView.selectedObjects.isEmpty, name)
            XCTAssertEqual(overlay.overlayView.currentTool, tool, name)
            XCTAssertTrue(appDelegate.alwaysOnMode, name)
            XCTAssertTrue(overlay.isVisible, name)
        }
    }

    // MARK: - Leaving Always-On

    func testTheOverlayTakesTheKeyboardAgainOnceInteractive() throws {
        // The overlay shortcut and Show Overlay, a tool from the menu, and Always-On off then on.
        let waysBack: [(name: String, leave: () -> Void)] = [
            ("overlay shortcut", { self.appDelegate.toggleOverlay() }),
            ("tool", { self.appDelegate.enableArrowMode(NSMenuItem()) }),
            ("Always-On shortcut", {
                self.appDelegate.toggleAlwaysOnMode()
                XCTAssertFalse(self.overlay.isVisible)
                self.appDelegate.toggleOverlay()
            }),
        ]
        for (name, leave) in waysBack {
            appDelegate.toggleAlwaysOnMode()
            XCTAssertFalse(overlay.canBecomeKey, name)
            overlay.couldBecomeKeyWhenAsked = nil

            leave()

            XCTAssertFalse(appDelegate.alwaysOnMode, name)
            XCTAssertTrue(overlay.isVisible, name)
            XCTAssertEqual(overlay.couldBecomeKeyWhenAsked, true, name)
            addArrow()
            overlay.keyDown(with: try key("\u{7F}", 51))
            XCTAssertEqual(arrowCount, 0, "Delete works again: \(name)")
        }
    }

    func testCaptureAreaFromAlwaysOnGetsTheKeyboardForItsPicker() throws {
        appDelegate.captureService = CaptureService(source: StubDisplayCapturing(snapshotImage: nil), sinks: [])
        appDelegate.toggleAlwaysOnMode()
        overlay.couldBecomeKeyWhenAsked = nil

        appDelegate.captureArea()

        XCTAssertTrue(overlay.isRegionPickerOpen)
        XCTAssertEqual(overlay.couldBecomeKeyWhenAsked, true)
        overlay.sendEvent(try key("\u{1B}", 53))
        XCTAssertFalse(overlay.isRegionPickerOpen, "Escape reaches the picker")
    }

    // MARK: - Status menu

    private func menuItem(_ action: Selector) throws -> NSMenuItem {
        try XCTUnwrap(appDelegate.statusItem.menu?.items.first { $0.action == action })
    }

    func testFadeModeAndClearAllRowsWorkInAlwaysOn() throws {
        appDelegate.toggleAlwaysOnMode()
        addArrow()
        let fadeItem = try menuItem(#selector(AppDelegate.toggleFadeMode(_:)))
        let clearItem = try menuItem(#selector(AppDelegate.clearAllAnnotations))
        XCTAssertTrue(appDelegate.validateMenuItem(fadeItem))
        XCTAssertTrue(appDelegate.validateMenuItem(clearItem))

        let fadeMode = testDefaults.settings[.fadeMode]
        appDelegate.toggleFadeMode(fadeItem)
        XCTAssertEqual(testDefaults.settings[.fadeMode], !fadeMode)
        undoStep { appDelegate.clearAllAnnotations() }
        XCTAssertEqual(arrowCount, 0)

        XCTAssertTrue(appDelegate.validateMenuItem(try menuItem(#selector(AppDelegate.undo))))
        appDelegate.undo()
        XCTAssertEqual(arrowCount, 1, "The menu's Undo brings back what its Clear All took")
        XCTAssertTrue(appDelegate.validateMenuItem(try menuItem(#selector(AppDelegate.redo))))
        appDelegate.redo()
        XCTAssertEqual(arrowCount, 0)
    }

    /// Always-On overlays are ordered out while Settings asks for Screen Recording.
    func testClearAllLeavesAHiddenAlwaysOnOverlayAlone() {
        appDelegate.toggleAlwaysOnMode()
        addArrow()
        overlay.orderOut(nil)

        appDelegate.clearAllAnnotations()

        XCTAssertEqual(arrowCount, 1)
    }

    /// Status menu key equivalents are app-wide, so in Settings these keys would otherwise edit
    /// the Always-On drawings behind it.
    func testMenuKeyEquivalentsNeverEditAnAlwaysOnOverlay() throws {
        let menu = try XCTUnwrap(appDelegate.statusItem.menu)
        // AppDelegate isn't NSApp's delegate under test, so the items need it as their target.
        for item in menu.items where item.action != nil && item.target == nil {
            item.target = appDelegate
        }
        appDelegate.toggleAlwaysOnMode()
        addArrow()
        addArrow()
        overlay.overlayView.undo()
        let fadeMode = testDefaults.settings[.fadeMode]

        let space = try key(" ", 49)
        // The character the Clear All item is bound to (see `menuKeyEquivalent`).
        let commandDelete = try key("\u{8}", 51, .command)
        let undo = try key("z", 6, .command)
        let redo = try key("Z", 6, [.command, .shift])
        for event in [space, commandDelete, undo, redo] {
            _ = menu.performKeyEquivalent(with: event)
            XCTAssertEqual(testDefaults.settings[.fadeMode], fadeMode, "\(event)")
            XCTAssertEqual(arrowCount, 1, "\(event)")
        }

        // With the interactive overlay key, the same events do reach their items.
        openOverlayWithTheKeyboard()
        _ = menu.performKeyEquivalent(with: undo)
        XCTAssertEqual(arrowCount, 0)
        _ = menu.performKeyEquivalent(with: redo)
        XCTAssertEqual(arrowCount, 1)
        _ = menu.performKeyEquivalent(with: space)
        XCTAssertEqual(testDefaults.settings[.fadeMode], !fadeMode)
        _ = menu.performKeyEquivalent(with: commandDelete)
        XCTAssertEqual(arrowCount, 0)
    }

    func testPickersStayClosedInAlwaysOn() throws {
        appDelegate.toggleAlwaysOnMode()
        XCTAssertFalse(appDelegate.validateMenuItem(try menuItem(#selector(AppDelegate.showColorPicker(_:)))))
        XCTAssertFalse(appDelegate.validateMenuItem(try menuItem(#selector(AppDelegate.showLineWidthPicker(_:)))))

        appDelegate.showColorPicker(nil)
        overlay.beginQuickPicker(.width)

        XCTAssertFalse(overlay.isQuickPickerOpen, "A read-only overlay couldn't pick from it or close it")
    }
}

/// An overlay that says it is key when told to, until it is ordered out, and records how it gave
/// up the keyboard and whether it could take it when asked to.
private final class AlwaysOnRecordingOverlayWindow: OverlayWindow {
    var reportsKey = false
    override var isKeyWindow: Bool { reportsKey }

    /// How many overlays could become key when this one gave up the keyboard. Nil until then.
    private(set) var overlaysThatCouldTakeTheKeyboard: Int?
    /// Nil until something asks this overlay to become key.
    var couldBecomeKeyWhenAsked: Bool?

    override func releaseKeyboard() {
        overlaysThatCouldTakeTheKeyboard =
            AppDelegate.shared?.overlayWindows.values.filter(\.canBecomeKey).count
        reportsKey = false
        super.releaseKeyboard()
    }

    override func orderOut(_ sender: Any?) {
        reportsKey = false
        super.orderOut(sender)
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        couldBecomeKeyWhenAsked = canBecomeKey
        super.makeKeyAndOrderFront(sender)
    }
}
