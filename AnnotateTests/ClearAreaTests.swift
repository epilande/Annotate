import XCTest

@testable import Annotate

@MainActor
final class ClearAreaTests: XCTestCase {
    private var defaults: UserDefaults!
    private var manager: CursorHighlightManager!
    private var originalManager: CursorHighlightManager!
    /// The entrance's clock, which only tests move.
    private var now: CFTimeInterval = 100

    override func setUp() {
        super.setUp()
        TestWindows.recordOpenWindows()
        AppDelegate.shared = nil
        defaults = TestUserDefaults.create()
        originalManager = CursorHighlightManager.shared
        manager = makeManager()
        CursorHighlightManager.shared = manager
    }

    override func tearDown() {
        CursorHighlightManager.shared = originalManager
        manager = nil
        AppDelegate.shared = nil
        TestUserDefaults.removeSuite()
        assertNoLeakedWindows()
        super.tearDown()
    }

    private func makeManager(reducesMotion: Bool = false) -> CursorHighlightManager {
        let manager = CursorHighlightManager(userDefaults: defaults)
        manager.isExcludedAppActive = false
        manager.screenshotSelectionDetector = { false }
        manager.reducesMotion = { reducesMotion }
        manager.entranceClock = { [unowned self] in now }
        return manager
    }

    /// Trackpad points that change the size by `steps`.
    private func scroll(
        steps: CGFloat, modifiers: NSEvent.ModifierFlags = ClearAreaScroll.modifiers,
        phase: CGScrollPhase? = nil, momentumPhase: CGMomentumScrollPhase = .none
    ) throws -> NSEvent {
        try XCTUnwrap(TestEvents.createScrollEvent(
            deltaY: steps * ClearAreaScroll.pointsPerStep,
            modifierFlags: modifiers,
            phase: phase,
            momentumPhase: momentumPhase))
    }

    // MARK: - Input Mapping

    func testOnlyAllThreeModifiersMatch() {
        XCTAssertTrue(ClearAreaScroll.matches([.control, .option, .command]))
        XCTAssertTrue(ClearAreaScroll.matches([.control, .option, .command, .capsLock]))
        let others: [NSEvent.ModifierFlags] = [
            [], .command, .option, .control, .shift, [.control, .option], [.option, .command],
            [.control, .command], [.control, .option, .command, .shift],
        ]
        for flags in others {
            XCTAssertFalse(ClearAreaScroll.matches(flags), "\(flags)")
        }
    }

    func testWheelNotchesChangeTheSizeByOneStepEach() {
        var scroll = ClearAreaScroll()
        XCTAssertEqual(scroll.change(deltaY: 0.1, isPrecise: false), ClearAreaScroll.wheelStep)
        XCTAssertEqual(scroll.change(deltaY: -8, isPrecise: false), -ClearAreaScroll.wheelStep)
        XCTAssertEqual(scroll.change(deltaY: 0, isPrecise: false), 0)
    }

    func testTrackpadMovementAddsUpUntilTheNextGesture() {
        var scroll = ClearAreaScroll()
        XCTAssertEqual(scroll.change(deltaY: 6, isPrecise: true), 0)
        XCTAssertEqual(scroll.change(deltaY: 6, isPrecise: true), 1)
        XCTAssertEqual(scroll.change(deltaY: -25, isPrecise: true), -2)

        XCTAssertEqual(scroll.change(deltaY: 9, isPrecise: true, startsGesture: true), 0)
        let fresh = scroll.change(deltaY: 9, isPrecise: true, startsGesture: true)
        XCTAssertEqual(fresh, 0, "A new gesture starts from nothing")
    }

    // MARK: - Clamping and Persistence

    func testSizeStaysInTheSliderRange() {
        XCTAssertEqual(ClearAreaScroll.resized(50, by: 2), 52)
        XCTAssertEqual(ClearAreaScroll.resized(99, by: 5), 100)
        XCTAssertEqual(ClearAreaScroll.resized(31, by: -5), 30)
    }

