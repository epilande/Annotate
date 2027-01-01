import Cocoa

class CursorHighlightWindow: NSPanel {
    var highlightView: CursorHighlightView!

    var animationDisplayLink: CADisplayLink?

    /// What one animation frame shows. A frame equal to the last one drawn has nothing to change,
    /// so its layers are left alone.
    private struct EffectsFrame: Equatable {
        var cursorMoveCount: Int
        var showsSpotlight: Bool
        var showsDimming: Bool
        /// How much larger than their set size they are, 1 except just after they turn on.
        var spotlightScale: CGFloat
        var dimmingScale: CGFloat
        /// The ring's size, which grows for a moment after the press, or nil while it is hidden.
        var holdRingSize: CGFloat?
        /// How far the release ring has expanded, or nil once it is gone.
        var releaseProgress: Double?
        var showsActiveCursor: Bool
    }

    /// The last frame the running animation loop drew, or nil before its first.
    private var lastFrame: EffectsFrame?
    /// How many animation frames changed a layer. Tests read it to check that idle frames don't.
    private(set) var drawnFrameCount = 0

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
        lastFrame = nil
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
        // Nothing is left to notice the modifiers being released.
        ignoresMouseEvents = true
    }

    @objc private func updateAnimation(_: CADisplayLink) {
        advanceAnimation()
    }

    /// One animation frame: samples the cursor location, redraws the effects that changed since
    /// the last frame, and stops the loop once this display no longer needs it.
    ///
    /// The loop keeps sampling while the cursor is still, because no mouse events arrive over the
    /// overlay or while another process owns input.
    func advanceAnimation() {
        let manager = CursorHighlightManager.shared
        manager.refreshCursorPosition(location: manager.pointerLocation())

        let frame = currentFrame(of: manager)
        if frame != lastFrame {
            draw(frame, after: lastFrame)
            lastFrame = frame
        }
        if frame.releaseProgress != nil {
            manager.cleanupExpiredAnimation()
        }

        guard !manager.needsAnimationLoop(onDisplayFrame: displayFrame) else {
            updateScrollCapture()
            return
        }
        stopAnimationLoop()
        if manager.needsAnimationLoop {
            // The pointer went to another display, maybe with no mouse event to start that
            // display's loop, so hand the loop over.
            NotificationCenter.default.post(name: .cursorHighlightNeedsUpdate, object: nil)
        }
    }

    /// Takes the mouse while the resize modifiers are held and until the scroll that resized the
    /// circle stops coasting, so it doesn't also scroll the app below. An event monitor could see
    /// that scroll but not stop it.
    /// An interactive overlay gets the scroll itself, and may be drawing with Option held.
    private func updateScrollCapture() {
        let manager = CursorHighlightManager.shared
        // Without the loop nothing would give the mouse back, as on a display the pointer has left.
        let captures = animationDisplayLink != nil && manager.wantsClearAreaScroll
            && !(screen.map { manager.isOverlayInteractiveOnScreen($0) } ?? false)
        if ignoresMouseEvents == captures {
            ignoresMouseEvents = !captures
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if !CursorHighlightManager.shared.resizeClearArea(with: event) {
            super.scrollWheel(with: event)
        }
        // The app below gets its next scroll as soon as this one is over, not a frame later.
        updateScrollCapture()
    }

    private var displayFrame: NSRect { screen?.frame ?? frame }

    private func currentFrame(of manager: CursorHighlightManager) -> EffectsFrame {
        let release = manager.releaseAnimation.flatMap { $0.isExpired ? nil : $0 }
        return EffectsFrame(
            cursorMoveCount: manager.cursorMoveCount,
            showsSpotlight: manager.shouldShowCursorHighlight,
            showsDimming: manager.shouldShowDimming,
            spotlightScale: manager.spotlightScale,
            dimmingScale: manager.dimmingScale,
            holdRingSize: manager.shouldShowRing ? manager.currentHoldRingSize : nil,
            releaseProgress: release?.progress(),
            showsActiveCursor: screen.map { manager.shouldShowActiveCursorOnScreen($0) } ?? false
        )
    }

    /// Updates each effect that is visible and moved or changed, and each that just turned off,
    /// so its layer is hidden. The loop's first frame updates them all.
    private func draw(_ frame: EffectsFrame, after last: EffectsFrame?) {
        drawnFrameCount += 1
        guard let last else {
            updateLayers()
            return
        }
        let moved = frame.cursorMoveCount != last.cursorMoveCount
        let spotlightChanged = moved || frame.spotlightScale != last.spotlightScale
        if frame.showsSpotlight != last.showsSpotlight || (spotlightChanged && frame.showsSpotlight) {
            highlightView.updateSpotlightPosition()
        }
        let dimmingChanged = moved || frame.dimmingScale != last.dimmingScale
        if frame.showsDimming != last.showsDimming || (dimmingChanged && frame.showsDimming) {
            highlightView.updateDimming()
        }
        if frame.holdRingSize != last.holdRingSize || (moved && frame.holdRingSize != nil) {
            highlightView.updateHoldRingPosition()
        }
        if frame.releaseProgress != last.releaseProgress {
            highlightView.updateReleaseAnimation()
        }
        if frame.showsActiveCursor != last.showsActiveCursor || (moved && frame.showsActiveCursor) {
            highlightView.updateActiveCursor()
        }
    }

    /// Applies the current state of every effect.
    private func updateLayers() {
        highlightView.updateSpotlightPosition()
        highlightView.updateDimming()
        highlightView.updateHoldRingPosition()
        highlightView.updateReleaseAnimation()
        highlightView.updateActiveCursor()
    }

    // MARK: - Visibility

    /// Orders the window in or out based on which effects are enabled, applying
    /// the current spotlight/dimming/active cursor state immediately rather than waiting for a frame.
    func updateVisibility() {
        let manager = CursorHighlightManager.shared

        // Apply the current show/hide state immediately. CADisplayLink may not
        // fire until the next click, so toggling spotlight off cannot wait for a frame.
        updateLayers()

        let isNeeded = manager.isActive || manager.cursorHighlightAvailable || manager.shouldShowDimming
            || manager.shouldShowActiveCursorOnAnyScreen()
        // AppKit sets the arrow when the pointer leaves one of the app's windows, this
        // click-through one included, and ordering it out from under the pointer counts. While
        // Capture Area's picker is open nothing would put the crosshair back, so a window that
        // is in stays in until the picker closes. One that is out stays out, or closing the
        // picker would order it out again and replace the tool's cursor.
        if isNeeded || (isVisible && manager.isRegionPickerOpenOnAnyScreen) {
            orderFront(nil)
            if manager.needsAnimationLoop(onDisplayFrame: displayFrame) {
                startAnimationLoop()
            } else {
                stopAnimationLoop()
            }
        } else {
            orderOut(nil)
            stopAnimationLoop()
        }
    }
}
