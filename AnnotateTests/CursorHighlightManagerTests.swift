import XCTest

@testable import Annotate

@MainActor
final class CursorHighlightManagerTests: XCTestCase {
    var testDefaults: UserDefaults!
    var manager: CursorHighlightManager!

    override func setUp() {
        super.setUp()
        TestWindows.recordOpenWindows()
        testDefaults = TestUserDefaults.create()
        manager = CursorHighlightManager(userDefaults: testDefaults)
        AppDelegate.shared = nil
    }

    override func tearDown() {
        TestUserDefaults.removeSuite()
        manager = nil
        AppDelegate.shared = nil
        assertNoLeakedWindows()
        super.tearDown()
    }

    // MARK: - cursorHighlightEnabled Tests

    func testCursorHighlightEnabledDefaultsToFalse() {
        XCTAssertFalse(manager.cursorHighlightEnabled, "cursorHighlightEnabled should default to false")
    }

    func testCursorHighlightEnabledSetToTruePersistsToUserDefaults() {
        manager.cursorHighlightEnabled = true

        XCTAssertTrue(manager.cursorHighlightEnabled, "cursorHighlightEnabled should be true after setting")
        let persistedValue = testDefaults.settings[.cursorHighlightEnabled]
        XCTAssertTrue(persistedValue, "cursorHighlightEnabled should be persisted to UserDefaults")
    }

    func testCursorHighlightEnabledSetToFalsePersistsToUserDefaults() {
        manager.cursorHighlightEnabled = true
        manager.cursorHighlightEnabled = false

        XCTAssertFalse(manager.cursorHighlightEnabled, "cursorHighlightEnabled should be false after setting")
        let persistedValue = testDefaults.settings[.cursorHighlightEnabled]
        XCTAssertFalse(persistedValue, "cursorHighlightEnabled should be persisted to UserDefaults as false")
    }

    // MARK: - Background Dimming Tests

    func testToggleDimmingEnablesSpotlightAndLeavesItEnabledWhenDimmingTurnsOff() {
        for autoDim in [false, true] {
            manager.cursorHighlightEnabled = false
            manager.spotlightDimmingEnabled = false
            manager.spotlightAutoDimEnabled = autoDim

            manager.toggleSpotlightDimming()

            XCTAssertTrue(manager.cursorHighlightEnabled)
            XCTAssertTrue(manager.shouldShowDimming)

            manager.toggleSpotlightDimming()

            XCTAssertTrue(manager.cursorHighlightEnabled)
            XCTAssertFalse(manager.shouldShowDimming)
            XCTAssertEqual(manager.spotlightAutoDimEnabled, autoDim)
        }
    }

    func testToggleDimmingEnablesDimmingWhenDisabledSpotlightHasStoredDimmingOn() {
        manager.spotlightDimmingEnabled = true
        manager.cursorHighlightEnabled = false

        manager.toggleSpotlightDimming()

        XCTAssertTrue(manager.cursorHighlightEnabled)
        XCTAssertTrue(manager.shouldShowDimming)
    }

    func testToggleDimmingDoesNotChangeClickEffects() {
        for clickEffects in [false, true] {
            manager.clickEffectsEnabled = clickEffects
            manager.toggleSpotlightDimming()
            XCTAssertEqual(manager.clickEffectsEnabled, clickEffects)
            manager.toggleSpotlightDimming()
            XCTAssertEqual(manager.clickEffectsEnabled, clickEffects)
        }
    }

    /// Dimming is off out of the box.
    func testSpotlightDimmingEnabledDefaultsToFalse() {
        XCTAssertFalse(manager.spotlightDimmingEnabled, "spotlightDimmingEnabled should default to false")
    }

    /// Unset opacity falls back to 50%.
    func testSpotlightDimmingOpacityDefaultsToHalf() {
        XCTAssertEqual(manager.spotlightDimmingOpacity, 0.5, "spotlightDimmingOpacity should default to 0.5")
    }

    /// Opacity round-trips through UserDefaults.
    func testSpotlightDimmingOpacityPersistsToUserDefaults() {
        manager.spotlightDimmingOpacity = 0.7

        XCTAssertEqual(manager.spotlightDimmingOpacity, 0.7)
        XCTAssertEqual(testDefaults.settings[.spotlightDimmingOpacity], 0.7)
    }

    /// Dimming never shows without the spotlight enabled.
    func testShouldShowDimmingRequiresCursorHighlightEnabled() {
        manager.spotlightDimmingEnabled = true
        manager.cursorHighlightEnabled = false

        XCTAssertFalse(
            manager.shouldShowDimming,
            "shouldShowDimming should be false when cursor highlight is disabled"
        )
    }

    /// Dimming shows when both it and the spotlight are on.
    func testShouldShowDimmingTrueWhenBothEnabled() {
        manager.cursorHighlightEnabled = true
        manager.spotlightDimmingEnabled = true

        XCTAssertTrue(manager.shouldShowDimming)
    }

    /// Dimming persists through clicks instead of flickering off.
    func testShouldShowDimmingStaysTrueWhileMouseDown() {
        manager.cursorHighlightEnabled = true
        manager.spotlightDimmingEnabled = true
        manager.isMouseDown = true

        XCTAssertTrue(
            manager.shouldShowDimming,
            "Dimming should not be suppressed during clicks, unlike the glow spotlight"
        )
    }

    /// Auto-dim is opt-in.
    func testSpotlightAutoDimDefaultsToFalse() {
        XCTAssertFalse(manager.spotlightAutoDimEnabled, "spotlightAutoDimEnabled should default to false")
    }

    /// Backwards compatibility: enabling the spotlight resets dimming off.
    func testEnablingSpotlightStartsWithDimmingOffByDefault() {
        manager.spotlightDimmingEnabled = true

        manager.cursorHighlightEnabled = true

        XCTAssertFalse(
            manager.spotlightDimmingEnabled,
            "Turning on the spotlight should reset dimming to off unless auto-dim is enabled"
        )
    }

    /// Auto-dim brings dimming on together with the spotlight.
    func testEnablingSpotlightTurnsOnDimmingWhenAutoDimEnabled() {
        manager.spotlightAutoDimEnabled = true

        manager.cursorHighlightEnabled = true

        XCTAssertTrue(
            manager.spotlightDimmingEnabled,
            "Turning on the spotlight should enable dimming when auto-dim is on"
        )
    }

