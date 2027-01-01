import Cocoa

/// Cursor style options for active overlay indicator
enum ActiveCursorStyle: String, CaseIterable {
    case none = "none"
    case outline = "outline"
    case circle = "circle"
    case crosshair = "crosshair"

    var displayName: String {
        switch self {
        case .none: return "Default"
        case .outline: return "Outline"
        case .circle: return "Circle"
        case .crosshair: return "Crosshair"
        }
    }
}

/// Animation state when mouse is released - ring expands and fades
struct ReleaseAnimation {
    let center: NSPoint
    let startTime: CFTimeInterval
    let startSize: CGFloat
    let maxSize: CGFloat
    let duration: TimeInterval

    var isExpired: Bool {
        CACurrentMediaTime() - startTime >= duration
    }

    func progress(at time: CFTimeInterval = CACurrentMediaTime()) -> Double {
        let elapsed = time - startTime
        return min(elapsed / duration, 1.0)
    }
}

@MainActor
class CursorHighlightManager: @unchecked Sendable {
    static var shared = CursorHighlightManager()

    private let settings: SettingsStore

    var cursorPosition: NSPoint = .zero {
        didSet { if cursorPosition != oldValue { cursorMoveCount &+= 1 } }
    }
    /// Goes up each time `cursorPosition` changes, so a frame can tell the cursor moved even if
    /// it is back where the last frame left it.
    private(set) var cursorMoveCount = 0
    var isMouseDown: Bool = false
    var mouseDownTime: CFTimeInterval = 0
    var releaseAnimation: ReleaseAnimation?

    let appearDuration: TimeInterval = 0.15
    let releaseDuration: TimeInterval = 0.2

    // MARK: - Cached CGColors for Performance
    // These are updated when source colors change, avoiding per-frame allocations

    private(set) var effectColorCG: CGColor = NSColor.systemYellow.cgColor
    private(set) var effectColorStrokeCG: CGColor = NSColor.systemYellow.withAlphaComponent(0.8).cgColor
    private(set) var effectColorFillCG: CGColor = NSColor.systemYellow.withAlphaComponent(0.12).cgColor
    private(set) var effectColorSpotlightCG: CGColor = NSColor.systemYellow.withAlphaComponent(0.3).cgColor
    private(set) var annotationColorCG: CGColor = NSColor.systemRed.cgColor

    private func updateEffectColorCache(_ color: NSColor) {
        effectColorCG = color.cgColor
        effectColorStrokeCG = color.withAlphaComponent(0.8).cgColor
        effectColorFillCG = color.withAlphaComponent(0.12).cgColor
        effectColorSpotlightCG = color.withAlphaComponent(0.3).cgColor
    }

    private func updateAnnotationColorCache(_ color: NSColor) {
        annotationColorCG = color.cgColor
    }

