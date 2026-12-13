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
        let defaults = TestUserDefaults.create()
        let originalShared = CursorHighlightManager.shared
        let originalAppDelegate = AppDelegate.shared
        AppDelegate.shared = nil
        let manager = CursorHighlightManager(userDefaults: defaults)
        CursorHighlightManager.shared = manager
        let window = CursorHighlightWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        addTeardownBlock { @MainActor in
            window.stopAnimationLoop()
            window.close()
            CursorHighlightManager.shared = originalShared
            AppDelegate.shared = originalAppDelegate
            TestUserDefaults.removeSuite()
        }
        return (manager, window)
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

        press(manager)
        window.startEffects()

        try XCTSkipUnless(window.isVisible, "Windows can't be ordered in in this test environment")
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
        press(manager)
        window.startEffects()
        try XCTSkipUnless(window.isVisible, "Windows can't be ordered in in this test environment")

        manager.startReleaseAnimation()
        manager.isMouseDown = false
        XCTAssertNotNil(manager.releaseAnimation)

        // The display link ticks through the run loop; CI can stall a pass for seconds.
        let deadline = CACurrentMediaTime() + 5
        while window.isVisible && CACurrentMediaTime() < deadline {
            wait(for: 0.05)
        }

        XCTAssertFalse(window.isVisible, "The window leaves once the ripple has finished")
        XCTAssertNil(window.animationDisplayLink)
        XCTAssertEqual(try layer(named: "releaseRing", in: window).opacity, 0)
    }
}
