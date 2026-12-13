import XCTest

@testable import Annotate

@MainActor
final class CursorHighlightWindowTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestWindows.recordOpenWindows()
    }

    override func tearDown() {
        assertNoLeakedWindows()
        super.tearDown()
    }

    func testAnimationLoopOwnsWindowDisplayLinkOnlyWhileRunning() {
        let window = CursorHighlightWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )

        window.startAnimationLoop()
        let displayLink = window.animationDisplayLink

        XCTAssertNotNil(displayLink)

        window.startAnimationLoop()
        XCTAssertTrue(window.animationDisplayLink === displayLink)

        window.stopAnimationLoop()
        XCTAssertNil(window.animationDisplayLink)
        window.close()
    }

    /// Swaps in a manager on test defaults and makes a window that draws from it: the view
    /// keeps the manager it was made with.
    private func makeWindow() -> (CursorHighlightManager, CursorHighlightWindow) {
        let manager = makeManager()
        return (manager, addWindow(frame: NSRect(x: 0, y: 0, width: 800, height: 600)))
    }

    private func makeManager() -> CursorHighlightManager {
        let defaults = TestUserDefaults.create()
        let originalShared = CursorHighlightManager.shared
        let originalAppDelegate = AppDelegate.shared
        AppDelegate.shared = nil
        let manager = CursorHighlightManager(userDefaults: defaults)
        // Each frame re-reads the pointer; keep it where the test put it, not the real mouse.
        manager.pointerLocation = { [unowned manager] in manager.cursorPosition }
        CursorHighlightManager.shared = manager
        addTeardownBlock { @MainActor in
            CursorHighlightManager.shared = originalShared
            AppDelegate.shared = originalAppDelegate
            TestUserDefaults.removeSuite()
        }
        return manager
    }

    /// A cursor window over `frame`, as the app makes one per display.
    private func addWindow(frame: NSRect) -> CursorHighlightWindow {
        let window = CursorHighlightWindow(
            contentRect: frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        addTeardownBlock { @MainActor in
            window.stopAnimationLoop()
            window.close()
        }
        return window
    }

    /// Skips when this environment can't order any window in, so a cursor window that stays
    /// out after `startEffects()` fails as a regression instead of passing as a skip.
    private func skipUnlessWindowsCanOrderIn() throws {
        let probe = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        probe.isReleasedWhenClosed = false
        probe.orderFront(nil)
        let canOrderIn = probe.isVisible
        probe.close()
        try XCTSkipUnless(canOrderIn, "Windows can't be ordered in in this test environment")
    }

    /// Runs the run loop until `condition` holds; CI can stall a pass for seconds.
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = CACurrentMediaTime() + timeout
        while !condition() && CACurrentMediaTime() < deadline {
            wait(for: 0.02)
        }
    }

    private func layer(named name: String, in window: CursorHighlightWindow) throws -> CALayer {
        let layers = try XCTUnwrap(window.highlightView.layer?.sublayers)
        return try XCTUnwrap(layers.first { $0.name == name }, "No \(name) layer")
    }

    /// Presses inside the window's frame, the way the mouse monitors record a press.
    private func press(_ manager: CursorHighlightManager) {
        manager.cursorPosition = NSPoint(x: 100, y: 100)
        manager.mouseDownTime = CACurrentMediaTime()
        manager.isMouseDown = true
    }

    func testUpdateVisibilityHidesSpotlightAndDimmingImmediatelyWhileAClickKeepsWindowIn() throws {
        try skipUnlessWindowsCanOrderIn()
        let (manager, window) = makeWindow()
        manager.clickEffectsEnabled = true
        manager.cursorHighlightEnabled = false
        manager.spotlightRequiresOverlay = false
        press(manager)

        let spotlight = try layer(named: "spotlight", in: window)
        let dimming = try layer(named: "dimming", in: window)
        spotlight.opacity = 1
        dimming.opacity = 1

        window.updateVisibility()

        XCTAssertTrue(window.isVisible, "The press keeps the window in")
        XCTAssertEqual(
            spotlight.opacity,
            0,
            "Spotlight should hide as soon as it is disabled, even if a click keeps the window ordered in"
        )
        XCTAssertEqual(
            dimming.opacity,
            0,
            "Dimming should hide as soon as the spotlight is disabled, even if a click keeps the window ordered in"
        )
    }

    // MARK: - On-demand ordering (#168)

    func testIdleClickEffectsOrderWindowOut() {
        let (manager, window) = makeWindow()
        manager.clickEffectsEnabled = true
        window.orderFront(nil)

        window.updateVisibility()

        XCTAssertFalse(
            window.isVisible,
            "A screen-sized window with nothing to draw covers payment and Touch ID sheets (#168)"
        )
        XCTAssertNil(window.animationDisplayLink)
    }

    func testStartEffectsLeavesWindowOutWithoutAPress() {
        let (manager, window) = makeWindow()
        manager.clickEffectsEnabled = true

        window.startEffects()

        XCTAssertFalse(window.isVisible)
        XCTAssertNil(window.animationDisplayLink)
    }

    func testStartEffectsOrdersWindowInWithTheRingOnAPress() throws {
        let (manager, window) = makeWindow()
        manager.clickEffectsEnabled = true
        window.updateVisibility()
        XCTAssertFalse(window.isVisible)

        try skipUnlessWindowsCanOrderIn()
        press(manager)
        window.startEffects()

        XCTAssertTrue(window.isVisible, "A press orders the window in")
        XCTAssertNotNil(window.animationDisplayLink)
        XCTAssertGreaterThan(
            try layer(named: "holdRing", in: window).opacity,
            0,
            "The ring has to be in the same commit as the order-in, or the first click lags a frame"
        )
    }

    func testUpdateVisibilityClearsAFinishedReleaseRingAndOrdersWindowOut() throws {
        let (manager, window) = makeWindow()
        manager.clickEffectsEnabled = true
        window.orderFront(nil)
        let releaseRing = try layer(named: "releaseRing", in: window)
        releaseRing.opacity = 0.3
        manager.releaseAnimation = ReleaseAnimation(
            center: NSPoint(x: 100, y: 100),
            startTime: CACurrentMediaTime() - 10,
            startSize: 10,
            maxSize: 50,
            duration: 0.2
        )

        window.updateVisibility()

        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(releaseRing.opacity, 0, "The next order-in must not show a stale ring")
    }

    func testWindowOrdersItselfOutWhenTheReleaseAnimationEnds() throws {
        let (manager, window) = makeWindow()
        manager.clickEffectsEnabled = true
        try skipUnlessWindowsCanOrderIn()
        press(manager)
        window.startEffects()
        XCTAssertTrue(window.isVisible, "A press orders the window in")

        manager.releasePress()
        XCTAssertNotNil(manager.releaseAnimation)

        // The display link ticks through the run loop.
        waitUntil { !window.isVisible }

        XCTAssertFalse(window.isVisible, "The window leaves once the ripple has finished")
        XCTAssertNil(window.animationDisplayLink)
        XCTAssertEqual(try layer(named: "releaseRing", in: window).opacity, 0)
    }

    func testDroppedMouseUpClearsThePaintedRingWhileSpotlightKeepsWindowIn() throws {
        try skipUnlessWindowsCanOrderIn()
        let (manager, window) = makeWindow()
        manager.clickEffectsEnabled = true
        manager.cursorHighlightEnabled = true
        manager.pressedMouseButtons = { 0 }
        window.updateVisibility()
        XCTAssertTrue(window.isVisible)

        // The mouse-down handler paints the ring right away. No button is held, so the
        // release reads as dropped.
        press(manager)
        window.highlightView.updateHoldRingPosition()
        window.startEffects()
        let holdRing = try layer(named: "holdRing", in: window)
        XCTAssertGreaterThan(holdRing.opacity, 0)

        waitUntil { !manager.isMouseDown && holdRing.opacity == 0 }

        XCTAssertFalse(manager.isMouseDown, "Recovery ends the press")
        XCTAssertEqual(holdRing.opacity, 0, "The painted ring must not stay on screen")
        XCTAssertTrue(window.isVisible, "The spotlight still needs the window")
    }

    func testDragToAnotherDisplayOrdersTheFirstDisplaysWindowOutBeforeRelease() throws {
        try skipUnlessWindowsCanOrderIn()
        let manager = makeManager()
        let screen = try XCTUnwrap(NSScreen.main).frame
        // Two halves of one display stand in for two displays: the window decides from its
        // own frame. (The view decides from its NSScreen, so its layers aren't checked here.)
        let (left, right) = screen.divided(atDistance: screen.width / 2, from: .minXEdge)
        let first = addWindow(frame: left)
        let second = addWindow(frame: right)
        manager.clickEffectsEnabled = true
        // The button stays held, so stale-press recovery can't end the press mid-test.
        manager.pressedMouseButtons = { 1 }

        // Press on the first display, then drag onto the second, as the mouse monitors do.
        manager.cursorPosition = NSPoint(x: left.midX, y: left.midY)
        manager.mouseDownTime = CACurrentMediaTime()
        manager.isMouseDown = true
        first.startEffects()
        XCTAssertTrue(first.isVisible)
        manager.cursorPosition = NSPoint(x: right.midX, y: right.midY)
        second.startEffects()
        XCTAssertTrue(second.isVisible, "The drag carries the ring onto the second display")

        waitUntil { !first.isVisible }

        XCTAssertFalse(
            first.isVisible,
            "With nothing to draw, the first display's window leaves while the second still draws"
        )
        XCTAssertTrue(manager.isMouseDown, "The first display's window left before the release")
        XCTAssertTrue(second.isVisible)
    }

    func testPressMovedWithoutAMouseEventIsHandedToTheDestinationDisplay() throws {
        try skipUnlessWindowsCanOrderIn()
        let manager = makeManager()
        let screen = try XCTUnwrap(NSScreen.main).frame
        let (left, right) = screen.divided(atDistance: screen.width / 2, from: .minXEdge)
        let first = addWindow(frame: left)
        let second = addWindow(frame: right)
        manager.clickEffectsEnabled = true
        manager.pressedMouseButtons = { 1 }
        // The app delegate answers by starting effects on the display under the pointer.
        var handOffs = 0
        let observer = NotificationCenter.default.addObserver(
            forName: .cursorHighlightNeedsUpdate, object: nil, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                handOffs += 1
                second.startEffects()
            }
        }
        addTeardownBlock { NotificationCenter.default.removeObserver(observer) }

        manager.cursorPosition = NSPoint(x: left.midX, y: left.midY)
        manager.isMouseDown = true
        first.startEffects()
        XCTAssertTrue(first.isVisible)

        // A pointer warp: the next frame reads the pointer on the second display, with no
        // mouse event to order its window in.
        manager.cursorPosition = NSPoint(x: right.midX, y: right.midY)
        waitUntil { !first.isVisible }

        XCTAssertFalse(first.isVisible)
        XCTAssertGreaterThan(handOffs, 0, "The first window hands the press off as it leaves")
        XCTAssertTrue(second.isVisible, "The second display's window takes over the ring")
        XCTAssertNotNil(second.animationDisplayLink, "A frame keeps running stale-press recovery")
    }

    func testReleaseRingDrawsOnlyWhileClickEffectsAreOnAndOnTheRipplesDisplay() throws {
        try skipUnlessWindowsCanOrderIn()
        let (manager, window) = makeWindow()
        manager.clickEffectsEnabled = true
        window.orderFront(nil)
        let screen = try XCTUnwrap(window.screen).frame
        let releaseRing = try layer(named: "releaseRing", in: window)
        func ripple(at center: NSPoint) {
            manager.releaseAnimation = ReleaseAnimation(
                center: center, startTime: CACurrentMediaTime(), startSize: 10, maxSize: 50, duration: 60
            )
            window.highlightView.updateReleaseAnimation()
        }

        ripple(at: NSPoint(x: screen.minX + 100, y: screen.minY + 100))
        XCTAssertGreaterThan(releaseRing.opacity, 0)

        ripple(at: NSPoint(x: screen.maxX + 100, y: screen.midY))
        XCTAssertEqual(releaseRing.opacity, 0, "A ripple on another display isn't drawn here")

        ripple(at: NSPoint(x: screen.minX + 100, y: screen.minY + 100))
        manager.clickEffectsEnabled = false
        XCTAssertNil(manager.releaseAnimation, "Turning click effects off ends the ripple")
        ripple(at: NSPoint(x: screen.minX + 100, y: screen.minY + 100))
        XCTAssertEqual(
            releaseRing.opacity,
            0,
            "Cleared before a window goes out, so ordering it back in shows no stale ring"
        )
    }
}