    init(userDefaults: UserDefaults = SettingsStore.standard.defaults) {
        self.settings = SettingsStore(defaults: userDefaults)
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        self.isExcludedAppActive = Self.isExcluded(bundleID: frontmost, in: settings[.hideCursorEffectsInApps])
        // Initialize color caches from stored values
        updateEffectColorCache(effectColor)
        updateAnnotationColorCache(annotationColor)
        // Effects left on last time show at their set size on launch.
        dimmingEntrance = ClearAreaEntrance(isOn: isDimmingTurnedOn)
        spotlightEntrance = ClearAreaEntrance(isOn: isSpotlightTurnedOn)
        setupWorkspaceObservers()
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: - Click Effects Settings

    var clickEffectsEnabled: Bool {
        get { settings[.clickRippleEnabled] }
        set {
            settings[.clickRippleEnabled] = newValue
            notifyStateChanged()
        }
    }

    var effectColor: NSColor {
        get { settings[.clickRippleColor] }
        set {
            settings[.clickRippleColor] = newValue
            updateEffectColorCache(newValue)
            notifyStateChanged()
        }
    }

    var effectSize: CGFloat {
        get { settings[.clickRippleSize] }
        set {
            settings[.clickRippleSize] = newValue
            notifyStateChanged()
        }
    }

    /// Whether the cursor spotlight is on. Turning it on resets the dimming that comes with it
    /// to the `spotlightAutoDimEnabled` preference so dimming never surprises the user.
    /// Dimming turned on by itself stays on either way.
    var cursorHighlightEnabled: Bool {
        get { settings[.cursorHighlightEnabled] }
        set {
            let turningOn = newValue && !cursorHighlightEnabled
            settings[.cursorHighlightEnabled] = newValue
            if turningOn {
                settings[.spotlightDimmingEnabled] = spotlightAutoDimEnabled
            }
            notifyStateChanged()
        }
    }

    var spotlightRequiresOverlay: Bool {
        get { settings[.spotlightRequiresOverlay] }
        set {
            settings[.spotlightRequiresOverlay] = newValue
            notifyStateChanged()
        }
    }

    /// List of application bundle identifiers where cursor effects should be suppressed.
    var excludedAppBundleIDs: [String] {
        get { settings[.hideCursorEffectsInApps] }
        set {
            settings[.hideCursorEffectsInApps] = newValue
            updateExcludedAppState()
            notifyStateChanged()
        }
    }

    func addExcludedApps(bundleIDs: [String]) {
        var list = excludedAppBundleIDs
        for raw in bundleIDs {
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty,
                  id.caseInsensitiveCompare(Bundle.main.bundleIdentifier ?? "") != .orderedSame,
                  !Self.isExcluded(bundleID: id, in: list) else { continue }
            list.append(id)
        }
        excludedAppBundleIDs = list
    }

    func removeExcludedApp(bundleID: String) {
        excludedAppBundleIDs.removeAll { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    var spotlightSize: CGFloat {
        get { settings[.spotlightSize] }
        set {
            settings[.spotlightSize] = newValue
            notifyStateChanged()
        }
    }

    // MARK: - Resizing by Scrolling

    private var clearAreaScroll = ClearAreaScroll()
    /// Whether the latest trackpad gesture has resized the circle.
    private var isResizeGesture = false
    /// When to give the mouse back if the resize gesture goes quiet, or nil when none is going on.
    private var resizeGestureDeadline: CFTimeInterval?

    /// How long fingers can rest on the trackpad mid-resize before the gesture counts as over.
    static let restingResizeGap: CFTimeInterval = 1
    /// The same once the fingers lift. Momentum starts right away and arrives every frame.
    static let coastingResizeGap: CFTimeInterval = 0.2

    /// Times the gaps in a resize gesture. Tests replace it.
    var scrollClock: @MainActor () -> CFTimeInterval = { CACurrentMediaTime() }
    /// Reads the held modifier keys each animation frame. Tests replace it.
    var heldModifiers: @MainActor () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags }
    /// Reads the pressed mouse buttons each animation frame. Tests replace it.
    var pressedMouseButtons: @MainActor () -> Int = { NSEvent.pressedMouseButtons }

    /// Whether there is a circle on screen to resize. A click hides the spotlight only briefly,
    /// so it doesn't count as gone.
    var canResizeClearArea: Bool { cursorHighlightAvailable || shouldShowDimming }

    /// Whether the cursor window has to take the scroll wheel from the app below it: while the
    /// modifiers are held, and after that until the resize gesture ends, or its momentum would
    /// scroll the app. Never with a mouse button down, which would cut off a drag.
    var wantsClearAreaScroll: Bool {
        (ClearAreaScroll.matches(heldModifiers()) || isResizeGestureGoingOn)
            && canResizeClearArea && pressedMouseButtons() == 0
    }

    private var isResizeGestureGoingOn: Bool {
        resizeGestureDeadline.map { scrollClock() < $0 } ?? false
    }

    /// Follows the resize gesture to its end: the last of its momentum, or the lift when none
    /// comes. The deadline covers an end that never arrives, so the mouse is never held for long.
    private func trackResizeGesture(with event: NSEvent) {
        let isWheel = event.phase.isEmpty && event.momentumPhase.isEmpty
        let isOver = !event.momentumPhase.isDisjoint(with: [.ended, .cancelled])
        guard isResizeGesture, !isWheel, !isOver else {
            resizeGestureDeadline = nil
            return
        }
        let hasLifted = !event.momentumPhase.isEmpty || !event.phase.isDisjoint(with: [.ended, .cancelled])
        resizeGestureDeadline = scrollClock() + (hasLifted ? Self.coastingResizeGap : Self.restingResizeGap)
    }

    /// Resizes the spotlight and the clear area when `event` is a scroll with the resize modifiers
    /// held. Returns false for every other scroll, which the caller handles as usual.
    ///
    /// The rest of a resize gesture does nothing once a modifier is let go. Otherwise, with Command
    /// still held, its movement and momentum would change the stroke, font, or counter size.
    func resizeClearArea(with event: NSEvent) -> Bool {
        if !event.phase.isDisjoint(with: [.mayBegin, .began]) { isResizeGesture = false }
        defer { trackResizeGesture(with: event) }
        guard ClearAreaScroll.matches(event.modifierFlags), canResizeClearArea else {
            // A mouse wheel's events have no phase and belong to no gesture.
            return isResizeGesture && !(event.phase.isEmpty && event.momentumPhase.isEmpty)
        }
        // A flick's momentum would carry the size on after the fingers lift.
        guard event.momentumPhase.isEmpty else { return true }
        if !event.phase.isEmpty { isResizeGesture = true }
        let change = clearAreaScroll.change(
            deltaY: event.scrollingDeltaY,
            isPrecise: event.hasPreciseScrollingDeltas,
            startsGesture: event.phase.contains(.began))
        let size = ClearAreaScroll.resized(spotlightSize, by: change)
        if size != spotlightSize {
            spotlightSize = size
        }
        return true
    }

    // MARK: - Entrance Animation

    private var dimmingEntrance = ClearAreaEntrance(isOn: false)
    private var spotlightEntrance = ClearAreaEntrance(isOn: false)

    /// Times the entrance. Tests replace it to step through one.
    var entranceClock: @MainActor () -> CFTimeInterval = { CACurrentMediaTime() }

    /// The system's Reduce Motion setting. Tests replace it.
    var reducesMotion: @MainActor () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// How much larger than its set size the clear area is right now, 1 except just after dimming
    /// turns on.
    var dimmingScale: CGFloat { dimmingEntrance.scale(at: entranceClock()) }
    /// The same for the spotlight.
    var spotlightScale: CGFloat { spotlightEntrance.scale(at: entranceClock()) }

    // These leave out what hides the effects for a moment (a click, an excluded app, the
    // screenshot selection), so coming back from one doesn't replay the entrance.
    private var isDimmingTurnedOn: Bool { backgroundDimmingEnabled && overlayGateSatisfied }
    private var isSpotlightTurnedOn: Bool { cursorHighlightEnabled && overlayGateSatisfied }

    private var isChangingOverlays = false

    /// Runs `change`, which shows or hides overlays, and compares the effects only before and after
    /// it. Overlays that close and open again within it never hid the effects, so nothing narrows.
    /// Without `playsEntrance`, effects it does bring up show at their set size right away.
    func changeOverlays(playsEntrance: Bool = true, _ change: () -> Void) {
        isChangingOverlays = true
        change()
        isChangingOverlays = false
        updateEntrances(animates: playsEntrance && !reducesMotion())
        notifyStateChanged()
    }

    private func updateEntrances(animates: Bool) {
        guard !isChangingOverlays else { return }
        let time = entranceClock()
        dimmingEntrance.update(isOn: isDimmingTurnedOn, animates: animates, at: time)
        spotlightEntrance.update(isOn: isSpotlightTurnedOn, animates: animates, at: time)
    }

    // MARK: - Background Dimming Settings

    /// Whether the background is dimmed, by itself or along with the spotlight.
    ///
    /// Dimming turned on while the spotlight is on belongs to the spotlight and turns off with
    /// it. Dimming turned on while the spotlight is off stays on until it is turned off.
    var backgroundDimmingEnabled: Bool {
        get {
            settings[.backgroundDimmingEnabled] || (cursorHighlightEnabled && spotlightDimmingEnabled)
        }
        set {
            if !newValue {
                settings[.backgroundDimmingEnabled] = false
                settings[.spotlightDimmingEnabled] = false
            } else if cursorHighlightEnabled {
                settings[.spotlightDimmingEnabled] = true
            } else {
                settings[.backgroundDimmingEnabled] = true
            }
            notifyStateChanged()
        }
    }

    /// Whether the Toggle Background Dimming shortcut also turns the spotlight on.
    var dimmingShortcutShowsSpotlight: Bool {
        get { settings[.dimmingShortcutShowsSpotlight] }
        set {
            settings[.dimmingShortcutShowsSpotlight] = newValue
            notifyStateChanged()
        }
    }

    /// What the Toggle Background Dimming shortcut does. Never changes click effects, and turns
    /// the spotlight on only with `dimmingShortcutShowsSpotlight`.
    func toggleBackgroundDimmingFromShortcut() {
        let turningOn = !backgroundDimmingEnabled
        if turningOn && dimmingShortcutShowsSpotlight && !cursorHighlightEnabled {
            cursorHighlightEnabled = true
        }
        backgroundDimmingEnabled = turningOn
    }

    /// The dimming that comes with the spotlight. It has no effect while the spotlight is off.
    /// Use `backgroundDimmingEnabled` for whether the background is dimmed at all.
    var spotlightDimmingEnabled: Bool {
        get { settings[.spotlightDimmingEnabled] }
        set {
            settings[.spotlightDimmingEnabled] = newValue
            notifyStateChanged()
        }
    }

    /// When on, enabling the cursor spotlight also turns on background dimming.
    /// Dimming that comes with the spotlight otherwise starts off each time.
    var spotlightAutoDimEnabled: Bool {
        get { settings[.spotlightAutoDim] }
        set {
            settings[.spotlightAutoDim] = newValue
            notifyStateChanged()
        }
    }

    /// How dark the dimmed background gets, 0-1. Defaults to 0.5.
    var spotlightDimmingOpacity: CGFloat {
        get { settings[.spotlightDimmingOpacity] }
        set {
            settings[.spotlightDimmingOpacity] = newValue
            notifyStateChanged()
        }
    }

    // MARK: - Active Cursor Settings

    var activeCursorStyle: ActiveCursorStyle {
        get { settings[.activeCursorStyle] }
        set {
            settings[.activeCursorStyle] = newValue
            notifyStateChanged()
        }
    }

    var activeCursorSize: CGFloat {
        get { settings[.activeCursorSize] }
        set {
            settings[.activeCursorSize] = newValue
            notifyStateChanged()
        }
    }

    /// System cursor scale from Accessibility settings (1.0 = default, up to 4.0 = max)
    var systemCursorScale: CGFloat {
        SettingsStore.universalAccess?[.systemCursorScale] ?? SettingKey.systemCursorScale.defaultValue
    }

    /// Current annotation color (synced from AppDelegate)
    var annotationColor: NSColor = .systemRed {
        didSet {
            if oldValue != annotationColor {
                updateAnnotationColorCache(annotationColor)
                notifyStateChanged()
            }
        }
    }

    var holdRingStartSize: CGFloat { effectSize * 0.2 }
    var holdRingEndSize: CGFloat { effectSize * 0.65 }

    /// Animated ring size with ease-out curve
    var currentHoldRingSize: CGFloat {
        let elapsed = CACurrentMediaTime() - mouseDownTime
        let progress = min(elapsed / appearDuration, 1.0)
        let eased = 1.0 - pow(1.0 - progress, 3.0)
        return holdRingStartSize + (holdRingEndSize - holdRingStartSize) * eased
    }

    // MARK: - Computed State

    var isActive: Bool { clickEffectsEnabled && overlayGateSatisfied && !isSuppressed }

    var shouldShowRing: Bool { isActive && isMouseDown }

    /// Spotlight preference is on and its overlay gate is satisfied; ignores transient mouse-down suppression.
    /// The gate is deliberately global: any visible overlay keeps the spotlight following the cursor on every screen.
    var cursorHighlightAvailable: Bool {
        cursorHighlightEnabled && overlayGateSatisfied && !isSuppressed
    }

    private var isSuppressed: Bool { isSuppressedByExcludedApp || isScreenshotSelectionActive }

    var shouldShowCursorHighlight: Bool {
        cursorHighlightAvailable && !isMouseDown
    }

    /// Dimming needs no spotlight, and stays visible during clicks, unlike the glow which yields
    /// to the ring.
    var shouldShowDimming: Bool {
        backgroundDimmingEnabled && overlayGateSatisfied && !isSuppressed
    }

    var hasActiveAnimation: Bool {
        releaseAnimation.map { !$0.isExpired } ?? false
    }

    /// Whether the animation loop should continue running
    var needsAnimationLoop: Bool {
        shouldShowCursorHighlight || shouldShowDimming || shouldShowRing || hasActiveAnimation
            || shouldShowActiveCursorOnAnyScreen()
    }

    /// The frame of every display. Tests replace it to stand in for several displays.
    var displayFrames: @MainActor () -> [NSRect] = { NSScreen.screens.map(\.frame) }

    /// Whether `point` is on a display other than the one at `displayFrame`. False for a point on
    /// no display at all, such as the pointer in a display's top row, which `contains` leaves out.
    func isOnAnotherDisplay(_ point: NSPoint, than displayFrame: NSRect) -> Bool {
        !displayFrame.contains(point) && displayFrames().contains { $0.contains(point) }
    }

    /// Whether the cursor window on the display at `displayFrame` has to run the animation loop.
    /// Every effect follows the pointer, so only the pointer's display needs it, plus the display
    /// a release ring is still expanding on. With the pointer on no display, every window keeps
    /// it, so one is always left to notice where the pointer goes.
    func needsAnimationLoop(onDisplayFrame displayFrame: NSRect) -> Bool {
        guard needsAnimationLoop else { return false }
        if let releaseAnimation, !releaseAnimation.isExpired,
           !isOnAnotherDisplay(releaseAnimation.center, than: displayFrame) {
            return true
        }
        return !isOnAnotherDisplay(cursorPosition, than: displayFrame)
    }

    // MARK: - Per-Screen Active Cursor
    // Active cursor visibility is determined per-screen based on actual overlay window visibility.
    // This allows multiple monitors to have independent overlay states.

    /// Called when overlay visibility changes to trigger cursor updates
    func overlayVisibilityChanged() {
        notifyStateChanged()
    }

    func isOverlayActiveOnScreen(_ screen: NSScreen) -> Bool {
        AppDelegate.shared?.overlayWindows[screen]?.isVisible ?? false
    }

    /// Whether the overlay on `screen` takes the mouse, which Always-On Mode's doesn't.
    func isOverlayInteractiveOnScreen(_ screen: NSScreen) -> Bool {
        guard let overlay = AppDelegate.shared?.overlayWindows[screen] else { return false }
        return overlay.isVisible && !overlay.ignoresMouseEvents
    }

    func shouldShowActiveCursorOnScreen(_ screen: NSScreen) -> Bool {
        guard activeCursorStyle != .none,
              !isScreenshotSelectionActive,
              let overlay = AppDelegate.shared?.overlayWindows[screen],
              overlay.isVisible,
              // Capture Area's picker shows the system crosshair instead.
              !overlay.isRegionPickerOpen else { return false }
        // The always-on overlay is click-through, so an excluded app underneath can capture and pin the cursor.
        return !(isExcludedAppActive && overlay.ignoresMouseEvents)
    }

    func hasAnyActiveOverlay() -> Bool {
        AppDelegate.shared?.overlayWindows.values.contains { $0.isVisible } ?? false
    }

    /// "Only Show While Annotating" applies to the spotlight, dimming, and click effects.
    private var overlayGateSatisfied: Bool {
        !spotlightRequiresOverlay || hasAnyActiveOverlay()
    }

    func shouldShowActiveCursorOnAnyScreen() -> Bool {
        AppDelegate.shared?.overlayWindows.keys.contains { shouldShowActiveCursorOnScreen($0) } ?? false
    }

    /// Whether Capture Area's picker is open on any display.
    var isRegionPickerOpenOnAnyScreen: Bool {
        AppDelegate.shared?.overlayWindows.values.contains { $0.isRegionPickerOpen } ?? false
    }

    // MARK: - Excluded Applications Suppression

    /// Whether an excluded application currently has frontmost focus.
    var isExcludedAppActive: Bool = false {
        didSet {
            if oldValue != isExcludedAppActive {
                notifyStateChanged()
            }
        }
    }

    var isSuppressedByExcludedApp: Bool {
        isExcludedAppActive
    }

    /// Checks the current frontmost application and updates `isExcludedAppActive` accordingly.
    func updateExcludedAppState() {
        let frontApp = NSWorkspace.shared.frontmostApplication
        isExcludedAppActive = Self.isExcluded(bundleID: frontApp?.bundleIdentifier, in: excludedAppBundleIDs)
    }

    /// Registers notification observers to track active application switches across the workspace.
    private func setupWorkspaceObservers() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceDidActivateApplication),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    @objc private func workspaceDidActivateApplication(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
            as? NSRunningApplication else {
            return
        }
        isExcludedAppActive = Self.isExcluded(bundleID: app.bundleIdentifier, in: excludedAppBundleIDs)
    }

    /// Determines whether a bundle identifier matches any identifier in an exclusion list.
    /// Matching is case-insensitive.
    static func isExcluded(bundleID: String?, in list: [String]) -> Bool {
        guard let bundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty else {
            return false
        }
        return list.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    // MARK: - Screenshot Selection Suppression

    /// Whether the macOS screenshot selection owns the mouse. Every effect hides meanwhile so it
    /// stays out of the capture, the way the system cursor does.
    private(set) var isScreenshotSelectionActive = false {
        didSet {
            if oldValue != isScreenshotSelectionActive {
                notifyStateChanged()
            }
        }
    }

    /// Looks for the selection's window. Tests replace it to avoid reading the real window list.
    var screenshotSelectionDetector: @MainActor () -> Bool = ScreenshotSelection.isVisible

    /// Reads the pointer location each animation frame. Tests replace it to place the pointer.
    var pointerLocation: @MainActor () -> NSPoint = { NSEvent.mouseLocation }

    /// How long to wait after the last mouse event before checking unmonitored cursor movement.
    /// A Cmd+Shift+5 recording keeps the selection window up but still delivers mouse events.
    static let mouseEventGapForSelectionCheck: CFTimeInterval = 0.1
    /// Minimum time between window list checks, which cost about 1.5 ms each.
    static let screenshotSelectionCheckInterval: CFTimeInterval = 0.25

    private var lastMouseEventTime: CFTimeInterval = 0
    private var lastScreenshotSelectionCheckTime: CFTimeInterval = -.infinity
    private var screenshotSelectionCheckPending = false

    /// Records a mouse event from the monitors. The selection withholds mouse events, so the
    /// first one afterwards means it is over.
    func mouseEventReceived(at time: CFTimeInterval = CACurrentMediaTime()) {
        lastMouseEventTime = time
        screenshotSelectionCheckPending = false
        isScreenshotSelectionActive = false
    }

    /// Re-reads the cursor location each animation frame, since no mouse events arrive while
    /// another process owns input. When the cursor moves without events, checks whether that
    /// owner is the screenshot selection. Movement stays pending across the timing gates even
    /// if the cursor stops before the check can run.
    func refreshCursorPosition(
        at time: CFTimeInterval = CACurrentMediaTime(),
        location: NSPoint = NSEvent.mouseLocation
    ) {
        let moved = location != cursorPosition
        cursorPosition = location
        screenshotSelectionCheckPending = screenshotSelectionCheckPending || moved

        guard screenshotSelectionCheckPending, !isScreenshotSelectionActive,
              time - lastMouseEventTime >= Self.mouseEventGapForSelectionCheck,
              time - lastScreenshotSelectionCheckTime >= Self.screenshotSelectionCheckInterval
        else { return }
        lastScreenshotSelectionCheckTime = time
        screenshotSelectionCheckPending = false
        isScreenshotSelectionActive = screenshotSelectionDetector()
    }

    // MARK: - Release Animation

    func startReleaseAnimation() {
        guard isActive else { return }

        releaseAnimation = ReleaseAnimation(
            center: cursorPosition,
            startTime: CACurrentMediaTime(),
            startSize: currentHoldRingSize,
            maxSize: effectSize,
            duration: releaseDuration
        )
    }

    func cleanupExpiredAnimation() {
        if let animation = releaseAnimation, animation.isExpired {
            releaseAnimation = nil
        }
    }

    // MARK: - System Cursor Visibility

    private(set) var isCursorHidden = false

    func hideSystemCursor() {
        guard !isCursorHidden else { return }
        NSCursor.hide()
        isCursorHidden = true
    }

    func showSystemCursor() {
        guard isCursorHidden else { return }
        NSCursor.unhide()
        isCursorHidden = false
    }

    func updateCursorVisibility() {
        // Find which screen the cursor is on
        guard let currentScreen = NSScreen.screens.first(where: {
            $0.frame.contains(cursorPosition)
        }) else {
            showSystemCursor()
            return
        }

        // Only hide system cursor if cursor is on a screen with active overlay
        if shouldShowActiveCursorOnScreen(currentScreen) {
            hideSystemCursor()
        } else {
            showSystemCursor()
        }
    }

    // MARK: - Notifications

    private func notifyStateChanged() {
        updateEntrances(animates: !reducesMotion())
        NotificationCenter.default.post(name: .cursorHighlightStateChanged, object: nil)
    }
}

extension Notification.Name {
    static let cursorHighlightStateChanged = Notification.Name("CursorHighlightStateChangedNotification")
    static let cursorHighlightNeedsUpdate = Notification.Name("CursorHighlightNeedsUpdateNotification")
}