    /// Turning the spotlight off does not rewrite the dimming preference.
    func testDisablingSpotlightLeavesDimmingSettingUntouched() {
        manager.cursorHighlightEnabled = true
        manager.spotlightDimmingEnabled = true

        manager.cursorHighlightEnabled = false

        XCTAssertTrue(
            manager.spotlightDimmingEnabled,
            "Turning off the spotlight should not modify the dimming setting"
        )
    }

    // MARK: - shouldShowCursorHighlight Computed Property Tests

    func testShouldShowCursorHighlightReturnsFalseWhenDisabled() {
        manager.cursorHighlightEnabled = false
        manager.isMouseDown = false

        XCTAssertFalse(
            manager.shouldShowCursorHighlight,
            "shouldShowCursorHighlight should return false when cursorHighlightEnabled is false"
        )
    }

    func testShouldShowCursorHighlightReturnsFalseWhenMouseIsDown() {
        manager.cursorHighlightEnabled = true
        manager.isMouseDown = true

        XCTAssertFalse(
            manager.shouldShowCursorHighlight,
            "shouldShowCursorHighlight should return false when isMouseDown is true (even if enabled)"
        )
    }

    func testShouldShowCursorHighlightReturnsTrueWhenEnabledAndMouseUp() {
        manager.cursorHighlightEnabled = true
        manager.isMouseDown = false

        XCTAssertTrue(
            manager.shouldShowCursorHighlight,
            "shouldShowCursorHighlight should return true when cursorHighlightEnabled is true AND isMouseDown is false"
        )
    }

    func testShouldShowCursorHighlightReturnsFalseWhenBothDisabledAndMouseDown() {
        manager.cursorHighlightEnabled = false
        manager.isMouseDown = true

        XCTAssertFalse(
            manager.shouldShowCursorHighlight,
            "shouldShowCursorHighlight should return false when both conditions are not met"
        )
    }

    // MARK: - spotlightRequiresOverlay Tests

    func testSpotlightRequiresOverlayDefaultsToFalse() {
        XCTAssertFalse(manager.spotlightRequiresOverlay, "spotlightRequiresOverlay should default to false")
    }

    func testSpotlightRequiresOverlaySetToTruePersistsToUserDefaults() {
        manager.spotlightRequiresOverlay = true

        XCTAssertTrue(manager.spotlightRequiresOverlay, "spotlightRequiresOverlay should be true after setting")
        let persistedValue = testDefaults.settings[.spotlightRequiresOverlay]
        XCTAssertTrue(persistedValue, "spotlightRequiresOverlay should be persisted to UserDefaults")
    }

    // MARK: - cursorHighlightAvailable Computed Property Tests

    func testCursorHighlightAvailableMatchesCursorHighlightEnabledWhenGateIsOff() {
        manager.spotlightRequiresOverlay = false

        manager.cursorHighlightEnabled = true
        XCTAssertTrue(
            manager.cursorHighlightAvailable,
            "cursorHighlightAvailable should be true when the spotlight is enabled and the gate is off"
        )

        manager.cursorHighlightEnabled = false
        XCTAssertFalse(
            manager.cursorHighlightAvailable,
            "cursorHighlightAvailable should be false when the spotlight is disabled regardless of the gate"
        )
    }

    func testCursorHighlightAvailableFalseWhenGateOnAndNoActiveOverlay() {
        manager.cursorHighlightEnabled = true
        manager.spotlightRequiresOverlay = true

        // AppDelegate.shared is nil in unit tests, so hasAnyActiveOverlay() is false.
        XCTAssertFalse(
            manager.cursorHighlightAvailable,
            "cursorHighlightAvailable should be false when spotlightRequiresOverlay is true and no overlay is active"
        )
    }

    func testCursorHighlightAvailableTrueWhenGateOnAndOverlayVisible() throws {
        let appDelegate = MockAppDelegate()
        let screen = try XCTUnwrap(NSScreen.main)
        let overlayWindow = OverlayWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        appDelegate.overlayWindows[screen] = overlayWindow
        AppDelegate.shared = appDelegate
        defer { overlayWindow.close() }

        overlayWindow.orderFront(nil)
        try XCTSkipUnless(overlayWindow.isVisible, "Overlay window is not visible in this test environment")

        withExtendedLifetime(appDelegate) {
            manager.cursorHighlightEnabled = true
            manager.spotlightRequiresOverlay = true

            XCTAssertTrue(
                manager.cursorHighlightAvailable,
                "cursorHighlightAvailable should be true when the gate is on and an overlay is visible"
            )

            manager.isMouseDown = true
            XCTAssertFalse(
                manager.shouldShowCursorHighlight,
                "shouldShowCursorHighlight should be false while the mouse is down"
            )

            manager.isMouseDown = false
            XCTAssertTrue(
                manager.shouldShowCursorHighlight,
                "shouldShowCursorHighlight should be true when the gate is satisfied and the mouse is up"
            )
        }
    }

    // MARK: - needsCursorWindow Tests (#168)

    private let screenFrame = NSRect(x: 0, y: 0, width: 800, height: 600)
    private let otherScreenFrame = NSRect(x: 800, y: 0, width: 800, height: 600)

    func testCursorWindowStaysOutWhileClickEffectsAreIdle() {
        manager.clickEffectsEnabled = true

        XCTAssertFalse(
            manager.needsCursorWindow(onScreenFrame: screenFrame),
            "Click effects draw nothing between clicks, so the screen-sized window must stay out"
        )
    }

    func testCursorWindowNeededWhileMouseIsDownOnItsScreenOnly() {
        manager.clickEffectsEnabled = true
        manager.cursorPosition = NSPoint(x: 100, y: 100)
        manager.isMouseDown = true

        XCTAssertTrue(manager.needsCursorWindow(onScreenFrame: screenFrame))
        XCTAssertFalse(
            manager.needsCursorWindow(onScreenFrame: otherScreenFrame),
            "Only the display under the press draws the hold ring"
        )
    }

