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

    var cursorPosition: NSPoint = .zero
    var isMouseDown: Bool = false {
        didSet { buttonUpSeenAt = nil }
    }
    /// `NSEvent.buttonNumber` of the tracked press: 0 for the left button, 1 for the right.
    var pressedButtonNumber = 0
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

    /// Whether the cursor spotlight is on. Turning it on resets background dimming
    /// to the `spotlightAutoDimEnabled` preference so dimming never surprises the user.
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

    // MARK: - Background Dimming Settings

    /// Enables the spotlight if needed, then toggles dimming without changing click effects.
    func toggleSpotlightDimming() {
        if !cursorHighlightEnabled {
            cursorHighlightEnabled = true
            spotlightDimmingEnabled = true
        } else {
            spotlightDimmingEnabled.toggle()
        }
    }

    /// Whether the screen darkens around the spotlight, leaving a clear area at the cursor.
    var spotlightDimmingEnabled: Bool {
        get { settings[.spotlightDimmingEnabled] }
        set {
            settings[.spotlightDimmingEnabled] = newValue
            notifyStateChanged()
        }
    }

    /// When on, enabling the cursor spotlight also turns on background dimming.
    /// Dimming otherwise starts off each time the spotlight is enabled.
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

    /// Dimming stays visible during clicks, unlike the glow which yields to the ring.
    var shouldShowDimming: Bool {
        cursorHighlightAvailable && spotlightDimmingEnabled
    }

    var hasActiveAnimation: Bool {
        releaseAnimation.map { !$0.isExpired } ?? false
    }

    /// Whether a cursor window covering `screenFrame` has to be ordered in. The window is
    /// screen sized, and payment and Touch ID sheets treat any window over them as covering
    /// them, even a clear click-through one (#168), so it stays out while nothing draws.
    ///
    /// Spotlight, dimming, and the active cursor draw continuously. A click effect draws only
    /// while the mouse is down and during the release animation, on the display where it
    /// happens. While the user annotates, the window stays in with click effects on: ordering
    /// it out from under the pointer makes AppKit set the arrow, which would replace the
    /// tool's cursor after every stroke. Only the display being annotated keeps its window.
    func needsCursorWindow(onScreenFrame screenFrame: NSRect) -> Bool {
        if cursorHighlightAvailable || shouldShowActiveCursorOnAnyScreen() { return true }
        guard isActive else { return false }
        if hasInteractiveOverlay(onScreenFrame: screenFrame) { return true }
        if isMouseDown && screenFrame.contains(cursorPosition) { return true }
        if let animation = releaseAnimation, !animation.isExpired, screenFrame.contains(animation.center) {
            return true
        }
        return false
    }

    /// Whether the animation loop should continue running
    /// A tracked press keeps it running even when nothing draws for it, so `clearStalePress`
    /// can still end a press whose mouse-up was dropped.
    var needsAnimationLoop: Bool {
        shouldShowCursorHighlight || shouldShowDimming || shouldShowRing || hasActiveAnimation
            || shouldShowActiveCursorOnAnyScreen() || isMouseDown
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

    /// Whether an overlay the user is annotating on is visible on the display at `screenFrame`.
    /// An Always-On overlay is visible too, but it is click-through and the pointer belongs to
    /// the apps beneath it.
    func hasInteractiveOverlay(onScreenFrame screenFrame: NSRect) -> Bool {
        AppDelegate.shared?.overlayWindows.values.contains {
            $0.isVisible && !$0.ignoresMouseEvents && $0.frame.intersects(screenFrame)
        } ?? false
    }

    /// "Only Show While Annotating" applies to the whole cursor-highlight feature.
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

    /// Reads which mouse buttons are down, as `NSEvent.pressedMouseButtons` does. Tests replace
    /// it to hold or release a button.
    var pressedMouseButtons: @MainActor () -> Int = { NSEvent.pressedMouseButtons }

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

    // MARK: - Stale Press

    /// How long the tracked button may read as up before its mouse-up counts as dropped. The
    /// button state can change before the monitor delivers the event, so recovering at once
    /// would order the window out just before the mouse-up orders it back in for the ripple.
    static let stalePressGrace: CFTimeInterval = 0.1

    /// When the tracked button was first seen up during the current press.
    private var buttonUpSeenAt: CFTimeInterval?

    /// Ends a press whose mouse-up never reached the monitors, which macOS can drop (a
    /// synthesized one, for example). Without this the hold ring, and the screen-sized window
    /// drawing it, would stay up until the next click. Only the tracked button counts, so a
    /// held middle or side button doesn't keep the press alive. Called each animation frame.
    /// Returns whether it ended the press.
    /// `pressedButtons` and `time` default to `pressedMouseButtons()` and the current time,
    /// read only while a press is tracked: this runs every frame of every visible window.
    @discardableResult
    func clearStalePress(pressedButtons: Int? = nil, at time: CFTimeInterval? = nil) -> Bool {
        guard isMouseDown else { return false }
        let pressedButtons = pressedButtons ?? pressedMouseButtons()
        let time = time ?? CACurrentMediaTime()
        guard pressedButtons & (1 << pressedButtonNumber) == 0 else {
            buttonUpSeenAt = nil
            return false
        }
        guard let upSince = buttonUpSeenAt else {
            buttonUpSeenAt = time
            return false
        }
        guard time - upSince >= Self.stalePressGrace else { return false }
        releasePress()
        // Every display may have painted the ring, so each cursor window clears it.
        notifyStateChanged()
        return true
    }

    // MARK: - Release Animation

    /// Ends the tracked press with the release ripple. The mouse-up handler and stale-press
    /// recovery share it; once either has run there is no press, so the other does nothing.
    func releasePress() {
        guard isMouseDown else { return }
        startReleaseAnimation()
        isMouseDown = false
    }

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

    /// Every change that can turn click effects off comes through here: the setting, the
    /// overlay gate, an excluded app, the screenshot selection. With click effects off nothing
    /// draws a tracked press or its ripple, and its windows go out, so no animation frame would
    /// run stale-press recovery. A press left behind would come back as a phantom ring, and hide
    /// the spotlight meanwhile, so it ends here, and any ripple with it.
    private func notifyStateChanged() {
        if !isActive {
            isMouseDown = false
            releaseAnimation = nil
        }
        NotificationCenter.default.post(name: .cursorHighlightStateChanged, object: nil)
    }
}

extension Notification.Name {
    static let cursorHighlightStateChanged = Notification.Name("CursorHighlightStateChangedNotification")
    static let cursorHighlightNeedsUpdate = Notification.Name("CursorHighlightNeedsUpdateNotification")
}