    func testStoredSizeOutsideTheRangeOnlyMovesTowardIt() {
        XCTAssertEqual(ClearAreaScroll.resized(140, by: 2), 140)
        XCTAssertEqual(ClearAreaScroll.resized(140, by: -2), 100)
        XCTAssertEqual(ClearAreaScroll.resized(10, by: -2), 10)
        XCTAssertEqual(ClearAreaScroll.resized(10, by: 2), 30)
        XCTAssertEqual(ClearAreaScroll.resized(140, by: 0), 140)
    }

    func testScrollingPersistsToTheSizeSetting() throws {
        manager.backgroundDimmingEnabled = true

        XCTAssertTrue(manager.resizeClearArea(with: try scroll(steps: 5)))
        XCTAssertEqual(defaults.settings[.spotlightSize], 55)
        XCTAssertTrue(manager.resizeClearArea(with: try scroll(steps: -60)))
        XCTAssertEqual(defaults.settings[.spotlightSize], 30)
        XCTAssertTrue(manager.resizeClearArea(with: try scroll(steps: 90)))
        XCTAssertEqual(defaults.settings[.spotlightSize], 100)
        XCTAssertEqual(makeManager().spotlightSize, 100)
    }

    func testScrollDoesNothingWithBothEffectsOffOrOtherModifiers() throws {
        XCTAssertFalse(manager.resizeClearArea(with: try scroll(steps: 5)))

        manager.cursorHighlightEnabled = true
        XCTAssertFalse(manager.resizeClearArea(with: try scroll(steps: 5, modifiers: [])))
        XCTAssertFalse(manager.resizeClearArea(with: try scroll(steps: 5, modifiers: .command)))
        XCTAssertFalse(defaults.settings.hasValue(for: .spotlightSize))

        XCTAssertTrue(manager.resizeClearArea(with: try scroll(steps: 5)))
        XCTAssertEqual(manager.spotlightSize, 55)
    }

    func testOverlayScrollResizesWithoutChangingTheStrokeWidth() throws {
        let window = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: .borderless,
            backing: .buffered,
            defer: false)
        defer { window.close() }
        window.overlayView.pickerUserDefaultsOverride = defaults
        window.overlayView.currentTool = .pen
        window.overlayView.currentLineWidth = 3
        manager.backgroundDimmingEnabled = true

        window.scrollWheel(with: try scroll(steps: 5))
        XCTAssertEqual(manager.spotlightSize, 55)
        XCTAssertEqual(window.overlayView.currentLineWidth, 3)