    func testCursorWindowNeededDuringReleaseAnimationOnItsScreenOnly() {
        manager.clickEffectsEnabled = true
        manager.releaseAnimation = ReleaseAnimation(
            center: NSPoint(x: 100, y: 100),
            startTime: CACurrentMediaTime(),
            startSize: 10,
            maxSize: 50,
            duration: 60
        )

        XCTAssertTrue(manager.needsCursorWindow(onScreenFrame: screenFrame))
        XCTAssertFalse(manager.needsCursorWindow(onScreenFrame: otherScreenFrame))
    }

    func testCursorWindowNotNeededOnceReleaseAnimationExpires() {
        manager.clickEffectsEnabled = true
        manager.releaseAnimation = ReleaseAnimation(
            center: NSPoint(x: 100, y: 100),
            startTime: CACurrentMediaTime() - 10,
            startSize: 10,
            maxSize: 50,
            duration: 0.2
        )

        XCTAssertFalse(manager.needsCursorWindow(onScreenFrame: screenFrame))
    }

    func testCursorWindowNotNeededForAClickWhenClickEffectsAreOff() {
        manager.clickEffectsEnabled = false
        manager.cursorPosition = NSPoint(x: 100, y: 100)
        manager.isMouseDown = true

        XCTAssertFalse(manager.needsCursorWindow(onScreenFrame: screenFrame))
    }

    func testCursorWindowNotNeededForAClickWhenTheOverlayGateBlocksIt() {
        manager.clickEffectsEnabled = true
        manager.spotlightRequiresOverlay = true
        manager.cursorPosition = NSPoint(x: 100, y: 100)
        manager.isMouseDown = true

        XCTAssertFalse(manager.needsCursorWindow(onScreenFrame: screenFrame))
    }

    func testCursorWindowNeededOnEveryScreenWhileSpotlightIsAvailable() {
        manager.cursorHighlightEnabled = true
        manager.cursorPosition = NSPoint(x: 100, y: 100)

        XCTAssertTrue(manager.needsCursorWindow(onScreenFrame: screenFrame))
        XCTAssertTrue(
            manager.needsCursorWindow(onScreenFrame: otherScreenFrame),
            "The spotlight follows the cursor across displays, so every window stays in"
        )
    }

    func testCursorWindowStaysInWithClickEffectsWhileAnnotating() throws {
        let appDelegate = MockAppDelegate()
        let screen = try XCTUnwrap(NSScreen.main)
        let overlayWindow = OverlayWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        appDelegate.overlayWindows[screen] = overlayWindow
        AppDelegate.shared = appDelegate
        defer { overlayWindow.close() }

        overlayWindow.orderFront(nil)
        try XCTSkipUnless(overlayWindow.isVisible, "Overlay window is not visible in this test environment")

        // A display beside the annotated one, whether or not one is attached.
        let otherDisplay = screen.frame.offsetBy(dx: screen.frame.width, dy: 0)

        withExtendedLifetime(appDelegate) {
            manager.clickEffectsEnabled = true
            XCTAssertTrue(
                manager.needsCursorWindow(onScreenFrame: screen.frame),
                "Ordering the window out under the pointer would reset the tool's cursor to the arrow"
            )
            XCTAssertFalse(
                manager.needsCursorWindow(onScreenFrame: otherDisplay),
                "Annotating on one display must not pin an idle window on another"
            )

            // Always-On: the overlay is visible but click-through, so the user isn't annotating.
            overlayWindow.ignoresMouseEvents = true
            XCTAssertFalse(manager.hasInteractiveOverlay(onScreenFrame: screen.frame))
            XCTAssertFalse(manager.needsCursorWindow(onScreenFrame: screen.frame))

            manager.clickEffectsEnabled = false
            overlayWindow.ignoresMouseEvents = false
            XCTAssertFalse(
                manager.needsCursorWindow(onScreenFrame: screen.frame),
                "With no effect on, annotating alone doesn't need the window"
            )
        }
    }

    // MARK: - Stale press recovery

    func testClearStalePressEndsAPressWhoseMouseUpWasDroppedAfterTheGrace() {
        manager.clickEffectsEnabled = true
        manager.cursorPosition = NSPoint(x: 100, y: 100)
        manager.isMouseDown = true
        let grace = CursorHighlightManager.stalePressGrace

        XCTAssertFalse(manager.clearStalePress(pressedButtons: 1, at: 10))
        XCTAssertTrue(manager.isMouseDown, "A button still held keeps the press")

        XCTAssertFalse(manager.clearStalePress(pressedButtons: 0, at: 11))
        XCTAssertFalse(manager.clearStalePress(pressedButtons: 0, at: 11 + grace / 2))
        XCTAssertTrue(
            manager.isMouseDown,
            "The button state can lead the mouse-up event, so the press waits for it a moment"
        )

        XCTAssertTrue(manager.clearStalePress(pressedButtons: 0, at: 11 + grace * 1.5))
        XCTAssertFalse(manager.isMouseDown)
        XCTAssertNotNil(manager.releaseAnimation, "Recovery ends the press the way a mouse-up does")
        XCTAssertTrue(
            manager.needsCursorWindow(onScreenFrame: screenFrame),
            "The ripple keeps the window in until it ends"
        )

        wait(for: manager.releaseDuration + 0.05)
        XCTAssertFalse(
            manager.needsCursorWindow(onScreenFrame: screenFrame),
            "A dropped mouse-up must not leave the screen-sized window up"
        )
    }

    func testClearStalePressReadsNoButtonStateWithoutAPress() {
        var reads = 0
        manager.pressedMouseButtons = {
            reads += 1
            return 0
        }

        XCTAssertFalse(manager.clearStalePress())
        XCTAssertEqual(reads, 0, "Every frame of every visible window calls it; idle frames skip the read")

        manager.clickEffectsEnabled = true
        manager.isMouseDown = true
        manager.clearStalePress()
        XCTAssertEqual(reads, 1)
    }

    // MARK: - Click effects turning off mid-press

    /// Presses and starts a ripple, as a click in progress leaves them.
    private func pressWithRipple() {
        manager.clickEffectsEnabled = true
        manager.cursorPosition = NSPoint(x: 100, y: 100)
        manager.isMouseDown = true
        manager.startReleaseAnimation()
        XCTAssertNotNil(manager.releaseAnimation)
    }

    private func assertPressAndRippleEnded(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(manager.isMouseDown, "No frame would run recovery for the press", file: file, line: line)
        XCTAssertNil(manager.releaseAnimation, "Nothing draws the ripple anymore", file: file, line: line)
    }

