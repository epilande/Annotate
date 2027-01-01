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

    func testUpdateVisibilityHidesSpotlightAndDimmingImmediatelyWhenClickEffectsKeepWindowAlive() throws {
        let defaults = TestUserDefaults.create()
        let originalShared = CursorHighlightManager.shared
        let manager = CursorHighlightManager(userDefaults: defaults)
        CursorHighlightManager.shared = manager
        let window = CursorHighlightWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        defer {
            window.stopAnimationLoop()
            window.close()
            CursorHighlightManager.shared = originalShared
            TestUserDefaults.removeSuite()
        }

        manager.clickEffectsEnabled = true
        manager.cursorHighlightEnabled = false
        manager.spotlightRequiresOverlay = false

        let layers = try XCTUnwrap(window.highlightView.layer?.sublayers)
        let spotlight = try XCTUnwrap(layers.first { $0.name == "spotlight" })
        let dimming = try XCTUnwrap(layers.first { $0.name == "dimming" })
        spotlight.opacity = 1
        dimming.opacity = 1

        window.updateVisibility()

        XCTAssertEqual(
            spotlight.opacity,
            0,
            "Spotlight should hide as soon as it is disabled, even if click effects keep the window ordered in"
        )
        XCTAssertEqual(
            dimming.opacity,
            0,
            "Dimming should hide as soon as the spotlight is disabled, even if click effects keep the window ordered in"
        )
    }

    // MARK: - Animation Loop Gating

    private var originalManager: CursorHighlightManager!
    private var manager: CursorHighlightManager!
    private var window: CursorHighlightWindow!
    /// The display the window covers, and a made-up one to its right.
    private var display: NSRect = .zero
    private var otherDisplay: NSRect = .zero

    /// Covers the main display with a cursor window on an isolated manager, with the pointer in the
    /// middle of it. Balanced by `tearDownGatedWindow()`.
    private func setUpGatedWindow() throws {
        display = try XCTUnwrap(NSScreen.main).frame
        otherDisplay = display.offsetBy(dx: display.width, dy: 0)
        originalManager = CursorHighlightManager.shared
        manager = CursorHighlightManager(userDefaults: TestUserDefaults.create())
        CursorHighlightManager.shared = manager
        manager.isExcludedAppActive = false
        manager.screenshotSelectionDetector = { false }
        // The entrance would draw frames these tests count. `ClearAreaTests` covers it.
        manager.reducesMotion = { true }
        let displays = [display, otherDisplay]
        manager.displayFrames = { displays }
        placePointer(at: NSPoint(x: display.midX, y: display.midY))
        window = CursorHighlightWindow(
            contentRect: display, styleMask: .borderless, backing: .buffered, defer: false)
    }

    private func tearDownGatedWindow() {
        window.stopAnimationLoop()
        window.close()
        window = nil
        manager = nil
        CursorHighlightManager.shared = originalManager
        TestUserDefaults.removeSuite()
    }

    private func placePointer(at point: NSPoint) {
        manager.pointerLocation = { point }
    }

    private func layer(_ name: String) throws -> CALayer {
        try XCTUnwrap(window.highlightView.layer?.sublayers?.first { $0.name == name })
    }

    /// Counts the handovers posted while `body` runs.
    private func handovers(during body: () -> Void) -> Int {
        var count = 0
        let observer = NotificationCenter.default.addObserver(
            forName: .cursorHighlightNeedsUpdate, object: nil, queue: nil
        ) { _ in count += 1 }
        body()
        NotificationCenter.default.removeObserver(observer)
        return count
    }

    func testDimmingWithoutTheSpotlightDrawsOnlyTheDimming() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.cursorPosition = NSPoint(x: display.midX, y: display.midY)
        manager.spotlightDimmingOpacity = 0.7
        manager.backgroundDimmingEnabled = true

        window.updateVisibility()

        XCTAssertTrue(window.isVisible)
        XCTAssertNotNil(window.animationDisplayLink)
        let dimming = try XCTUnwrap(layer("dimming") as? CAShapeLayer)
        XCTAssertEqual(dimming.opacity, 0.7, accuracy: 0.001)
        let path = try XCTUnwrap(dimming.path)
        XCTAssertFalse(path.contains(.zero, using: .evenOdd), "The area at the cursor stays clear")
        XCTAssertTrue(path.contains(CGPoint(x: display.width, y: 0), using: .evenOdd))
        XCTAssertEqual(try layer("spotlight").opacity, 0)
        XCTAssertEqual(try layer("holdRing").opacity, 0)

        // With both off no full-screen window stays up and nothing animates.
        manager.backgroundDimmingEnabled = false
        window.updateVisibility()
        XCTAssertFalse(window.isVisible)
        XCTAssertNil(window.animationDisplayLink)
        XCTAssertEqual(try layer("dimming").opacity, 0)
    }

    func testFramesWithAStillCursorDrawNothing() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.cursorHighlightEnabled = true
        manager.spotlightDimmingEnabled = true
        window.startAnimationLoop()

        for _ in 0..<5 { window.advanceAnimation() }

        XCTAssertEqual(window.drawnFrameCount, 1, "Only the first frame has something to draw")
        XCTAssertEqual(try layer("spotlight").opacity, 1)
        XCTAssertNotNil(window.animationDisplayLink, "The loop still watches for the cursor to move")

        placePointer(at: NSPoint(x: display.midX + 40, y: display.midY))
        window.advanceAnimation()

        XCTAssertEqual(window.drawnFrameCount, 2)
        XCTAssertEqual(try layer("spotlight").position.x, display.width / 2 + 40, accuracy: 0.01)
        XCTAssertEqual(try layer("dimming").position.x, display.width / 2 + 40, accuracy: 0.01)
    }

    func testCursorBackAtItsLastFramePositionStillRedraws() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.cursorHighlightEnabled = true
        window.startAnimationLoop()
        window.advanceAnimation()

        // A mouse event moved the spotlight between frames, then the pointer jumped back.
        manager.cursorPosition = NSPoint(x: display.midX + 40, y: display.midY)
        window.highlightView.updateSpotlightPosition()
        window.advanceAnimation()

        XCTAssertEqual(try layer("spotlight").position.x, display.width / 2, accuracy: 0.01)
    }

    func testEffectTurnedOffWithAStillCursorIsHidden() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.cursorHighlightEnabled = true
        manager.spotlightDimmingEnabled = true
        window.startAnimationLoop()
        window.advanceAnimation()
        XCTAssertGreaterThan(try layer("dimming").opacity, 0)

        manager.spotlightDimmingEnabled = false
        window.advanceAnimation()

        XCTAssertEqual(try layer("dimming").opacity, 0)
        XCTAssertEqual(try layer("spotlight").opacity, 1)
    }

    func testFullSizeHeldRingUnderAStillCursorDrawsOnce() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.clickEffectsEnabled = true
        manager.isMouseDown = true
        manager.mouseDownTime = CACurrentMediaTime() - manager.appearDuration - 0.01
        window.startAnimationLoop()

        for _ in 0..<5 { window.advanceAnimation() }

        XCTAssertEqual(try layer("holdRing").opacity, 1)
        XCTAssertEqual(window.drawnFrameCount, 1)
    }

    func testLoopIsHandedOverWhenTheCursorLeavesTheDisplay() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.cursorHighlightEnabled = true
        manager.spotlightDimmingEnabled = true
        window.startAnimationLoop()
        window.advanceAnimation()

        placePointer(at: NSPoint(x: otherDisplay.midX, y: otherDisplay.midY))
        let count = handovers { window.advanceAnimation() }

        XCTAssertNil(window.animationDisplayLink, "A display without the pointer has nothing to animate")
        XCTAssertEqual(count, 1, "The pointer's display takes over even when no mouse event arrives")
        XCTAssertEqual(try layer("spotlight").opacity, 0)
        XCTAssertEqual(try layer("dimming").opacity, 0)
    }

    func testLoopKeepsRunningWhileTheCursorIsOnNoDisplay() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.cursorHighlightEnabled = true
        window.startAnimationLoop()

        // The top row reads as `maxY`, which `NSRect.contains` leaves out.
        placePointer(at: NSPoint(x: display.midX, y: display.maxY))
        window.advanceAnimation()

        XCTAssertNotNil(window.animationDisplayLink)
    }

    func testReleaseRingFinishesAfterTheCursorLeavesTheDisplay() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.clickEffectsEnabled = true
        // Long enough that a slow run can't end it early.
        manager.releaseAnimation = ReleaseAnimation(
            center: NSPoint(x: display.midX, y: display.midY),
            startTime: CACurrentMediaTime(),
            startSize: 10,
            maxSize: 70,
            duration: 60)
        window.startAnimationLoop()
        placePointer(at: NSPoint(x: otherDisplay.midX, y: otherDisplay.midY))

        window.advanceAnimation()

        XCTAssertNotNil(window.animationDisplayLink, "The ring is still expanding here")
        XCTAssertGreaterThan(try layer("releaseRing").opacity, 0)

        manager.releaseAnimation = ReleaseAnimation(
            center: NSPoint(x: display.midX, y: display.midY),
            startTime: CACurrentMediaTime() - 1,
            startSize: 10,
            maxSize: 70,
            duration: 0.2)
        window.advanceAnimation()

        XCTAssertNil(window.animationDisplayLink)
        XCTAssertEqual(try layer("releaseRing").opacity, 0)
    }

    func testReleaseRingIsNotDrawnOnAnotherDisplay() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.clickEffectsEnabled = true
        manager.cursorPosition = NSPoint(x: otherDisplay.minX + 5, y: otherDisplay.midY)
        manager.startReleaseAnimation()

        XCTAssertTrue(manager.needsAnimationLoop(onDisplayFrame: otherDisplay))
        XCTAssertFalse(manager.needsAnimationLoop(onDisplayFrame: display))
        window.highlightView.updateReleaseAnimation()
        XCTAssertEqual(try layer("releaseRing").opacity, 0)
    }

    func testUpdateVisibilityAnimatesOnlyThePointersDisplay() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.cursorHighlightEnabled = true
        manager.cursorPosition = NSPoint(x: display.midX, y: display.midY)

        window.updateVisibility()
        XCTAssertNotNil(window.animationDisplayLink)

        manager.cursorPosition = NSPoint(x: otherDisplay.midX, y: otherDisplay.midY)
        window.updateVisibility()
        XCTAssertNil(window.animationDisplayLink)
        XCTAssertEqual(try layer("spotlight").opacity, 0)
    }

    func testUpdateVisibilityDoesNotAnimateIdleClickEffects() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        manager.clickEffectsEnabled = true

        window.updateVisibility()

        XCTAssertNil(window.animationDisplayLink)
    }

    /// Dimming alone, with the glow hidden by the press, still has to follow the pointer onto
    /// a display whose loop is stopped.
    func testMouseMoveStartsTheLoopForEveryContinuousEffect() throws {
        try setUpGatedWindow()
        let appDelegate = MockAppDelegate()
        defer {
            appDelegate.cursorHighlightWindows.removeAll()
            tearDownGatedWindow()
        }
        let screen = try XCTUnwrap(NSScreen.main)
        appDelegate.cursorHighlightWindows[screen] = window
        appDelegate.pointerLocationOverride = NSPoint(x: display.midX, y: display.midY)
        manager.cursorHighlightEnabled = true
        manager.spotlightDimmingEnabled = true
        manager.isMouseDown = true
        let event = try XCTUnwrap(TestEvents.createMouseEvent(type: .mouseMoved, location: .zero))

        appDelegate.handleGlobalMouseMove(event)
        XCTAssertNotNil(window.animationDisplayLink)

        window.stopAnimationLoop()
        manager.cursorHighlightEnabled = false
        appDelegate.handleGlobalMouseMove(event)
        XCTAssertNil(window.animationDisplayLink, "Nothing to animate")
    }

    /// The overlay sends no mouse-moved events, so reaching it is what restarts its display's loop.
    func testCursorReachingAnOverlayAsksForTheLoop() throws {
        try setUpGatedWindow()
        defer { tearDownGatedWindow() }
        let view = OverlayView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let event = try XCTUnwrap(NSEvent.enterExitEvent(
            with: .cursorUpdate,
            location: NSPoint(x: 10, y: 10),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            trackingNumber: 0,
            userData: nil
        ))

        XCTAssertEqual(handovers { view.cursorUpdate(with: event) }, 0, "No effect is on")

        manager.cursorHighlightEnabled = true
        XCTAssertEqual(handovers { view.cursorUpdate(with: event) }, 1)
    }
}
