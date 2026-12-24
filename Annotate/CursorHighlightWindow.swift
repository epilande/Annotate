import Cocoa

class CursorHighlightWindow: NSPanel {
    var highlightView: CursorHighlightView!

    var animationDisplayLink: CADisplayLink?

    // Track previous frame state to ensure update functions run one extra frame
    // when transitioning to inactive (needed to set layer opacity to 0)
    private var wasShowingSpotlight = false
    private var wasShowingDimming = false
    private var wasShowingRing = false
    private var wasShowingReleaseAnimation = false
    private var wasShowingActiveCursor = false

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: backingStoreType,
            defer: flag
        )

        configureWindow()
        setupHighlightView()
    }

    private func configureWindow() {
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        isRestorable = false
        // Swift owns the reference, so closing must not also release the window.
        isReleasedWhenClosed = false
        hidesOnDeactivate = false  // Stay visible even when app is hidden
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]

        // Window level above overlay window so cursor highlight is visible when annotating
        let levels = [
            CGWindowLevelForKey(.mainMenuWindow),
            CGWindowLevelForKey(.statusWindow),
            CGWindowLevelForKey(.popUpMenuWindow),
            CGWindowLevelForKey(.assistiveTechHighWindow),
            CGWindowLevelForKey(.screenSaverWindow),
        ]
        // OverlayWindow uses max + 1, so we use max + 2 to be above it
        let cursorLevel = levels.map { Int($0) }.max().map { $0 + 2 } ?? Int(CGWindowLevelForKey(.statusWindow)) + 2

        level = NSWindow.Level(rawValue: cursorLevel)
    }

    private func setupHighlightView() {
        highlightView = CursorHighlightView(frame: contentRect(forFrameRect: frame))
        highlightView.wantsLayer = true
        highlightView.autoresizingMask = [.width, .height]
        contentView = highlightView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // MARK: - Animation Loop

    func startAnimationLoop() {
        guard animationDisplayLink == nil else { return }
        let animationDisplayLink = displayLink(
            target: self,
            selector: #selector(updateAnimation(_:))
        )
        self.animationDisplayLink = animationDisplayLink
        animationDisplayLink.add(to: .current, forMode: .common)
    }

    func stopAnimationLoop() {
        animationDisplayLink?.invalidate()
        animationDisplayLink = nil
    }

    /// Per-frame update: samples the cursor location, then refreshes each effect that is
    /// visible, plus one extra frame after it turns off so its layer opacity can be zeroed.
    @objc private func updateAnimation(_: CADisplayLink) {
        let manager = CursorHighlightManager.shared
        manager.refreshCursorPosition(location: manager.pointerLocation())
        if manager.clearStalePress() {
            // The ring may have been painted before any frame marked it shown, so the
            // transition below would skip it. The ripple that replaced it is drawn below.
            highlightView.updateHoldRingPosition()
        }

        // Only call update functions for active features (or when transitioning to inactive to hide)
        let showingSpotlight = manager.shouldShowCursorHighlight
        if showingSpotlight || wasShowingSpotlight {
            highlightView.updateSpotlightPosition()
        }
        wasShowingSpotlight = showingSpotlight

        let showingDimming = manager.shouldShowDimming
        if showingDimming || wasShowingDimming {
            highlightView.updateDimming()
        }
        wasShowingDimming = showingDimming

        let showingRing = manager.shouldShowRing
        if showingRing || wasShowingRing {
            highlightView.updateHoldRingPosition()
        }
        wasShowingRing = showingRing

        let showingReleaseAnimation = manager.hasActiveAnimation
        if showingReleaseAnimation || wasShowingReleaseAnimation {
            highlightView.updateReleaseAnimation()
        }
        if showingReleaseAnimation {
            manager.cleanupExpiredAnimation()
        }
        wasShowingReleaseAnimation = showingReleaseAnimation

        let showingActiveCursor = manager.shouldShowActiveCursorOnAnyScreen()
        if showingActiveCursor || wasShowingActiveCursor {
            highlightView.updateActiveCursor()
        }
        wasShowingActiveCursor = showingActiveCursor

        // Nothing left to draw on this display, such as a finished ripple or a drag that
        // carried the ring to another display: the window goes now, whatever the other
        // displays are still drawing. It is cleared first so the next click doesn't show a
        // stale ring. Capture Area's picker keeps it in, as in `updateVisibility()`.
        if !isNeeded && !manager.isRegionPickerOpenOnAnyScreen {
            stopAnimationLoop()
            updateLayers()
            orderOut(nil)
            // The press moved to another display with no mouse event to order that display's
            // window in, such as a pointer warp. Hand it off, so the ring follows and an
            // animation frame keeps running stale-press recovery.
            if manager.isMouseDown {
                NotificationCenter.default.post(name: .cursorHighlightNeedsUpdate, object: nil)
            }
        } else if !manager.needsAnimationLoop {
            stopAnimationLoop()
        }
    }

    // MARK: - Visibility

    /// Whether this window has something to draw, or must stay in. See
    /// `CursorHighlightManager.needsCursorWindow(onScreenFrame:)`. The window's frame is its screen's.
    var isNeeded: Bool {
        CursorHighlightManager.shared.needsCursorWindow(onScreenFrame: frame)
    }

    /// Orders the window in or out based on what the effects need to draw right now, applying
    /// the current state of every layer immediately rather than waiting for a frame.
    func updateVisibility() {
        let manager = CursorHighlightManager.shared

        // AppKit sets the arrow when the pointer leaves one of the app's windows, this
        // click-through one included, and ordering it out from under the pointer counts. While
        // Capture Area's picker is open nothing would put the crosshair back, so a window that
        // is in stays in until the picker closes. One that is out stays out, or closing the
        // picker would order it out again and replace the tool's cursor.
        if isNeeded || (isVisible && manager.isRegionPickerOpenOnAnyScreen) {
            // Order in before the display link starts, since the link only ticks for a window
            // on screen. The window was cleared when it went out, so ordering it in first shows
            // nothing stale, and the layers below land in the same commit.
            orderFront(nil)
            updateLayers()
            startAnimationLoop()
        } else {
            updateLayers()
            orderOut(nil)
            stopAnimationLoop()
        }
    }

    /// Starts drawing an effect that just began, such as a click, ordering the window in first
    /// if it was out because nothing was drawing.
    func startEffects() {
        if isVisible {
            startAnimationLoop()
        } else if isNeeded {
            updateVisibility()
        }
    }

    /// Applies the current show/hide state of every effect. CADisplayLink may not fire until
    /// the next click, so turning an effect off cannot wait for a frame.
    private func updateLayers() {
        highlightView.updateSpotlightPosition()
        highlightView.updateDimming()
        highlightView.updateHoldRingPosition()
        highlightView.updateReleaseAnimation()
        highlightView.updateActiveCursor()
    }
}