    func testExcludedAppActivatingEndsTheTrackedPress() {
        pressWithRipple()

        manager.isExcludedAppActive = true

        assertPressAndRippleEnded()
    }

    func testOverlayGateTurningOnWithoutAnOverlayEndsTheTrackedPress() {
        pressWithRipple()

        manager.spotlightRequiresOverlay = true

        assertPressAndRippleEnded()
    }

    func testScreenshotSelectionEndsTheTrackedPress() {
        pressWithRipple()
        manager.screenshotSelectionDetector = { true }
        manager.mouseEventReceived(at: 10)

        manager.refreshCursorPosition(at: 10.5, location: NSPoint(x: 300, y: 200))

        XCTAssertTrue(manager.isScreenshotSelectionActive)
        assertPressAndRippleEnded()
    }

    func testClosingTheLastOverlayUnderTheGateEndsTheTrackedPress() throws {
        let appDelegate = MockAppDelegate()
        let screen = try XCTUnwrap(NSScreen.main)
        let overlayWindow = OverlayWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        appDelegate.overlayWindows[screen] = overlayWindow
        AppDelegate.shared = appDelegate
        defer { overlayWindow.close() }
        overlayWindow.orderFront(nil)
        try XCTSkipUnless(overlayWindow.isVisible, "Overlay window is not visible in this test environment")

        withExtendedLifetime(appDelegate) {
            manager.spotlightRequiresOverlay = true
            pressWithRipple()

            overlayWindow.orderOut(nil)
            manager.overlayVisibilityChanged()

            assertPressAndRippleEnded()
        }
    }

    func testClearStalePressRestartsTheGraceWhenTheButtonIsDownAgain() {
        manager.clickEffectsEnabled = true
        manager.isMouseDown = true
        let grace = CursorHighlightManager.stalePressGrace

        manager.clearStalePress(pressedButtons: 0, at: 10)
        manager.clearStalePress(pressedButtons: 1, at: 10 + grace / 2)
        XCTAssertFalse(manager.clearStalePress(pressedButtons: 0, at: 10 + grace * 1.5))
        XCTAssertTrue(manager.isMouseDown)
    }

    func testClearStalePressWatchesOnlyTheTrackedButton() {
        manager.clickEffectsEnabled = true
        let grace = CursorHighlightManager.stalePressGrace
        let middleButton = 1 << 2

        // Left press, its mouse-up dropped, while a middle button is held.
        manager.isMouseDown = true
        manager.pressedButtonNumber = 0
        manager.clearStalePress(pressedButtons: middleButton, at: 10)
        XCTAssertTrue(manager.clearStalePress(pressedButtons: middleButton, at: 10 + grace * 1.5))

        // A held right press stays.
        manager.isMouseDown = true
        manager.pressedButtonNumber = 1
        manager.clearStalePress(pressedButtons: 1 << 1, at: 20)
        XCTAssertFalse(manager.clearStalePress(pressedButtons: 1 << 1, at: 20 + grace * 1.5))
        XCTAssertTrue(manager.isMouseDown)
    }

    func testReleasePressRunsOnceSoALateMouseUpDoesNotRestartTheRipple() throws {
        manager.clickEffectsEnabled = true
        manager.isMouseDown = true

        manager.releasePress()
        let ripple = try XCTUnwrap(manager.releaseAnimation)

        manager.releasePress()
        XCTAssertEqual(manager.releaseAnimation?.startTime, ripple.startTime)
    }

    func testTurningClickEffectsOffEndsTheTrackedPress() {
        manager.clickEffectsEnabled = true
        manager.cursorHighlightEnabled = true
        manager.isMouseDown = true
        XCTAssertFalse(manager.shouldShowCursorHighlight)

        manager.clickEffectsEnabled = false

        XCTAssertFalse(manager.isMouseDown)
        XCTAssertTrue(manager.shouldShowCursorHighlight, "The spotlight comes back without waiting for a release")
    }

    func testTrackedPressKeepsTheAnimationLoopRunningForRecovery() {
        manager.isMouseDown = true

        XCTAssertTrue(
            manager.needsAnimationLoop,
            "With nothing drawing for the press, the loop must still run to notice a dropped mouse-up"
        )
    }

    // MARK: - clickEffectsEnabled Tests

    func testClickEffectsEnabledDefaultsToFalse() {
        XCTAssertFalse(manager.clickEffectsEnabled, "clickEffectsEnabled should default to false")
    }

    func testClickEffectsEnabledSetToTruePersistsToUserDefaults() {
        manager.clickEffectsEnabled = true

        XCTAssertTrue(manager.clickEffectsEnabled, "clickEffectsEnabled should be true after setting")
        let persistedValue = testDefaults.settings[.clickRippleEnabled]
        XCTAssertTrue(persistedValue, "clickEffectsEnabled should be persisted to UserDefaults")
    }

    func testClickEffectsEnabledSetToFalsePersistsToUserDefaults() {
        manager.clickEffectsEnabled = true
        manager.clickEffectsEnabled = false

        XCTAssertFalse(manager.clickEffectsEnabled, "clickEffectsEnabled should be false after setting")
        let persistedValue = testDefaults.settings[.clickRippleEnabled]
        XCTAssertFalse(persistedValue, "clickEffectsEnabled should be persisted to UserDefaults as false")
    }

    // MARK: - isActive Computed Property Tests

    func testIsActiveReturnsFalseWhenClickEffectsDisabled() {
        manager.clickEffectsEnabled = false

        XCTAssertFalse(manager.isActive, "isActive should return false when clickEffectsEnabled is false")
    }

    func testIsActiveReturnsTrueWhenClickEffectsEnabled() {
        manager.clickEffectsEnabled = true

        XCTAssertTrue(manager.isActive, "isActive should return true when clickEffectsEnabled is true")
    }

    func testIsActiveReturnsFalseWhenOverlayGateOnAndNoOverlay() {
        manager.clickEffectsEnabled = true
        manager.spotlightRequiresOverlay = true

        XCTAssertFalse(
            manager.isActive,
            "isActive should return false when Only Show While Annotating is on and no overlay is visible"
        )
    }