        window.scrollWheel(with: try scroll(steps: 5, modifiers: .command))
        XCTAssertEqual(manager.spotlightSize, 55)
        XCTAssertEqual(window.overlayView.currentLineWidth, 3.25)
    }

    func testRestOfAResizeGestureNeverSizesTheTool() throws {
        let window = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: .borderless,
            backing: .buffered,
            defer: false)
        defer { window.close() }
        let view = try XCTUnwrap(window.overlayView)
        view.pickerUserDefaultsOverride = defaults
        view.currentLineWidth = 3
        manager.backgroundDimmingEnabled = true
        let keys: [SettingKey<CGFloat>] = [.lineWidth, .textFontSize, .counterFontSize]
        let saved = keys.map { defaults.settings[$0] }

        for tool in [ToolType.pen, .text, .counter] {
            view.currentTool = tool
            manager.spotlightSize = 50
            window.scrollWheel(with: try scroll(steps: 5, phase: .began))
            XCTAssertEqual(manager.spotlightSize, 55)

            // Control goes up first, before the fingers lift and while the scroll coasts.
            window.scrollWheel(with: try scroll(steps: 5, modifiers: [.option, .command], phase: .changed))
            window.scrollWheel(with: try scroll(steps: 0, modifiers: .command, phase: .ended))
            window.scrollWheel(with: try scroll(steps: 5, modifiers: .command, momentumPhase: .begin))
            window.scrollWheel(with: try scroll(steps: 5, modifiers: .command, momentumPhase: .continuous))
            window.scrollWheel(with: try scroll(steps: 5, momentumPhase: .continuous))
            window.scrollWheel(with: try scroll(steps: 0, modifiers: .command, momentumPhase: .end))

            XCTAssertEqual(manager.spotlightSize, 55, "\(tool)")
            XCTAssertEqual(view.currentLineWidth, 3, "\(tool)")
            XCTAssertEqual(keys.map { defaults.settings[$0] }, saved, "\(tool)")
        }

        // A mouse wheel has no gesture to belong to, and the next gesture is its own.
        view.currentTool = .pen
        window.scrollWheel(with: try scroll(steps: 5, modifiers: .command))
        XCTAssertEqual(view.currentLineWidth, 3.25)
        window.scrollWheel(with: try scroll(steps: 5, modifiers: .command, phase: .began))
        window.scrollWheel(with: try scroll(steps: 5, modifiers: .command, momentumPhase: .continuous))
        XCTAssertEqual(view.currentLineWidth, 3.75)
        XCTAssertEqual(manager.spotlightSize, 55)
    }

    func testScrollOverTheToolbarResizes() throws {
        let window = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: .borderless,
            backing: .buffered,
            defer: false)
        let panel = ToolbarPanel(overlay: window, model: window.toolbarModel) { _ in }
        defer {
            panel.tearDown()
            window.close()
        }
        manager.backgroundDimmingEnabled = true

        panel.scrollWheel(with: try scroll(steps: 5))
        XCTAssertEqual(manager.spotlightSize, 55)
    }

    // MARK: - Taking the Scroll From the App Below

    func testCursorWindowTakesTheMouseOnlyWhileTheModifiersAreHeld() throws {
        let display = try XCTUnwrap(NSScreen.main).frame
        manager.pointerLocation = { NSPoint(x: display.midX, y: display.midY) }
        var held: NSEvent.ModifierFlags = []
        var buttons = 0
        manager.heldModifiers = { held }
        manager.pressedMouseButtons = { buttons }
        let window = CursorHighlightWindow(
            contentRect: display, styleMask: .borderless, backing: .buffered, defer: false)
        defer {
            window.stopAnimationLoop()
            window.close()
        }
        manager.backgroundDimmingEnabled = true
        window.startAnimationLoop()

        window.advanceAnimation()
        XCTAssertTrue(window.ignoresMouseEvents)

        held = ClearAreaScroll.modifiers
        window.advanceAnimation()
        XCTAssertFalse(window.ignoresMouseEvents)
        window.scrollWheel(with: try scroll(steps: 5))
        XCTAssertEqual(manager.spotlightSize, 55)

        buttons = 1
        window.advanceAnimation()
        XCTAssertTrue(window.ignoresMouseEvents, "A drag in the app below keeps the mouse")
        buttons = 0

        window.advanceAnimation()
        XCTAssertFalse(window.ignoresMouseEvents)
        held = []
        window.advanceAnimation()
        XCTAssertTrue(window.ignoresMouseEvents)

        held = ClearAreaScroll.modifiers
        window.advanceAnimation()
        manager.backgroundDimmingEnabled = false
        window.updateVisibility()
        XCTAssertTrue(window.ignoresMouseEvents, "Turning dimming off gives the mouse back")
        XCTAssertFalse(window.isVisible)
        XCTAssertNil(window.animationDisplayLink)
    }

    /// A cursor window on the main display with dimming on, the pointer over it, and the three
    /// keys held until `releaseKeys` is called.
    private func makeScrollWindow() throws -> (window: CursorHighlightWindow, releaseKeys: () -> Void) {
        let display = try XCTUnwrap(NSScreen.main).frame
        manager.pointerLocation = { NSPoint(x: display.midX, y: display.midY) }
        manager.scrollClock = { [unowned self] in now }
        manager.pressedMouseButtons = { 0 }
        var held = ClearAreaScroll.modifiers
        manager.heldModifiers = { held }
        let window = CursorHighlightWindow(
            contentRect: display, styleMask: .borderless, backing: .buffered, defer: false)
        manager.backgroundDimmingEnabled = true
        window.startAnimationLoop()
        window.advanceAnimation()
        XCTAssertFalse(window.ignoresMouseEvents)
        return (window, { held = [.option, .command] })
    }

    func testCursorWindowKeepsTheMouseUntilAResizeStopsCoasting() throws {
        let (window, releaseKeys) = try makeScrollWindow()
        defer {
            window.stopAnimationLoop()
            window.close()
        }
        let rest: NSEvent.ModifierFlags = [.option, .command]
        window.scrollWheel(with: try scroll(steps: 5, phase: .began))
        window.scrollWheel(with: try scroll(steps: 0, phase: .ended))
        window.scrollWheel(with: try scroll(steps: 5, momentumPhase: .begin))

        releaseKeys()
        for _ in 0..<5 {
            now += CursorHighlightManager.coastingResizeGap / 2
            window.advanceAnimation()
            XCTAssertFalse(window.ignoresMouseEvents, "The app below would get the momentum")
            window.scrollWheel(with: try scroll(steps: 5, modifiers: rest, momentumPhase: .continuous))
        }
        XCTAssertEqual(manager.spotlightSize, 55)

        window.scrollWheel(with: try scroll(steps: 0, modifiers: rest, momentumPhase: .end))
        XCTAssertTrue(window.ignoresMouseEvents, "The next scroll goes to the app below")
        window.advanceAnimation()
        XCTAssertTrue(window.ignoresMouseEvents)
    }

    func testCursorWindowGivesTheMouseBackWhenAResizeGoesQuiet() throws {
        let (window, releaseKeys) = try makeScrollWindow()
        defer {
            window.stopAnimationLoop()
            window.close()
        }
        window.scrollWheel(with: try scroll(steps: 5, phase: .began))
        releaseKeys()
        now += CursorHighlightManager.restingResizeGap * 0.9
        window.advanceAnimation()
        XCTAssertFalse(window.ignoresMouseEvents, "Fingers can rest for a moment")
        window.scrollWheel(with: try scroll(steps: 0, modifiers: .command, phase: .ended))
        XCTAssertFalse(window.ignoresMouseEvents, "Momentum may still start")
        now += CursorHighlightManager.coastingResizeGap
        window.advanceAnimation()
        XCTAssertTrue(window.ignoresMouseEvents, "No momentum came")
    }

    func testCursorWindowGivesTheMouseBackToAnotherScrollOrAPress() throws {
        let (window, releaseKeys) = try makeScrollWindow()
        defer {
            window.stopAnimationLoop()
            window.close()
        }
        releaseKeys()
        window.scrollWheel(with: try scroll(steps: 5, phase: .began))
        XCTAssertFalse(window.ignoresMouseEvents)
        window.scrollWheel(with: try scroll(steps: 5, modifiers: [], phase: .began))
        XCTAssertTrue(window.ignoresMouseEvents, "A new gesture is its own")

        window.scrollWheel(with: try scroll(steps: 5, phase: .began))
        XCTAssertFalse(window.ignoresMouseEvents)
        window.scrollWheel(with: try scroll(steps: 5, modifiers: []))
        XCTAssertTrue(window.ignoresMouseEvents, "A mouse wheel belongs to no gesture")

        window.scrollWheel(with: try scroll(steps: 5, phase: .began))
        XCTAssertFalse(window.ignoresMouseEvents)
        manager.pressedMouseButtons = { 1 }
        window.advanceAnimation()
        XCTAssertTrue(window.ignoresMouseEvents)
    }

    func testAScrollNeverTakesTheMouseOnceTheLoopHasStopped() throws {
        let (window, _) = try makeScrollWindow()
        defer { window.close() }
        window.scrollWheel(with: try scroll(steps: 5, phase: .began))
        XCTAssertFalse(window.ignoresMouseEvents)

        // The pointer went to another display, but the scroll still arrives here.
        window.stopAnimationLoop()
        window.scrollWheel(with: try scroll(steps: 5, phase: .changed))
        XCTAssertTrue(window.ignoresMouseEvents)
    }

    // MARK: - Entrance

    func testEntranceNarrowsToExactlyTheSetSize() {
        var entrance = ClearAreaEntrance(isOn: false)
        entrance.update(isOn: true, animates: true, at: 10)

        XCTAssertEqual(entrance.scale(at: 10), ClearAreaEntrance.startScale)
        let early = entrance.scale(at: 10.05)
        let late = entrance.scale(at: 10.2)
        XCTAssertLessThan(early, ClearAreaEntrance.startScale)
        XCTAssertLessThan(late, early)
        XCTAssertGreaterThan(late, 1)
        XCTAssertEqual(entrance.scale(at: 10 + ClearAreaEntrance.duration), 1)

        entrance.update(isOn: true, animates: true, at: 20)
        XCTAssertEqual(entrance.scale(at: 20), 1, "Staying on doesn't replay it")
        entrance.update(isOn: false, animates: true, at: 21)
        entrance.update(isOn: true, animates: true, at: 22)
        XCTAssertEqual(entrance.scale(at: 22), ClearAreaEntrance.startScale)
    }

    func testEachEffectNarrowsWhenItTurnsOn() {
        manager.backgroundDimmingEnabled = true
        XCTAssertGreaterThan(manager.dimmingScale, 1)
        XCTAssertEqual(manager.spotlightScale, 1)

        now += ClearAreaEntrance.duration
        manager.cursorHighlightEnabled = true
        XCTAssertGreaterThan(manager.spotlightScale, 1)
        XCTAssertEqual(manager.dimmingScale, 1, "Dimming was already on")
    }

    func testReduceMotionSkipsTheEntrance() {
        manager.reducesMotion = { true }
        manager.backgroundDimmingEnabled = true
        manager.cursorHighlightEnabled = true
        XCTAssertEqual(manager.dimmingScale, 1)
        XCTAssertEqual(manager.spotlightScale, 1)
    }

    func testEffectsLeftOnLastTimeDoNotNarrowOnLaunch() {
        manager.backgroundDimmingEnabled = true
        manager.cursorHighlightEnabled = true

        let relaunched = makeManager()
        relaunched.overlayVisibilityChanged()
        XCTAssertEqual(relaunched.dimmingScale, 1)
        XCTAssertEqual(relaunched.spotlightScale, 1)
    }

    func testEntranceDoesNotReplayAfterAnExcludedAppOrMovement() {
        manager.backgroundDimmingEnabled = true
        now += ClearAreaEntrance.duration

        manager.isExcludedAppActive = true
        manager.isExcludedAppActive = false
        manager.cursorPosition = NSPoint(x: 5, y: 5)
        manager.mouseEventReceived()
        manager.spotlightSize = 60
        XCTAssertTrue(manager.shouldShowDimming)
        XCTAssertEqual(manager.dimmingScale, 1)
    }

    // MARK: - Entrance With Only Show While Annotating

    /// Launches the app with dimming and the spotlight on, shown only while annotating.
    private func launchAnnotatingOnly(alwaysOn: Bool) throws -> AppDelegate {
        defaults.settings[.alwaysOnMode] = alwaysOn
        defaults.settings[.backgroundDimmingEnabled] = true
        defaults.settings[.cursorHighlightEnabled] = true
        defaults.settings[.spotlightRequiresOverlay] = true
        manager = makeManager()
        CursorHighlightManager.shared = manager
        BoardManager.shared = BoardManager(userDefaults: defaults)
        ShortcutManager.shared = ShortcutManager(userDefaults: defaults)

        let appDelegate = AppDelegate(userDefaults: defaults)
        appDelegate.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification))
        let screen = try XCTUnwrap(NSScreen.screens.first)
        appDelegate.pointerLocationOverride = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
        let deadline = Date().addingTimeInterval(10)
        while !appDelegate.isReadyForActions && Date() < deadline { wait(for: 0.01) }
        XCTAssertTrue(appDelegate.isReadyForActions)
        XCTAssertEqual(appDelegate.alwaysOnMode, alwaysOn)
        return appDelegate
    }

    private func tearDown(_ appDelegate: AppDelegate) {
        appDelegate.overlayWindows.values.forEach { $0.stopFadeLoop() }
        appDelegate.tearDownAfterLaunch()
    }

    private func assertSetSize(_ message: String, line: UInt = #line) {
        XCTAssertTrue(manager.shouldShowDimming, message, line: line)
        XCTAssertEqual(manager.dimmingScale, 1, message, line: line)
        XCTAssertEqual(manager.spotlightScale, 1, message, line: line)
    }

    private func assertNarrowing(_ message: String, line: UInt = #line) {
        XCTAssertEqual(manager.dimmingScale, ClearAreaEntrance.startScale, message, line: line)
        XCTAssertEqual(manager.spotlightScale, ClearAreaEntrance.startScale, message, line: line)
    }

    func testAlwaysOnDoesNotNarrowAtLaunchOrWhenSwitchingToDrawing() throws {
        let appDelegate = try launchAnnotatingOnly(alwaysOn: true)
        defer { tearDown(appDelegate) }
        assertSetSize("Launch")

        appDelegate.toggleOverlay()
        XCTAssertTrue(appDelegate.isInteractiveOverlayOpen)
        assertSetSize("Always-On to drawing with the overlay shortcut")

        appDelegate.toggleAlwaysOnMode()
        assertSetSize("Drawing to Always-On")

        appDelegate.switchTool(to: .pen)
        XCTAssertTrue(appDelegate.isInteractiveOverlayOpen)
        assertSetSize("Always-On to drawing by picking a tool")

        appDelegate.toggleOverlay()
        XCTAssertFalse(manager.shouldShowDimming)
        appDelegate.toggleOverlay()
        assertNarrowing("Hidden to drawing")
    }

    func testEnteringAlwaysOnFromHiddenNarrows() throws {
        let appDelegate = try launchAnnotatingOnly(alwaysOn: false)
        defer { tearDown(appDelegate) }
        XCTAssertFalse(manager.shouldShowDimming)

        appDelegate.toggleAlwaysOnMode()
        assertNarrowing("Hidden to Always-On")

        now += ClearAreaEntrance.duration
        appDelegate.toggleAlwaysOnMode()
        XCTAssertFalse(manager.shouldShowDimming)
        appDelegate.toggleAlwaysOnMode()
        assertNarrowing("Hidden and shown again")
    }

    func testDimmingLeftOnStartsAroundThePointerAtLaunch() throws {
        defaults.settings[.backgroundDimmingEnabled] = true
        manager = makeManager()
        CursorHighlightManager.shared = manager
        let screen = try XCTUnwrap(NSScreen.main)
        let pointer = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
        manager.pointerLocation = { pointer }
        let appDelegate = AppDelegate(userDefaults: defaults)

        appDelegate.setupCursorHighlightWindows()
        defer {
            appDelegate.cursorHighlightWindows.values.forEach {
                $0.stopAnimationLoop()
                $0.close()
            }
        }

        // Before any animation frame, as the window first shows.
        let window = try XCTUnwrap(appDelegate.cursorHighlightWindows[screen])
        let dimming = try XCTUnwrap(window.highlightView.layer?.sublayers?.first { $0.name == "dimming" })
        XCTAssertTrue(window.isVisible)
        XCTAssertGreaterThan(dimming.opacity, 0)
        XCTAssertEqual(dimming.position, window.convertPoint(fromScreen: pointer))
    }

    func testFramesStopDrawingOnceTheEntranceEnds() throws {
        let display = try XCTUnwrap(NSScreen.main).frame
        manager.pointerLocation = { NSPoint(x: display.midX, y: display.midY) }
        manager.heldModifiers = { [] }
        let window = CursorHighlightWindow(
            contentRect: display, styleMask: .borderless, backing: .buffered, defer: false)
        defer {
            window.stopAnimationLoop()
            window.close()
        }
        let dimming = try XCTUnwrap(
            window.highlightView.layer?.sublayers?.first { $0.name == "dimming" } as? CAShapeLayer)
        // Just outside the clear area at its set size.
        let outside = CGPoint(x: manager.spotlightSize * 7.5 / 2 + 5, y: 0)

        manager.backgroundDimmingEnabled = true
        window.advanceAnimation()
        XCTAssertFalse(try XCTUnwrap(dimming.path).contains(outside, using: .evenOdd), "Starts larger")

        now += ClearAreaEntrance.duration
        window.advanceAnimation()
        XCTAssertTrue(try XCTUnwrap(dimming.path).contains(outside, using: .evenOdd))

        let drawn = window.drawnFrameCount
        for _ in 0..<5 { window.advanceAnimation() }
        XCTAssertEqual(window.drawnFrameCount, drawn)
    }
}