    func testShouldShowRingReturnsFalseWhenOverlayGateBlocksClickEffects() {
        manager.clickEffectsEnabled = true
        manager.spotlightRequiresOverlay = true
        manager.isMouseDown = true

        XCTAssertFalse(
            manager.shouldShowRing,
            "shouldShowRing should return false when the overlay gate blocks click effects"
        )
    }

    func testStartReleaseAnimationDoesNothingWhenOverlayGateBlocksClickEffects() {
        manager.clickEffectsEnabled = true
        manager.spotlightRequiresOverlay = true

        manager.startReleaseAnimation()

        XCTAssertNil(
            manager.releaseAnimation,
            "releaseAnimation should not be created when the overlay gate blocks click effects"
        )
    }

    // MARK: - shouldShowRing Computed Property Tests

    func testShouldShowRingReturnsFalseWhenNotActive() {
        manager.clickEffectsEnabled = false
        manager.isMouseDown = true

        XCTAssertFalse(manager.shouldShowRing, "shouldShowRing should return false when not active")
    }

    func testShouldShowRingReturnsFalseWhenMouseIsUp() {
        manager.clickEffectsEnabled = true
        manager.isMouseDown = false

        XCTAssertFalse(manager.shouldShowRing, "shouldShowRing should return false when mouse is not down")
    }

    func testShouldShowRingReturnsTrueWhenActiveAndMouseDown() {
        manager.clickEffectsEnabled = true
        manager.isMouseDown = true

        XCTAssertTrue(manager.shouldShowRing, "shouldShowRing should return true when active and mouse is down")
    }

    // MARK: - effectSize Tests

    func testEffectSizeDefaultsTo70() {
        XCTAssertEqual(manager.effectSize, 70.0, "effectSize should default to 70.0")
    }

    func testEffectSizePersistsToUserDefaults() {
        manager.effectSize = 120.0

        XCTAssertEqual(manager.effectSize, 120.0, "effectSize should be updated")
        let persistedValue = testDefaults.settings[.clickRippleSize]
        XCTAssertEqual(persistedValue, 120.0, "effectSize should be persisted to UserDefaults")
    }

    // MARK: - spotlightSize Tests

    func testSpotlightSizeDefaultsTo50() {
        XCTAssertEqual(manager.spotlightSize, 50.0, "spotlightSize should default to 50.0")
    }

    func testSpotlightSizePersistsToUserDefaults() {
        manager.spotlightSize = 150.0

        XCTAssertEqual(manager.spotlightSize, 150.0, "spotlightSize should be updated")
        let persistedValue = testDefaults.settings[.spotlightSize]
        XCTAssertEqual(persistedValue, 150.0, "spotlightSize should be persisted to UserDefaults")
    }

    func testSettingSpotlightSizePostsNotification() {
        let expectation = expectation(forNotification: .cursorHighlightStateChanged, object: nil)

        manager.spotlightSize = 100.0

        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - holdRingSize Computed Properties Tests

    func testHoldRingStartSizeIsProportionalToEffectSize() {
        manager.effectSize = 100.0

        XCTAssertEqual(manager.holdRingStartSize, 20.0, "holdRingStartSize should be 20% of effectSize")
    }

    func testHoldRingEndSizeIsProportionalToEffectSize() {
        manager.effectSize = 100.0

        XCTAssertEqual(manager.holdRingEndSize, 65.0, "holdRingEndSize should be 65% of effectSize")
    }

    // MARK: - State Independence Tests

    func testCursorHighlightAndClickEffectsAreIndependent() {
        manager.cursorHighlightEnabled = true
        manager.clickEffectsEnabled = false

        XCTAssertTrue(manager.cursorHighlightEnabled, "cursorHighlightEnabled should be true")
        XCTAssertFalse(manager.clickEffectsEnabled, "clickEffectsEnabled should be false")

        manager.cursorHighlightEnabled = false
        manager.clickEffectsEnabled = true

        XCTAssertFalse(manager.cursorHighlightEnabled, "cursorHighlightEnabled should be false")
        XCTAssertTrue(manager.clickEffectsEnabled, "clickEffectsEnabled should be true")
    }

    // MARK: - Rapid Toggle Tests

    func testRapidCursorHighlightToggling() {
        for _ in 0..<10 {
            manager.cursorHighlightEnabled = true
            XCTAssertTrue(manager.cursorHighlightEnabled)

            manager.cursorHighlightEnabled = false
            XCTAssertFalse(manager.cursorHighlightEnabled)
        }

        XCTAssertFalse(manager.cursorHighlightEnabled, "Final state should be false")
    }

    func testRapidClickEffectsToggling() {
        for _ in 0..<10 {
            manager.clickEffectsEnabled = true
            XCTAssertTrue(manager.clickEffectsEnabled)

            manager.clickEffectsEnabled = false
            XCTAssertFalse(manager.clickEffectsEnabled)
        }

        XCTAssertFalse(manager.clickEffectsEnabled, "Final state should be false")
    }

    // MARK: - Notification Tests

    func testSettingCursorHighlightEnabledPostsNotification() {
        let expectation = expectation(forNotification: .cursorHighlightStateChanged, object: nil)

        manager.cursorHighlightEnabled = true

        wait(for: [expectation], timeout: 1.0)
    }

    func testSettingClickEffectsEnabledPostsNotification() {
        let expectation = expectation(forNotification: .cursorHighlightStateChanged, object: nil)

        manager.clickEffectsEnabled = true

        wait(for: [expectation], timeout: 1.0)
    }

    func testSettingSpotlightRequiresOverlayPostsNotification() {
        let expectation = expectation(forNotification: .cursorHighlightStateChanged, object: nil)

        manager.spotlightRequiresOverlay = true

        wait(for: [expectation], timeout: 1.0)
    }

    func testSettingEffectSizePostsNotification() {
        let expectation = expectation(forNotification: .cursorHighlightStateChanged, object: nil)

        manager.effectSize = 100.0

        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - Release Animation Tests

    func testHasActiveAnimationReturnsFalseWhenNoAnimation() {
        manager.releaseAnimation = nil

        XCTAssertFalse(manager.hasActiveAnimation, "hasActiveAnimation should return false when no animation exists")
    }

    func testCleanupExpiredAnimationRemovesExpiredAnimation() {
        manager.releaseAnimation = ReleaseAnimation(
            center: .zero,
            startTime: CACurrentMediaTime() - 10.0,
            startSize: 20.0,
            maxSize: 80.0,
            duration: 0.2
        )

        manager.cleanupExpiredAnimation()

        XCTAssertNil(manager.releaseAnimation, "Expired animation should be cleaned up")
    }

    func testStartReleaseAnimationDoesNothingWhenNotActive() {
        manager.clickEffectsEnabled = false

        manager.startReleaseAnimation()

        XCTAssertNil(manager.releaseAnimation, "releaseAnimation should not be created when not active")
    }

    func testStartReleaseAnimationCreatesAnimationWhenActive() {
        manager.clickEffectsEnabled = true
        manager.cursorPosition = NSPoint(x: 100, y: 200)

        manager.startReleaseAnimation()

        XCTAssertNotNil(manager.releaseAnimation, "releaseAnimation should be created when active")
        XCTAssertEqual(manager.releaseAnimation?.center, NSPoint(x: 100, y: 200), "Animation center should match cursor position")
    }

    func testRefreshCursorPositionReadsSystemMouseLocation() {
        manager.screenshotSelectionDetector = { false }
        manager.cursorPosition = NSPoint(x: -99_999, y: -99_999)

        manager.refreshCursorPosition()

        XCTAssertEqual(
            manager.cursorPosition,
            NSEvent.mouseLocation,
            "The animation loop relies on this to track the cursor when no mouse events arrive"
        )
    }

    // MARK: - Screenshot Selection Suppression Tests

    func testScreenshotSelectionHidesSpotlightAndClickEffectsWhenCursorMovesWithoutEvents() {
        manager.cursorHighlightEnabled = true
        manager.spotlightDimmingEnabled = true
        manager.clickEffectsEnabled = true
        manager.screenshotSelectionDetector = { true }
        manager.mouseEventReceived(at: 10)

        manager.refreshCursorPosition(at: 10.5, location: NSPoint(x: 300, y: 200))

        XCTAssertTrue(manager.isScreenshotSelectionActive)
        XCTAssertEqual(manager.cursorPosition, NSPoint(x: 300, y: 200))
        XCTAssertFalse(manager.cursorHighlightAvailable)
        XCTAssertFalse(manager.shouldShowCursorHighlight)
        XCTAssertFalse(manager.shouldShowDimming)
        XCTAssertFalse(manager.isActive)
    }

    func testScreenshotSelectionIsNotCheckedWhileMouseEventsArrive() {
        var checks = 0
        manager.screenshotSelectionDetector = {
            checks += 1
            return true
        }
        manager.mouseEventReceived(at: 10)

        manager.refreshCursorPosition(at: 10.05, location: NSPoint(x: 300, y: 200))

        XCTAssertEqual(checks, 0, "A Cmd+Shift+5 recording keeps the selection window up but still delivers events")
        XCTAssertFalse(manager.isScreenshotSelectionActive)
    }

    func testScreenshotSelectionIsNotCheckedWhileCursorIsStill() {
        var checks = 0
        manager.screenshotSelectionDetector = {
            checks += 1
            return true
        }
        manager.cursorPosition = NSPoint(x: 300, y: 200)
        manager.mouseEventReceived(at: 10)

        manager.refreshCursorPosition(at: 11, location: NSPoint(x: 300, y: 200))

        XCTAssertEqual(checks, 0)
        XCTAssertFalse(manager.isScreenshotSelectionActive)
    }

    func testScreenshotSelectionChecksAreThrottled() {
        var checks = 0
        manager.screenshotSelectionDetector = {
            checks += 1
            return false
        }
        manager.mouseEventReceived(at: 10)

        manager.refreshCursorPosition(at: 10.5, location: NSPoint(x: 300, y: 200))
        manager.refreshCursorPosition(at: 10.6, location: NSPoint(x: 310, y: 200))
        XCTAssertEqual(checks, 1)

        manager.refreshCursorPosition(at: 10.5 + CursorHighlightManager.screenshotSelectionCheckInterval,
                                      location: NSPoint(x: 320, y: 200))
        XCTAssertEqual(checks, 2)
    }

    func testScreenshotSelectionCheckWaitsForMouseEventGapAfterCursorStops() {
        manager.cursorHighlightEnabled = true
        manager.spotlightDimmingEnabled = true
        manager.clickEffectsEnabled = true
        var checks = 0
        manager.screenshotSelectionDetector = {
            checks += 1
            return true
        }
        manager.mouseEventReceived(at: 10)
        let location = NSPoint(x: 300, y: 200)

        manager.refreshCursorPosition(at: 10.05, location: location)
        XCTAssertEqual(checks, 0)
        XCTAssertFalse(manager.isScreenshotSelectionActive)

        manager.refreshCursorPosition(at: 10.15, location: location)

        XCTAssertEqual(checks, 1)
        XCTAssertTrue(manager.isScreenshotSelectionActive)
        XCTAssertFalse(manager.shouldShowCursorHighlight)
        XCTAssertFalse(manager.shouldShowDimming)
        XCTAssertFalse(manager.isActive)
    }

    func testScreenshotSelectionCheckWaitsForThrottleAfterCursorStops() {
        var checks = 0
        manager.screenshotSelectionDetector = {
            checks += 1
            return checks > 1
        }
        manager.mouseEventReceived(at: 10)
        manager.refreshCursorPosition(at: 10.5, location: NSPoint(x: 300, y: 200))
        XCTAssertEqual(checks, 1)
        XCTAssertFalse(manager.isScreenshotSelectionActive)
        let location = NSPoint(x: 310, y: 200)

        manager.refreshCursorPosition(at: 10.6, location: location)
        XCTAssertEqual(checks, 1)

        manager.refreshCursorPosition(at: 10.8, location: location)

        XCTAssertEqual(checks, 2)
        XCTAssertTrue(manager.isScreenshotSelectionActive)
    }

    func testMouseEventCancelsPendingScreenshotSelectionCheck() {
        var checks = 0
        manager.screenshotSelectionDetector = {
            checks += 1
            return true
        }
        manager.mouseEventReceived(at: 10)
        let location = NSPoint(x: 300, y: 200)
        manager.refreshCursorPosition(at: 10.05, location: location)

        manager.mouseEventReceived(at: 10.06)
        manager.refreshCursorPosition(at: 10.2, location: location)

        XCTAssertEqual(checks, 0)
        XCTAssertFalse(manager.isScreenshotSelectionActive)
    }

    func testScreenshotSelectionCheckDoesNotRepeatWithoutNewMovement() {
        var checks = 0
        manager.screenshotSelectionDetector = {
            checks += 1
            return false
        }
        manager.mouseEventReceived(at: 10)
        let location = NSPoint(x: 300, y: 200)
        manager.refreshCursorPosition(at: 10.5, location: location)

        manager.refreshCursorPosition(at: 11, location: location)

        XCTAssertEqual(checks, 1)
        XCTAssertFalse(manager.isScreenshotSelectionActive)
    }

    func testMouseEventEndsScreenshotSelectionSuppression() {
        manager.cursorHighlightEnabled = true
        manager.screenshotSelectionDetector = { true }
        manager.mouseEventReceived(at: 10)
        manager.refreshCursorPosition(at: 10.5, location: NSPoint(x: 300, y: 200))
        XCTAssertTrue(manager.isScreenshotSelectionActive)

        manager.mouseEventReceived(at: 12)

        XCTAssertFalse(manager.isScreenshotSelectionActive)
        XCTAssertTrue(manager.shouldShowCursorHighlight)
    }

    func testScreenshotSelectionHidesActiveCursorInBothOverlayModes() throws {
        let appDelegate = MockAppDelegate()
        let screen = try XCTUnwrap(NSScreen.main)
        let overlayWindow = OverlayWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        appDelegate.overlayWindows[screen] = overlayWindow
        AppDelegate.shared = appDelegate
        defer { overlayWindow.close() }

        overlayWindow.orderFront(nil)
        try XCTSkipUnless(overlayWindow.isVisible, "Overlay window is not visible in this test environment")

        withExtendedLifetime(appDelegate) {
            manager.activeCursorStyle = .circle
            manager.screenshotSelectionDetector = { true }
            manager.mouseEventReceived(at: 10)
            manager.refreshCursorPosition(at: 10.5, location: NSPoint(x: 300, y: 200))

            for ignoresMouseEvents in [true, false] {
                overlayWindow.ignoresMouseEvents = ignoresMouseEvents
                XCTAssertFalse(
                    manager.shouldShowActiveCursorOnScreen(screen),
                    "The active cursor would be captured in the screenshot (ignoresMouseEvents: \(ignoresMouseEvents))"
                )
            }
            XCTAssertFalse(manager.needsAnimationLoop)
        }
    }

    // MARK: - Active Cursor Style Tests

    func testActiveCursorStyleDefaultsToNone() {
        XCTAssertEqual(manager.activeCursorStyle, .none, "activeCursorStyle should default to .none")
    }

    func testActiveCursorStylePersistsToUserDefaults() {
        manager.activeCursorStyle = .outline

        XCTAssertEqual(manager.activeCursorStyle, .outline, "activeCursorStyle should be updated")
        let persistedValue = testDefaults.settings[.activeCursorStyle]
        XCTAssertEqual(persistedValue, .outline, "activeCursorStyle should be persisted to UserDefaults")
    }

    // MARK: - Per-Screen Active Cursor Tests

    func testShouldShowActiveCursorOnScreenReturnsFalseWhenStyleIsNone() {
        manager.activeCursorStyle = .none

        // Even with a valid screen, should return false when style is .none
        if let screen = NSScreen.main {
            XCTAssertFalse(
                manager.shouldShowActiveCursorOnScreen(screen),
                "shouldShowActiveCursorOnScreen should return false when activeCursorStyle is .none"
            )
        }
    }

    func testShouldShowActiveCursorOnScreenReturnsFalseWhenNoOverlayOnScreen() {
        manager.activeCursorStyle = .outline

        // With no overlay windows set up, should return false
        if let screen = NSScreen.main {
            XCTAssertFalse(
                manager.shouldShowActiveCursorOnScreen(screen),
                "shouldShowActiveCursorOnScreen should return false when no overlay is active on screen"
            )
        }
    }

    // MARK: - System Cursor Scale Tests

    func testSystemCursorScaleReturnsValidValue() {
        // systemCursorScale reads from system accessibility settings
        // Valid range is 1.0 (default) to 4.0 (max)
        let scale = manager.systemCursorScale

        XCTAssertGreaterThanOrEqual(scale, 1.0, "systemCursorScale should be at least 1.0")
        XCTAssertLessThanOrEqual(scale, 4.0, "systemCursorScale should be at most 4.0")
    }

    // MARK: - Excluded Application Suppression Tests

    /// Verifies that the excluded applications list defaults to empty.
    func testExcludedAppBundleIDsDefaultsToEmpty() {
        XCTAssertTrue(
            manager.excludedAppBundleIDs.isEmpty,
            "excludedAppBundleIDs should default to an empty array"
        )
    }

    /// Verifies that changes to `excludedAppBundleIDs` persist correctly to `UserDefaults`.
    func testExcludedAppBundleIDsPersistsToUserDefaults() {
        let testList = ["com.utmapp.UTM", "org.blender.blender"]
        manager.excludedAppBundleIDs = testList

        XCTAssertEqual(manager.excludedAppBundleIDs, testList)
        XCTAssertEqual(
            testDefaults.settings[.hideCursorEffectsInApps],
            testList
        )

        manager.excludedAppBundleIDs = []
        XCTAssertTrue(manager.excludedAppBundleIDs.isEmpty)
        XCTAssertEqual(
            testDefaults.settings[.hideCursorEffectsInApps],
            []
        )
    }

    /// Verifies that `isExcluded(bundleID:in:)` performs case-insensitive matching and handles edge cases.
    func testIsExcludedMatching() {
        let exclusionList = ["com.utmapp.UTM", "org.blender.blender"]

        // Exact match
        XCTAssertTrue(CursorHighlightManager.isExcluded(bundleID: "com.utmapp.UTM", in: exclusionList))

        // Case-insensitive matches
        XCTAssertTrue(CursorHighlightManager.isExcluded(bundleID: "COM.UTMAPP.UTM", in: exclusionList))
        XCTAssertTrue(CursorHighlightManager.isExcluded(bundleID: "com.utmapp.utm", in: exclusionList))
        XCTAssertTrue(CursorHighlightManager.isExcluded(bundleID: "ORG.BLENDER.BLENDER", in: exclusionList))

        // Whitespace tolerance
        XCTAssertTrue(CursorHighlightManager.isExcluded(bundleID: "  com.utmapp.utm  ", in: exclusionList))

        // Non-matches
        XCTAssertFalse(CursorHighlightManager.isExcluded(bundleID: "com.apple.Safari", in: exclusionList))
        XCTAssertFalse(CursorHighlightManager.isExcluded(bundleID: "com.utmapp", in: exclusionList))

        // Empty list and nil/empty inputs
        XCTAssertFalse(CursorHighlightManager.isExcluded(bundleID: "com.utmapp.UTM", in: []))
        XCTAssertFalse(CursorHighlightManager.isExcluded(bundleID: nil, in: exclusionList))
        XCTAssertFalse(CursorHighlightManager.isExcluded(bundleID: "", in: exclusionList))
        XCTAssertFalse(CursorHighlightManager.isExcluded(bundleID: "   ", in: exclusionList))
    }

    /// Verifies that cursor effects are suppressed when an excluded application is active and no overlay is visible.
    func testSuppressionWhenExcludedAppActiveWithoutOverlay() {
        manager.cursorHighlightEnabled = true
        manager.clickEffectsEnabled = true
        manager.isExcludedAppActive = true

        XCTAssertTrue(
            manager.isSuppressedByExcludedApp,
            "Effects should be suppressed when an excluded app is active and no overlay is visible"
        )
        XCTAssertFalse(manager.cursorHighlightAvailable)
        XCTAssertFalse(manager.shouldShowCursorHighlight)
        XCTAssertFalse(manager.shouldShowDimming)
        XCTAssertFalse(manager.isActive)
        XCTAssertFalse(manager.shouldShowRing)

        // Switching out of excluded app restores spotlight and click effects
        manager.isExcludedAppActive = false
        XCTAssertFalse(manager.isSuppressedByExcludedApp)
        XCTAssertTrue(manager.cursorHighlightAvailable)
        XCTAssertTrue(manager.shouldShowCursorHighlight)
        XCTAssertTrue(manager.isActive)
    }

    /// Verifies that suppression still applies even when an overlay is active.
    func testSuppressionAppliesWhileOverlayIsActive() throws {
        let appDelegate = MockAppDelegate()
        let screen = try XCTUnwrap(NSScreen.main)
        let overlayWindow = OverlayWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        appDelegate.overlayWindows[screen] = overlayWindow
        AppDelegate.shared = appDelegate
        defer { overlayWindow.close() }

        overlayWindow.orderFront(nil)
        try XCTSkipUnless(overlayWindow.isVisible, "Overlay window is not visible in this test environment")

        withExtendedLifetime(appDelegate) {
            manager.cursorHighlightEnabled = true
            manager.clickEffectsEnabled = true
            manager.isExcludedAppActive = true

            XCTAssertTrue(
                manager.isSuppressedByExcludedApp,
                "Suppression should still apply while an overlay is active when an excluded app is focused"
            )
            XCTAssertFalse(manager.cursorHighlightAvailable)
            XCTAssertFalse(manager.isActive)
        }
    }

    /// Verifies that active cursor is hidden in always-on mode over an excluded app (click-through overlay),
    /// but remains visible during interactive drawing (overlay captures mouse) or over non-excluded apps.
    func testActiveCursorGatedOnClickThroughOverlayWhenExcludedAppActive() throws {
        let appDelegate = MockAppDelegate()
        let screen = try XCTUnwrap(NSScreen.main)
        let overlayWindow = OverlayWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        appDelegate.overlayWindows[screen] = overlayWindow
        AppDelegate.shared = appDelegate
        defer { overlayWindow.close() }

        overlayWindow.orderFront(nil)
        try XCTSkipUnless(overlayWindow.isVisible, "Overlay window is not visible in this test environment")

        withExtendedLifetime(appDelegate) {
            manager.activeCursorStyle = .circle
            manager.isExcludedAppActive = true

            // Click-through overlay (always-on mode): excluded app underneath can capture and pin cursor -> hide active cursor
            overlayWindow.ignoresMouseEvents = true
            XCTAssertFalse(
                manager.shouldShowActiveCursorOnScreen(screen),
                "Active cursor should be hidden when excluded app is active and overlay is click-through"
            )
            XCTAssertFalse(manager.shouldShowActiveCursorOnAnyScreen())

            // Non-click-through overlay (drawing mode): overlay owns mouse -> active cursor stays
            overlayWindow.ignoresMouseEvents = false
            XCTAssertTrue(
                manager.shouldShowActiveCursorOnScreen(screen),
                "Active cursor should be visible when overlay captures mouse events even if excluded app is active"
            )
            XCTAssertTrue(manager.shouldShowActiveCursorOnAnyScreen())

            // When excluded app is NOT active, active cursor shows in both modes
            manager.isExcludedAppActive = false
            overlayWindow.ignoresMouseEvents = true
            XCTAssertTrue(manager.shouldShowActiveCursorOnScreen(screen))
            overlayWindow.ignoresMouseEvents = false
            XCTAssertTrue(manager.shouldShowActiveCursorOnScreen(screen))
        }
    }

    /// Verifies trimming, deduplication, and self-bundle exclusion in addExcludedApps and removeExcludedApp.
    func testAddExcludedAppsTrimmingDedupeAndSelfExclusion() {
        let bundleID = Bundle.main.bundleIdentifier ?? ""

        manager.addExcludedApps(bundleIDs: [
            "  com.utmapp.UTM  ",
            "com.utmapp.utm",
            "",
            "   ",
            bundleID
        ])

        XCTAssertEqual(manager.excludedAppBundleIDs, ["com.utmapp.UTM"])

        // Adding more apps with deduplication
        manager.addExcludedApps(bundleIDs: ["org.blender.blender", "COM.UTMAPP.UTM"])
        XCTAssertEqual(manager.excludedAppBundleIDs, ["com.utmapp.UTM", "org.blender.blender"])

        // Removing case-insensitively
        manager.removeExcludedApp(bundleID: "com.utmapp.utm")
        XCTAssertEqual(manager.excludedAppBundleIDs, ["org.blender.blender"])

        manager.removeExcludedApp(bundleID: "ORG.BLENDER.BLENDER")
        XCTAssertTrue(manager.excludedAppBundleIDs.isEmpty)
    }
}
