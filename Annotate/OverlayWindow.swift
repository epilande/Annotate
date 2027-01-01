import Cocoa
import SwiftUI

class OverlayWindow: NSPanel {
    var overlayView: OverlayView!
    var boardView: BoardView!

    var anchorPoint: NSPoint = .zero
    private var isOptionCurrentlyPressed = false
    private var wasOptionPressedOnMouseDown = false
    private var isCenterModeActive = false

    // Shift key state tracking for straight line constraint
    private var isShiftCurrentlyPressed = false
    private var wasShiftPressedOnMouseDown = false
    private var isShiftConstraintActive = false
    /// Whether the current press started on a resize handle, even once that resize has ended.
    private var pressGrabbedHandle = false

    var fadeTimer: Timer?
    let fadeInterval: TimeInterval = 1.0 / 60.0
    
    // Track the current feedback view to remove it when a new one appears
    private(set) var currentFeedbackView: NSView?
    private var feedbackRemovalTask: DispatchWorkItem?
    private enum QuickPickerInteraction {
        case waitingForRelease(key: String, openedAt: CFTimeInterval, moved: Bool, holdActive: Bool)
        case open(key: String)
    }

    private static let quickPickerHoldDuration: CFTimeInterval = 0.25
    private var quickPicker: QuickPickerView?
    private var quickPickerInteraction: QuickPickerInteraction?
    private var quickPickerActivationKeyCode: UInt16?
    private var quickPickerHoldTask: DispatchWorkItem?
    private var quickPickerMoveMonitor: Any?
    private var quickPickerInitialMouseLocation: NSPoint?
    private var acceptedMouseMovedBeforePicker = false
    private var pickerCommitInFlight = false
    /// True when the picker consumed this mouse-down, so the matching up must not commit geometry.
    private var pickerConsumedMouseDown = false
    private var mouseCoalescingSnapshot: Bool?
    /// Capture Area's picker while it is open. See `beginRegionPicker(onPick:)`.
    private(set) var regionPicker: RegionPicker?
    private var regionPickerDismissHandler: (() -> Void)?
    // Latched at mouseDown: currentTool can change mid-drag via tool shortcuts
    private var activeFreehandTool: ToolType?
    private var activeShapeTool: ToolType?
    
    private(set) var toolbarPanel: ToolbarPanel?
    let toolbarModel = ToolbarModel()

    /// Opens the status menu if a press at a screen point lands on the status item, and returns
    /// whether it did. The overlay covers the menu bar, so the item can't get the press (#122).
    /// Tests replace it so no real menu opens.
    var statusItemPressHandler: (NSPoint) -> Bool = { point in
        AppDelegate.shared?.openStatusMenu(forPressAt: point) ?? false
    }
    /// True from a press that opened the status menu until its release, so the rest of that
    /// press never reaches the drawing handlers.
    private var isStatusItemPressActive = false

    // Create undo manager for this window
    private let _undoManager = UndoManager()
    
    override var undoManager: UndoManager? {
        return _undoManager
    }

    var currentColor: NSColor {
        get { overlayView.currentColor }
        set { overlayView.currentColor = newValue }
    }

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        let windowRect = NSRect(
            x: contentRect.origin.x,
            y: contentRect.origin.y,
            width: contentRect.width,
            height: contentRect.height
        )

        super.init(
            contentRect: windowRect,
            styleMask: style.union([.nonactivatingPanel]),
            backing: backingStoreType,
            defer: flag)

        configureWindowLevel()
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.isRestorable = false
        // Stated explicitly rather than left to the panel default, because closing an overlay is
        // now a normal part of a display being unplugged and the reference must survive it.
        self.isReleasedWhenClosed = false
        self.collectionBehavior = [.canJoinAllSpaces, .transient]
        self.setFrame(windowRect, display: true)

        let containerView = NSView(frame: NSRect(origin: .zero, size: windowRect.size))

        let boardFrame = NSRect(
            x: 0,
            y: 0,
            width: windowRect.width,
            height: windowRect.height
        )
        boardView = BoardView(frame: boardFrame)
        // Both views follow the window when a display change resizes it.
        boardView.autoresizingMask = [.width, .height]
        boardView.isHidden = !BoardManager.shared.isEnabled
        containerView.addSubview(boardView)

        overlayView = OverlayView(frame: containerView.bounds)
        overlayView.currentColor = overlayView.palette.selectedColor
        // Layer-backed views ignore setNeedsDisplay(_ dirtyRect:). Keep this view un-layered
        // so native-rate freehand can invalidate a padded segment instead of the full overlay.
        overlayView.wantsLayer = false
        overlayView.autoresizingMask = [.width, .height]
        containerView.addSubview(overlayView)

        self.contentView = containerView
        installToolbar()
    }

    private func installToolbar() {
        let panel = ToolbarPanel(overlay: self, model: toolbarModel) { [weak self] action in
            self?.performToolbarAction(action)
        }
        toolbarPanel = panel
        // Seed the model before the bar is placed: the chips carry the user's shortcut keycaps,
        // and a later width change would otherwise slide the restored position sideways.
        // `refreshToolbarShortcuts` measures the bar, and attaching it restores the saved
        // position, so the size is known by the time the placement runs.
        refreshToolbar()
        toolbarModel.showsShortcuts = pickerSettings[.toolbarShowsShortcuts]
        toolbarModel.layout = pickerSettings[.toolbarLayout]
        refreshToolbarShortcuts()
        updateToolbarVisibility()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(toolbarShortcutsDidChange),
            name: .shortcutsDidChange,
            object: nil
        )
    }

    @objc private func toolbarShortcutsDidChange() {
        refreshToolbarShortcuts()
    }

    func refreshToolbarShortcuts() {
        toolbarModel.shortcuts = ShortcutManager.shared.allShortcuts
        // A longer keycap widens the chips, so the bar has to be re-measured or it clips.
        toolbarPanel?.fitToContent()
    }

    /// Picks up the toolbar's keycap visibility and layout from settings. A new layout puts
    /// the bar where the user last left that layout, since the old spot was for another shape.
    func refreshToolbarAppearance() {
        let showsShortcuts = pickerSettings[.toolbarShowsShortcuts]
        let layout = pickerSettings[.toolbarLayout]
        let layoutChanged = toolbarModel.layout != layout
        guard toolbarModel.showsShortcuts != showsShortcuts || layoutChanged else { return }
        toolbarModel.showsShortcuts = showsShortcuts
        toolbarModel.layout = layout
        toolbarPanel?.fitToContent()
        guard let panel = toolbarPanel, panel.isAttached else { return }
        guard layoutChanged else {
            // Re-measuring kept the bar centered on its old spot, so a parked bar's saved
            // offset now points half the width change away and the next show would jump.
            panel.resavePositionIfParked()
            return
        }
        cancelQuickPicker()
        panel.restoreSavedPosition()
    }

    func refreshToolbar() {
        guard overlayView != nil else { return }
        // No re-measure here: a shape chip reserves room for both versions' keycaps, so a tool
        // change never resizes the bar, and `fitToContent` remounts the whole bar, which flashes.
        if toolbarModel.activeTool != overlayView.currentTool {
            toolbarModel.activeTool = overlayView.currentTool
        }
        if toolbarModel.currentColor != overlayView.currentColor {
            toolbarModel.currentColor = overlayView.currentColor
        }
        if toolbarModel.currentWidth != overlayView.currentLineWidth {
            toolbarModel.currentWidth = overlayView.currentLineWidth
        }
        if toolbarModel.fadeMode != overlayView.fadeMode {
            toolbarModel.fadeMode = overlayView.fadeMode
        }
    }

    func updateToolbarVisibility() {
        guard let panel = toolbarPanel else { return }
        let oldFeedbackPadding = feedbackBottomPadding
        let persisted = pickerSettings[.toolbarVisible]
        // Always-On is a read-only, click-through overlay, so it carries no toolbar. Hiding is
        // a detach rather than a hidden view: a parent that ignores mouse events does not make
        // its children click-through, so the bar has to leave the window group entirely.
        let visible = persisted && overlayView?.isReadOnlyMode != true
        let changed = panel.isAttached != visible
        if visible {
            panel.attach(to: self)
        } else {
            panel.detach()
        }
        if changed {
            cancelQuickPicker()
            if let feedback = currentFeedbackView {
                feedback.setFrameOrigin(
                    NSPoint(
                        x: feedback.frame.origin.x,
                        y: feedback.frame.origin.y + feedbackBottomPadding - oldFeedbackPadding
                    )
                )
            }
        }
    }

    /// The bar's frame in overlay-window coordinates, which the overlay view shares, or `.zero`
    /// while the bar is hidden. Single source of truth for everything that has to stay clear
    /// of the bar now that the user can park it anywhere.
    var toolbarFrame: NSRect {
        guard let panel = toolbarPanel, panel.isAttached else { return .zero }
        return NSRect(
            origin: NSPoint(x: panel.frame.minX - frame.minX, y: panel.frame.minY - frame.minY),
            size: panel.frame.size)
    }

    /// The strip along the bottom of the overlay that the tool-feedback pill occupies: it sits
    /// 20 pt off the bottom edge, its tallest form is 80 pt tall, and a pill that carries a line
    /// preview is lifted by half that line's width on top of that.
    static let feedbackBandTop: CGFloat = 20 + 80 + (QuickPickerView.widthOptions.max() ?? 0) / 2

    /// How far the feedback pill has to be lifted to clear the bar. The bar only pushes it up
    /// while it actually sits in the band the pill uses; parked anywhere else it costs nothing.
    var toolbarClearance: CGFloat {
        let bar = toolbarFrame
        guard !bar.isEmpty, bar.minY < Self.feedbackBandTop else { return 0 }
        return bar.maxY
    }

    var feedbackBottomPadding: CGFloat {
        toolbarClearance > 0 ? toolbarClearance + 8 : 20
    }

    /// The largest slab of `bounds` left over once the bar is taken out of it, so a picker
    /// placed inside it clears the bar wherever the user parked it. Slabs a picker of `size`
    /// fits in win over larger ones it does not: a column parked mid-screen leaves tall side
    /// slabs narrower than the width picker, which would push it back over the bar. Falls back
    /// to the full bounds when the two do not overlap or nothing usable remains.
    static func placementBounds(
        _ bounds: NSRect,
        clearing bar: NSRect,
        gap: CGFloat,
        fitting size: NSSize
    ) -> NSRect {
        guard !bar.isEmpty, bounds.intersects(bar) else { return bounds }
        let slabs = [
            NSRect(
                x: bounds.minX, y: bar.maxY + gap,
                width: bounds.width, height: bounds.maxY - bar.maxY - gap),
            NSRect(
                x: bounds.minX, y: bounds.minY,
                width: bounds.width, height: bar.minY - gap - bounds.minY),
            NSRect(
                x: bar.maxX + gap, y: bounds.minY,
                width: bounds.maxX - bar.maxX - gap, height: bounds.height),
            NSRect(
                x: bounds.minX, y: bounds.minY,
                width: bar.minX - gap - bounds.minX, height: bounds.height),
        ]
        // Measured through `size`, not `width`/`height`: those are standardized, so a slab the
        // bar left no room for reports its negative extent as a positive one and wins on area.
        let usable = slabs.filter { $0.size.width > 0 && $0.size.height > 0 }
        let inset = QuickPickerView.boundsInset * 2
        let roomy = usable.filter { $0.width - inset >= size.width && $0.height - inset >= size.height }
        let candidates = roomy.isEmpty ? usable : roomy
        return candidates.max { $0.width * $0.height < $1.width * $1.height } ?? bounds
    }

    /// The display this overlay covers. `NSWindow.screen` is nil while the window is off
    /// screen, so fall back to the display its frame overlaps.
    var hostScreen: NSScreen? {
        screen ?? NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main
    }

    func performToolbarAction(_ action: ToolbarAction) {
        // The bar is a panel of its own, so a click on it never reaches the canvas that used to
        // dismiss an open picker. Close it here, or the picker actions below are refused and a
        // stale picker stays on screen behind the bar.
        cancelQuickPicker()
        // Clear All commits the label itself, keeping it out of the undo history.
        if case .clearAll = action {} else if let activeField = overlayView.activeTextField {
            overlayView.finalizeTextAnnotation(activeField)
        }
        switch action {
        case .tool(let tool):
            AppDelegate.shared?.switchTool(to: tool)
        case .colorPicker:
            beginQuickPicker(.color, anchor: toolbarActionAnchor)
        case .widthPicker:
            beginQuickPicker(.width, anchor: toolbarActionAnchor)
        case .toggleFade:
            AppDelegate.shared?.toggleFadeMode(nil)
        case .deleteLast:
            overlayView.deleteLastItem()
        case .clearAll:
            performClearAll()
        case .undo:
            overlayView.undo()
        }
    }

    /// Returns whether there was anything to clear. Pass `playsSound: false` when clearing
    /// several overlays at once so the sound plays once.
    @discardableResult
    func performClearAll(playsSound: Bool = true) -> Bool {
        // Commit the label being typed so Clear's undo snapshot holds its current text.
        // Committing registers an undo step of its own, and in the same event the two would
        // share one undo group, so one Undo would bring the label back and take it away again.
        // An edit that empties its label removes it instead, and that removal stays undoable:
        // the snapshot no longer holds the label, so it's the only way Undo can restore it.
        if let activeField = overlayView.activeTextField {
            let removesLabel = activeField.stringValue
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !removesLabel { undoManager?.disableUndoRegistration() }
            overlayView.finalizeTextAnnotation(activeField)
            if !removesLabel { undoManager?.enableUndoRegistration() }
        }
        // Clear first so ending a redaction drag finds nothing left to sample and lets
        // the snapshot go. The live shape is dropped even on an empty canvas.
        let cleared = overlayView.clearAll()
        discardLiveDrawing()
        if cleared && playsSound {
            SoundPlayer.shared.playClearAll()
        }
        return cleared
    }

    /// Clears every window in `windows` without a sound and returns whether any had something to
    /// clear. When several did, one Undo or Redo on any of them steps them all (`LinkedClear`).
    static func performClearAll(on windows: [OverlayWindow]) -> Bool {
        var cleared: [OverlayView] = []
        for window in windows where window.performClearAll(playsSound: false) {
            cleared.append(window.overlayView)
        }
        LinkedClear.link(cleared)
        return !cleared.isEmpty
    }

    private var toolbarActionAnchor: NSPoint {
        let windowPoint = convertPoint(fromScreen: NSEvent.mouseLocation)
        return overlayView.convert(windowPoint, from: nil)
    }

    deinit {
        if let snapshot = mouseCoalescingSnapshot {
            NSEvent.isMouseCoalescingEnabled = snapshot
        }
    }

    override func orderOut(_ sender: Any?) {
        cancelQuickPicker()
        cancelRegionPicker()
        restoreMouseCoalescing()
        // Hiding mid-drag loses the mouse-up, and a resize left live would follow the next Shift.
        overlayView.endResize()
        overlayView.discardRedactionSamples()
        super.orderOut(sender)
    }

    /// Orders the overlay out only to stop being the key window, before the caller orders it front
    /// again: a window that stays on screen stays key, even once it can't become key. Unlike
    /// `orderOut(_:)`, keeps the redactions' samples, since the overlay isn't going away.
    func releaseKeyboard() {
        super.orderOut(nil)
    }

    /// The overlay is resized on every show and whenever the display layout changes. AppKit
    /// moves the toolbar panel with its parent, so the bar only needs the width it may occupy
    /// and its clamp refreshed against the new frame.
    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool) {
        guard let panel = toolbarPanel else {
            super.setFrame(frameRect, display: displayFlag)
            return
        }
        panel.aroundOverlayFrameChange {
            super.setFrame(frameRect, display: displayFlag)
        }
    }

    override func close() {
        // The fade timer retains the window, and the observer would keep re-measuring a toolbar
        // nobody sees, so a closed overlay has to drop both or it lives for the rest of the process.
        NotificationCenter.default.removeObserver(self, name: .shortcutsDidChange, object: nil)
        toolbarPanel?.tearDown()
        toolbarPanel = nil
        // After the toolbar goes, so the picker has no bar to put back, and before the fade
        // loop stops, since closing the picker lets the fade run again.
        cancelRegionPicker()
        stopFadeLoop()
        super.close()
    }

    override func resignKey() {
        cancelQuickPicker()
        cancelRegionPicker()
        restoreMouseCoalescing()
        if overlayView.isResizingShape { overlayView.endResize() }
        super.resignKey()
    }

    /// Resting level: above every system window, so the overlay covers full screen apps,
    /// the menu bar, and pop-up menus.
    static let elevatedLevel: NSWindow.Level = {
        let levels = [
            CGWindowLevelForKey(.mainMenuWindow),
            CGWindowLevelForKey(.statusWindow),
            CGWindowLevelForKey(.popUpMenuWindow),
            CGWindowLevelForKey(.assistiveTechHighWindow),
            CGWindowLevelForKey(.screenSaverWindow)
        ]

        let maxLevel = levels.map { Int($0) + 1 }.max() ?? Int(CGWindowLevelForKey(.statusWindow)) + 1
        return NSWindow.Level(rawValue: maxLevel)
    }()

    /// Level used while the status item menu is open. Menus draw at the pop-up menu level, so
    /// one below it lets the menu show on top while the overlay still covers the menu bar.
    static let menuOpenLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) - 1)

    private func configureWindowLevel() {
        level = Self.elevatedLevel
    }

    /// Drops the overlay and its toolbar below pop-up menus while the status item menu is open
    /// (#122), and restores the elevated level when it closes.
    func setYieldsToMenus(_ yields: Bool) {
        level = yields ? Self.menuOpenLevel : Self.elevatedLevel
        toolbarPanel?.level = level
    }

    /// Schedules the fade's next tick, replacing one that would come too late. While something is
    /// fading the timer repeats every `fadeInterval`. While everything is still in its hold,
    /// nothing changes on screen, so it fires once, when the first hold ends. With nothing left
    /// to fade it also fires once, to drop a label that expired while it was being dragged,
    /// resized or edited.
    func startFadeLoop() {
        // A frozen fade draws the same frame every tick.
        guard let overlayView, !overlayView.isFadeFrozen else { return }
        let wait = overlayView.timeUntilNextFadeChange()
        let isFading = wait.map { $0 < fadeInterval } ?? false
        // Only a repeating timer has an interval. One that is already ticking keeps its rhythm.
        if isFading, let fadeTimer, fadeTimer.isValid, fadeTimer.timeInterval > 0 { return }
        stopFadeLoop()
        fadeTimer = Timer.scheduledTimer(
            timeInterval: max(wait ?? 0, fadeInterval),
            target: self,
            selector: #selector(updateFade),
            userInfo: nil,
            repeats: isFading
        )
    }

    func stopFadeLoop() {
        fadeTimer?.invalidate()
        fadeTimer = nil
    }

    @objc func updateFade() {
        overlayView.advanceFade()

        // Wait for the next change, or stop if nothing is left to fade
        if overlayView.isAnythingFading() {
            startFadeLoop()
        } else {
            stopFadeLoop()
        }
    }

    /// Always-On overlays are read-only, so they never take the keyboard from the user's app, even
    /// when AppKit looks for another window to make key, as when Settings closes.
    override var canBecomeKey: Bool { overlayView?.isReadOnlyMode != true }

    override var canBecomeMain: Bool { false }

    var isQuickPickerOpen: Bool { quickPicker != nil }

    override func sendEvent(_ event: NSEvent) {
        if routeOverlayMouseEvent(event) {
            return
        }

        switch (event.type, KeyChord(event: event)) {
        case (.keyDown, let chord?) where regionPicker != nil, (.keyUp, let chord?) where regionPicker != nil:
            if event.type == .keyDown {
                regionPicker?.handleKey(chord)
            }
            return
        case (.keyDown, let chord?):
            if quickPicker != nil {
                _ = handleQuickPickerKeyDown(chord)
                return
            }
            if handleOverlayShortcut(chord) {
                return
            }
            if isEditingAnnotationText, deliverKeyToAnnotationField(chord) {
                return
            }
        case (.keyUp, let chord?):
            if quickPicker != nil {
                _ = handleQuickPickerKeyUp(chord)
                return
            }
            if isEditingAnnotationText {
                super.sendEvent(event)
                return
            }
            if handleQuickPickerKeyUp(chord) {
                return
            }
        default:
            break
        }

        super.sendEvent(event)
    }

    /// Canvas mouse goes through OverlayWindow's drawing handlers even when AppKit
    /// would drop a synthetic or non-key event. Clicks on the annotation field still
    /// take the normal first-responder path. While a picker is open, leftover mouse-up
    /// restores coalescing and must not commit geometry. The toolbar is a separate panel,
    /// so its clicks never reach this window at all.
    private func routeOverlayMouseEvent(_ event: NSEvent) -> Bool {
        // The picker sets its crosshair again on every pointer event, moves included.
        if event.type == .mouseMoved, let regionPicker {
            regionPicker.handleMouseEvent(event)
            return true
        }

        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            break
        case .scrollWheel:
            return quickPicker != nil || regionPicker != nil
        default:
            return false
        }

        // Read-only (Always-On) mode owns no mouse input: swallow so a synthetic or
        // stray event can never reach the drawing handlers.
        if overlayView.isReadOnlyMode {
            return true
        }

        // Capture Area's picker owns every press, including one on the menu bar.
        if let regionPicker {
            regionPicker.handleMouseEvent(event)
            return true
        }

        if quickPicker != nil {
            // A press that opened the status menu never saw its release, which the menu's
            // tracking loop ate. The picker now owns the press, so its release must reach
            // `mouseUp` and clear `pickerConsumedMouseDown`.
            if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
                isStatusItemPressActive = false
            }
            switch event.type {
            case .leftMouseDown:
                mouseDown(with: event)
            case .leftMouseDragged:
                mouseDragged(with: event)
            case .leftMouseUp:
                pickerConsumedMouseDown = false
                restoreMouseCoalescing()
            case .rightMouseDown, .otherMouseDown:
                cancelQuickPicker()
            default:
                break
            }
            return true
        }

        if routeStatusItemPress(event) {
            return true
        }

        // A press on empty canvas with the Text tool opens a field right under the pointer.
        // The rest of that press still belongs to the canvas, so a short drag that never
        // leaves the new field draws a box instead of selecting text in it.
        if overlayView.textBoxDragStart != nil {
            switch event.type {
            case .leftMouseDragged:
                mouseDragged(with: event)
                return true
            case .leftMouseUp:
                mouseUp(with: event)
                return true
            default:
                break
            }
        }

        if isEventOverAnnotationText(event) {
            return false
        }

        switch event.type {
        case .leftMouseDown:
            mouseDown(with: event)
        case .leftMouseDragged:
            mouseDragged(with: event)
        case .leftMouseUp:
            mouseUp(with: event)
        case .rightMouseDown:
            rightMouseDown(with: event)
        default:
            return false
        }
        return true
    }

    /// Hands a press on the status item to `statusItemPressHandler` and swallows the rest of that
    /// press, so a click on the menu bar icon opens its menu instead of drawing (#122).
    private func routeStatusItemPress(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            isStatusItemPressActive = statusItemPressHandler(convertPoint(toScreen: event.locationInWindow))
            return isStatusItemPressActive
        case .leftMouseDragged:
            return isStatusItemPressActive
        case .leftMouseUp, .rightMouseUp:
            defer { isStatusItemPressActive = false }
            return isStatusItemPressActive
        default:
            return false
        }
    }

    private func isEventOverAnnotationText(_ event: NSEvent) -> Bool {
        if let hit = contentView?.hitTest(event.locationInWindow),
            hit is NSTextField || hit is NSTextView || hit is NSText
        {
            return true
        }
        guard let field = overlayView.activeTextField else { return false }
        let point = overlayView.convert(event.locationInWindow, from: nil)
        return field.frame.contains(point)
    }

    func beginQuickPicker(
        _ requestedMode: QuickPickerView.Mode,
        anchor requestedAnchor: NSPoint? = nil,
        activationKey: String? = nil,
        activationKeyCode: UInt16? = nil
    ) {
        guard quickPicker == nil, regionPicker == nil, !overlayView.isReadOnlyMode else { return }

        discardLiveDrawing()

        let mode = contextualPickerMode(for: requestedMode)
        let settings = pickerSettings
        let anchor =
            requestedAnchor
            ?? overlayView.convert(mouseLocationOutsideOfEventStream, from: nil)
        // The bar can sit anywhere now, so hand the picker the largest slab of canvas that
        // the bar does not occupy instead of assuming it hugs the bottom.
        let placementBounds = Self.placementBounds(
            overlayView.bounds,
            clearing: toolbarFrame,
            gap: ToolbarPanel.pickerGap,
            fitting: QuickPickerView.pickerSize(for: mode))
        let picker = QuickPickerView(
            mode: mode,
            anchor: anchor,
            within: placementBounds,
            palette: overlayView.palette,
            currentWidth: overlayView.currentLineWidth,
            currentFontSize: selectedLabelFontSize ?? settings[.textFontSize],
            currentCounterSize: settings[.counterFontSize],
            previewTool: overlayView.currentTool)

        overlayView.addSubview(picker)
        quickPicker = picker
        acceptedMouseMovedBeforePicker = acceptsMouseMovedEvents
        acceptsMouseMovedEvents = true
        quickPickerInitialMouseLocation = NSEvent.mouseLocation

        quickPickerActivationKeyCode = activationKeyCode
        let key = activationKey ?? shortcut(for: requestedMode)
        if activationKey == nil {
            quickPickerInteraction = .open(key: key)
        } else {
            quickPickerInteraction = .waitingForRelease(
                key: key, openedAt: CACurrentMediaTime(), moved: false, holdActive: false)
            scheduleQuickPickerHold(for: key)
        }

        quickPickerMoveMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged]
        ) { [weak self] event in
            self?.handleQuickPickerMouseMovement(screenPoint: NSEvent.mouseLocation)
            return event
        }
    }

    func commitQuickPicker() {
        guard let picker = quickPicker, !pickerCommitInFlight else { return }
        pickerCommitInFlight = true
        quickPickerHoldTask?.cancel()
        quickPickerHoldTask = nil

        switch picker.mode {
        case .color:
            if let slot = picker.selectedSlot {
                applyColor(slot)
            }
        case .width:
            if let width = picker.selectedWidth {
                applyLineWidth(width, showsFeedback: false)
            }
        case .fontSize:
            if let size = picker.selectedFontSize {
                applyTextFontSize(size, showsFeedback: false)
            }
        case .counterSize:
            if let size = picker.selectedCounterSize {
                applyCounterFontSize(size, showsFeedback: false)
            }
        }

        picker.animateCommittedSelection { [weak self, weak picker] in
            guard let self, self.quickPicker === picker else { return }
            self.dismissQuickPicker()
        }
    }

    func cancelQuickPicker() {
        guard quickPicker != nil else { return }
        restoreMouseCoalescing()
        dismissQuickPicker()
    }

    var isRegionPickerOpen: Bool { regionPicker != nil }

    /// Opens Capture Area's picker over the canvas and returns whether it opened. Closes a
    /// quick picker, commits a label being typed, drops any drawing in progress, freezes the
    /// fade, and moves the toolbar aside so the whole display can be picked. `onPick` gets the
    /// picked rectangle in the overlay view's coordinates, before the picker closes, so a
    /// capture made there reads the annotations at the fade the picker showed. `onDismiss`
    /// runs once the picker has closed, whether it picked or not.
    @discardableResult
    func beginRegionPicker(onDismiss: (() -> Void)? = nil, onPick: @escaping (CGRect) -> Void) -> Bool {
        guard regionPicker == nil, !overlayView.isReadOnlyMode else { return false }
        cancelQuickPicker()
        // After the quick picker has put its own setting back.
        acceptedMouseMovedBeforePicker = acceptsMouseMovedEvents
        acceptsMouseMovedEvents = true
        if let activeField = overlayView.activeTextField {
            overlayView.finalizeTextAnnotation(activeField)
        }
        discardLiveDrawing()
        restoreMouseCoalescing()

        let picker = RegionPicker(frame: overlayView.bounds)
        picker.onPick = { [weak self] rect in
            onPick(rect)
            self?.cancelRegionPicker()
        }
        picker.onCancel = { [weak self] in self?.cancelRegionPicker() }
        overlayView.addSubview(picker)
        regionPicker = picker
        regionPickerDismissHandler = onDismiss
        overlayView.freezeFade()
        toolbarPanel?.detach()
        // An active cursor style hides the system cursor and draws its own; the picker needs
        // the crosshair, so the style stands down on this display until the picker closes.
        // The canvas answers the window's cursor updates, so it shows the crosshair too. The
        // window that drew the style stays ordered in, since ordering it out from under the
        // pointer makes AppKit set the arrow (see `CursorHighlightWindow.updateVisibility`).
        overlayView.cursorOverride = .crosshair
        CursorHighlightManager.shared.overlayVisibilityChanged()
        invalidateCursorRects(for: picker)
        return true
    }

    /// Closes Capture Area's picker without picking, and lets the fade and the active cursor
    /// style run again.
    func cancelRegionPicker() {
        guard let picker = regionPicker else { return }
        regionPicker = nil
        picker.removeFromSuperview()
        acceptsMouseMovedEvents = acceptedMouseMovedBeforePicker
        overlayView.resumeFade()
        updateToolbarVisibility()
        overlayView.cursorOverride = nil
        CursorHighlightManager.shared.overlayVisibilityChanged()
        let onDismiss = regionPickerDismissHandler
        regionPickerDismissHandler = nil
        onDismiss?()
    }

    override func mouseMoved(with event: NSEvent) {
        guard quickPicker != nil else {
            super.mouseMoved(with: event)
            return
        }
        handleQuickPickerMouseMovement(screenPoint: convertPoint(toScreen: event.locationInWindow))
    }

    override func rightMouseDown(with event: NSEvent) {
        guard quickPicker != nil else {
            super.rightMouseDown(with: event)
            return
        }
        cancelQuickPicker()
    }

    override func keyUp(with event: NSEvent) {
        if let chord = KeyChord(event: event), handleQuickPickerKeyUp(chord) {
            return
        }
        super.keyUp(with: event)
    }

    /// Resolves like the overlay view's, so its test hook covers the window too.
    private var pickerSettings: SettingsStore {
        overlayView?.pickerSettings ?? AppDelegate.shared?.settings ?? .standard
    }

    private var runtimeOverlayWindows: [OverlayWindow] {
        var windows = AppDelegate.shared?.overlayWindows.values.map { $0 } ?? []
        if !windows.contains(where: { $0 === self }) {
            windows.append(self)
        }
        return windows
    }

    private func contextualPickerMode(for requestedMode: QuickPickerView.Mode) -> QuickPickerView.Mode {
        guard requestedMode == .width else { return requestedMode }
        if isTextSizingContext {
            return .fontSize
        }
        if overlayView.currentTool == .counter {
            return .counterSize
        }
        return .width
    }

    /// A size change should land on a label while the text tool is live, a field is being
    /// edited, or exactly one label is selected. That last case is how a label that is
    /// already placed gets resized after the fact.
    private var isTextSizingContext: Bool {
        overlayView.currentTool == .text || overlayView.activeTextField != nil
            || sizesSelectedLabel
    }

    /// A size change lands on the one selected label and nowhere else: not the Text tool
    /// default, and not labels selected on other screens.
    private var sizesSelectedLabel: Bool {
        overlayView.currentTool != .text && overlayView.activeTextField == nil
            && overlayView.selectedTextIndex() != nil
    }

    /// The selected label's size when a size change would land on it, so the ladder,
    /// picker and Cmd+scroll step from that label instead of the stored default.
    private var selectedLabelFontSize: CGFloat? {
        sizesSelectedLabel ? overlayView.selectedTextFontSize() : nil
    }

    private func shortcut(for mode: QuickPickerView.Mode) -> String {
        switch mode {
        case .color:
            return ShortcutManager.shared.getShortcut(for: .colorPicker)
        case .width, .fontSize, .counterSize:
            return ShortcutManager.shared.getShortcut(for: .lineWidthPicker)
        }
    }

    private func scheduleQuickPickerHold(for key: String) {
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let interaction = self.quickPickerInteraction,
                case .waitingForRelease(let activeKey, let openedAt, let moved, _) = interaction,
                activeKey == key
            else { return }
            self.quickPickerInteraction = .waitingForRelease(
                key: activeKey, openedAt: openedAt, moved: moved, holdActive: true)
        }
        quickPickerHoldTask = task
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.quickPickerHoldDuration, execute: task)
    }

    private func handleQuickPickerMouseMovement(screenPoint: NSPoint) {
        guard !pickerCommitInFlight, let picker = quickPicker,
            let interaction = quickPickerInteraction,
            case .waitingForRelease(let key, let openedAt, _, _) = interaction
        else { return }

        if let initial = quickPickerInitialMouseLocation,
            hypot(screenPoint.x - initial.x, screenPoint.y - initial.y) < 0.5
        {
            return
        }

        quickPickerInteraction = .waitingForRelease(
            key: key, openedAt: openedAt, moved: true, holdActive: true)
        let windowPoint = convertPoint(fromScreen: screenPoint)
        picker.updateSelection(mouseInSuperview: overlayView.convert(windowPoint, from: nil))
    }

    private var isEditingAnnotationText: Bool {
        if overlayView.activeTextField != nil { return true }
        if firstResponder is NSTextField || firstResponder is NSTextView { return true }
        return false
    }

    /// Types c / [ / ] into the live annotation field so those picker keys are not
    /// stolen. Other keys, including Shift+Return, Cmd shortcuts, and Delete, take
    /// the normal sendEvent path and are never appended via stringValue.
    @discardableResult
    private func deliverKeyToAnnotationField(_ chord: KeyChord) -> Bool {
        guard ["c", "[", "]"].contains(where: { ShortcutBinding($0).matches(chord) }) else { return false }
        guard !chord.characters.isEmpty else { return false }
        guard let editor = overlayView.activeTextField?.currentEditor() ?? (firstResponder as? NSText)
        else { return false }

        editor.insertText(chord.characters)
        if let field = overlayView.activeTextField {
            overlayView.controlTextDidChange(
                Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        return true
    }

    private func handleQuickPickerKeyDown(_ chord: KeyChord) -> Bool {
        if let picker = quickPicker {
            if pickerCommitInFlight {
                return true
            }
            if chord.isRepeat {
                return true
            }
            if chord.keyCode == 53 {
                cancelQuickPicker()
                return true
            }
            if let index = picker.index(forDigitKey: chord.key) {
                picker.select(index: index)
                commitQuickPicker()
                return true
            }
            let action: ShortcutKey = picker.mode == .color ? .colorPicker : .lineWidthPicker
            if ShortcutManager.shared.matches(chord, tool: action) {
                cancelQuickPicker()
            }
            return true
        }

        return false
    }

    /// All editable overlay actions share exact key/modifier matching and the same focus guards.
    @discardableResult
    private func handleOverlayShortcut(_ chord: KeyChord) -> Bool {
        guard !overlayView.isReadOnlyMode, let action = ShortcutManager.shared.action(for: chord),
            !isEditingAnnotationText || Self.firesWhileEditingText(action)
        else { return false }

        switch action {
        case .pen: AppDelegate.shared?.enablePenMode(NSMenuItem())
        case .arrow: AppDelegate.shared?.enableArrowMode(NSMenuItem())
        case .line: AppDelegate.shared?.enableLineMode(NSMenuItem())
        case .highlighter: AppDelegate.shared?.enableHighlighterMode(NSMenuItem())
        case .rectangle: AppDelegate.shared?.enableRectangleMode(NSMenuItem())
        case .circle: AppDelegate.shared?.enableCircleMode(NSMenuItem())
        case .filledRectangle: AppDelegate.shared?.enableFilledRectangleMode(NSMenuItem())
        case .filledCircle: AppDelegate.shared?.enableFilledCircleMode(NSMenuItem())
        case .redact: AppDelegate.shared?.enableRedactMode(NSMenuItem())
        case .counter: AppDelegate.shared?.enableCounterMode(NSMenuItem())
        case .text: AppDelegate.shared?.enableTextMode(NSMenuItem())
        case .select: AppDelegate.shared?.enableSelectMode(NSMenuItem())
        case .eraser: AppDelegate.shared?.enableEraserMode(NSMenuItem())
        case .colorPicker, .lineWidthPicker:
            if !chord.isRepeat {
                beginQuickPicker(action == .colorPicker ? .color : .width,
                    activationKey: ShortcutManager.shared.getShortcut(for: action),
                    activationKeyCode: chord.keyCode)
            }
        case .toggleBoard: AppDelegate.shared?.toggleBoardVisibility(nil)
        case .toggleClickEffects: AppDelegate.shared?.toggleClickEffects(nil)
        case .toggleBackgroundDimming: toggleBackgroundDimming(with: chord)
        case .toggleFade: AppDelegate.shared?.toggleFadeMode(nil)
        case .toggleToolbar:
            if !chord.isRepeat { AppDelegate.shared?.toggleToolbar() }
        case .decreaseSize: stepActiveLadder(-1)
        case .increaseSize: stepActiveLadder(1)
        case .clearAll: performClearAll()
        case .captureScreen:
            if !chord.isRepeat { AppDelegate.shared?.captureScreen() }
        case .captureArea:
            if !chord.isRepeat { AppDelegate.shared?.captureArea() }
        case .color1, .color2, .color3, .color4, .color5, .color6, .color7, .color8, .color9,
            .color10:
            // The same command as Shortcuts and links, so it sets every overlay and shows the HUD.
            if !chord.isRepeat, let slot = action.paletteSlot, let appDelegate = AppDelegate.shared {
                AnnotateCommand.color(slot).run(on: appDelegate)
            }
        }
        return true
    }

    /// Whether `action`'s shortcut works while a label is being typed. Capture Screen and
    /// Capture Area do when their binding has Command, which no typed character carries; they
    /// commit the label first, as their menu items do. Every other shortcut, and a capture
    /// binding without Command, types into the label instead.
    static func firesWhileEditingText(_ action: ShortcutKey) -> Bool {
        [.captureScreen, .captureArea].contains(action)
            && ShortcutManager.shared.binding(for: action).modifiers.contains(.command)
    }

    private func handleQuickPickerKeyUp(_ chord: KeyChord) -> Bool {
        guard quickPicker != nil, let interaction = quickPickerInteraction,
            case .waitingForRelease(let key, let openedAt, let moved, let holdActive) =
                interaction,
            quickPickerActivationKeyCode.map({ chord.keyCode == $0 }) ?? (chord.key == key)
        else { return false }

        quickPickerHoldTask?.cancel()
        quickPickerHoldTask = nil
        if holdActive || moved || CACurrentMediaTime() - openedAt >= Self.quickPickerHoldDuration {
            commitQuickPicker()
        } else {
            quickPickerInteraction = .open(key: key)
        }
        return true
    }

    private func applyColor(_ slot: PaletteSlot) {
        overlayView.palette.select(slot)
        // In case the delegate, which passes the color on to its overlays, doesn't track this one.
        currentColor = overlayView.palette.selectedColor
    }

    /// Shows an edited palette in a quick picker that is open on this display.
    func refreshQuickPickerColors() {
        quickPicker?.refreshColors()
    }

    private func dismissQuickPicker() {
        quickPickerHoldTask?.cancel()
        quickPickerHoldTask = nil
        if let monitor = quickPickerMoveMonitor {
            NSEvent.removeMonitor(monitor)
            quickPickerMoveMonitor = nil
        }
        quickPicker?.removeFromSuperview()
        quickPicker = nil
        quickPickerInteraction = nil
        quickPickerActivationKeyCode = nil
        quickPickerInitialMouseLocation = nil
        pickerCommitInFlight = false
        acceptsMouseMovedEvents = acceptedMouseMovedBeforePicker
        restoreMouseCoalescing()
    }


    override func mouseDown(with event: NSEvent) {
        if let picker = quickPicker {
            pickerConsumedMouseDown = true
            if pickerCommitInFlight {
                return
            }
            let point = overlayView.convert(event.locationInWindow, from: nil)
            if picker.select(at: point) {
                commitQuickPicker()
            } else {
                cancelQuickPicker()
            }
            return
        }

        // Update cursor highlight for local events (global monitors don't capture our own app's events)
        let cursorManager = CursorHighlightManager.shared
        if cursorManager.isActive {
            cursorManager.cursorPosition = NSEvent.mouseLocation
            cursorManager.isMouseDown = true
            cursorManager.mouseDownTime = CACurrentMediaTime()
            // Only notify on mouseDown to start animation loop
            NotificationCenter.default.post(name: .cursorHighlightNeedsUpdate, object: nil)
        }

        // A drag whose mouse-up never arrived is still live: macOS can drop a mouse-up, for
        // example a synthesized one. Finish it as that mouse-up would have, so starting the
        // next gesture never silently throws away a finished stroke, shape, or redaction.
        if commitLiveDrawing(), overlayView.fadeMode {
            startFadeLoop()
        }
        // A box drag or resize whose mouse-up never arrived must not carry into this gesture.
        overlayView.endResize()
        pressGrabbedHandle = false
        overlayView.textBoxDragStart = nil
        overlayView.textBoxDraftRect = nil

        let startPoint = event.locationInWindow
        anchorPoint = startPoint
        overlayView.lastMousePosition = startPoint  // Track mouse position for paste
        wasOptionPressedOnMouseDown = event.modifierFlags.contains(.option)
        isCenterModeActive = wasOptionPressedOnMouseDown
        wasShiftPressedOnMouseDown = event.modifierFlags.contains(.shift)
        isShiftConstraintActive = wasShiftPressedOnMouseDown
        // Shift+Esc gives up the keyboard with Shift still down, so its release never arrives here.
        isOptionCurrentlyPressed = wasOptionPressedOnMouseDown
        isShiftCurrentlyPressed = wasShiftPressedOnMouseDown
        let clickCount = event.clickCount
        let shiftPressed = event.modifierFlags.contains(.shift)

        if let activeTextField = overlayView.activeTextField {
            // Clicking away is how most labels get placed, so it commits through the same
            // path as Enter and Esc. When that switches the tool, this click has already
            // done its job and must not also start a gesture with the new tool.
            let toolBeforeCommit = overlayView.currentTool
            overlayView.commitTextField(activeTextField)
            if overlayView.currentTool != toolBeforeCommit {
                return
            }
        }
        
        // Handle selection mode
        if overlayView.currentTool == .select {
            // Handles sit on the bounding box, so they get first refusal on the click: grabbing
            // one resizes instead of dragging the selection. Shift constrains a shape or line; on
            // a label's side it still toggles the selection.
            if let handle = overlayView.handle(at: startPoint), !handle.isLabelSide || !shiftPressed {
                overlayView.beginResize(handle, at: startPoint)
                pressGrabbedHandle = true
                return
            }

            // First check if we clicked inside the bounding box of already selected objects
            if !overlayView.selectedObjects.isEmpty && overlayView.isPointInSelectionBoundingBox(startPoint) {
                // Clicked inside the selection bounding box
                if shiftPressed {
                    // Shift+click inside bounding box - find which specific object to toggle
                    let foundObject = overlayView.findObjectAt(point: startPoint)
                    if foundObject != .none {
                        if overlayView.selectedObjects.contains(foundObject) {
                            overlayView.selectedObjects.remove(foundObject)
                        } else {
                            overlayView.selectedObjects.insert(foundObject)
                        }
                    }
                    overlayView.selectionDragOffset = nil
                } else {
                    // Regular click inside bounding box - prepare to drag all selected objects
                    overlayView.selectionDragOffset = startPoint
                    
                    // Store original positions for undo
                    overlayView.selectionOriginalData.removeAll()
                    for obj in overlayView.selectedObjects {
                        if let pos = overlayView.getObjectPosition(obj) {
                            overlayView.selectionOriginalData[obj] = pos
                        }
                    }
                }
                return
            }
            
            // Not inside bounding box, do normal hit test to find objects
            let foundObject = overlayView.findObjectAt(point: startPoint)
            
            if foundObject != .none {
                // Shift+Click: Toggle object in selection
                if shiftPressed {
                    if overlayView.selectedObjects.contains(foundObject) {
                        overlayView.selectedObjects.remove(foundObject)
                    } else {
                        overlayView.selectedObjects.insert(foundObject)
                    }
                    // Don't set drag offset for shift+click (we're just toggling selection)
                    overlayView.selectionDragOffset = nil
                } else {
                    // Regular click
                    if !overlayView.selectedObjects.contains(foundObject) {
                        // Object not in selection, select only this object
                        overlayView.selectedObjects = [foundObject]
                    }
                    // else: object is already in selection, keep current selection and prepare to drag all
                    
                    // Always set drag offset for regular click (for dragging)
                    overlayView.selectionDragOffset = startPoint
                }
                
                // Store original positions for undo
                overlayView.selectionOriginalData.removeAll()
                for obj in overlayView.selectedObjects {
                    if let pos = overlayView.getObjectPosition(obj) {
                        overlayView.selectionOriginalData[obj] = pos
                    }
                }
                return
            } else {
                // Clicked on empty space
                if !shiftPressed {
                    // Clear selection if not holding shift
                    overlayView.selectedObjects.removeAll()
                }
                // Start rectangle selection
                overlayView.isDrawingSelectionRect = true
                overlayView.selectionRectStart = startPoint
                overlayView.selectionRectEnd = startPoint
                overlayView.selectionDragOffset = nil  // Not dragging
                return
            }
        }

        if overlayView.currentTool == .counter {
            let counterAnnotation = CounterAnnotation(
                number: overlayView.nextCounterNumber,
                position: startPoint,
                color: currentColor,
                fontSize: pickerSettings[.counterFontSize],
                style: pickerSettings[.counterStyle],
                creationTime: CACurrentMediaTime()
            )

            overlayView.registerUndo(action: .addCounter(counterAnnotation))
            overlayView.counterAnnotations.append(counterAnnotation)
            overlayView.nextCounterNumber += 1

            if overlayView.fadeMode {
                startFadeLoop()
            }
            return
        }

        if overlayView.currentTool == .text {
            // A label under a newer redaction, even partly, stays out of reach, so a drag or
            // double-click there can never bring out its hidden text.
            for (index, annotation) in overlayView.textAnnotations.enumerated()
            where !overlayView.isPointCovered(startPoint, over: annotation.creationTime)
                && !overlayView.isTextCoveredByRedaction(annotation) {
                let textRect = getTextRect(for: annotation)
                if textRect.contains(startPoint) {
                    if clickCount == 1 {
                        // Single click - prepare for dragging
                        overlayView.draggedTextAnnotationIndex = index
                        overlayView.dragOffset = NSPoint(
                            x: startPoint.x - annotation.position.x,
                            y: startPoint.y - annotation.position.y
                        )
                        overlayView.originalTextPosition = annotation.position
                    } else if clickCount == 2 {
                        // Double click - edit text
                        overlayView.editingTextAnnotationIndex = index
                        let existingAnnotation = overlayView.textAnnotations[index]

                        // Set currentTextAnnotation so finalizeTextAnnotation can save
                        overlayView.currentTextAnnotation = existingAnnotation

                        overlayView.createTextField(
                            at: existingAnnotation.position,
                            withText: existingAnnotation.text)
                    }
                    return
                }
            }

            // If we didn't click on existing text, create new one. A drag from here turns
            // it into a fixed-width box instead.
            overlayView.currentTextAnnotation = newTextAnnotation(at: startPoint)
            overlayView.createTextField(at: startPoint)
            overlayView.textBoxDragStart = startPoint
        }

        switch overlayView.currentTool {
        case .pen:
            activeFreehandTool = .pen
            beginUncoalescedFreehandInput()
            overlayView.beginFreehandStroke(
                DrawingPath(
                    points: [TimedPoint(point: startPoint, timestamp: event.timestamp)],
                    color: currentColor,
                    lineWidth: overlayView.currentLineWidth
                ),
                tool: .pen
            )
        case .arrow:
            activeShapeTool = .arrow
            overlayView.currentArrow = Arrow(
                startPoint: startPoint, endPoint: startPoint, color: currentColor, lineWidth: overlayView.currentLineWidth, creationTime: nil)
        case .line:
            activeShapeTool = .line
            overlayView.currentLine = Line(
                startPoint: startPoint, endPoint: startPoint, color: currentColor, lineWidth: overlayView.currentLineWidth, creationTime: nil)
        case .highlighter:
            activeFreehandTool = .highlighter
            beginUncoalescedFreehandInput()
            overlayView.beginFreehandStroke(
                DrawingPath(
                    points: [TimedPoint(point: startPoint, timestamp: event.timestamp)],
                    color: currentColor,
                    lineWidth: overlayView.currentLineWidth
                ),
                tool: .highlighter
            )
        case .rectangle, .filledRectangle, .redact:
            activeShapeTool = overlayView.currentTool
            let style: RectangleStyle
            switch overlayView.currentTool {
            case .redact: style = overlayView.pickerSettings[.redactionStyle]
            case .filledRectangle: style = .filled
            default: style = .outline
            }
            overlayView.currentRectangle = Rectangle(
                startPoint: startPoint,
                endPoint: startPoint,
                color: overlayView.currentColor,
                lineWidth: overlayView.currentLineWidth,
                creationTime: nil,
                style: style)
            if overlayView.currentRectangle?.needsSample == true {
                overlayView.beginRedactionDrag()
            }
        case .circle, .filledCircle:
            activeShapeTool = overlayView.currentTool
            overlayView.currentCircle = Circle(
                startPoint: startPoint,
                endPoint: startPoint,
                color: overlayView.currentColor,
                lineWidth: overlayView.currentLineWidth,
                creationTime: nil,
                filled: overlayView.currentTool == .filledCircle)
        case .text:
            break
        case .counter:
            break
        case .select:
            break
        case .eraser:
            overlayView.eraseAtPoint(startPoint)
        }
    }

    /// Slop added to a label that draws without a background. Clicking and double-clicking
    /// a label is more forgiving than the view's own hit test, which this preserves.
    static var plainLabelSlop: NSEdgeInsets { NSEdgeInsets(top: 10, left: 0, bottom: 0, right: 20) }

    private func getTextRect(for annotation: TextAnnotation) -> NSRect {
        annotation.bounds(fallbackInsets: Self.plainLabelSlop)
    }

    /// An empty label in the Text tool's current color, size and background.
    private func newTextAnnotation(at point: NSPoint, wrapWidth: CGFloat? = nil) -> TextAnnotation {
        TextAnnotation(
            text: "",
            position: point,
            color: currentColor,
            fontSize: pickerSettings[.textFontSize],
            hasBackground: pickerSettings[.textBackground],
            wrapWidth: wrapWidth
        )
    }

    /// How far a Text-tool press has to move sideways before it draws a box instead of
    /// placing a label at the click.
    static let textBoxDragThreshold: CGFloat = 8

    /// How far a Select drag has to travel before it's a selection rectangle and not a click
    /// whose pointer slipped a little.
    static let marqueeDragThreshold: CGFloat = 4

    /// How far apart a new shape's two points have to be for it to be a shape and not a click whose
    /// pointer slipped a little. The same distance that makes a selection rectangle.
    static let shapeDragThreshold = marqueeDragThreshold

    /// Follows a Text-tool drag that started on empty canvas. Once it moves far enough
    /// sideways, the label the press opened gives way to a box outline.
    private func continueTextBoxDrag(to point: NSPoint) {
        guard let start = overlayView.textBoxDragStart else { return }
        if overlayView.textBoxDraftRect == nil {
            guard abs(point.x - start.x) >= Self.textBoxDragThreshold else { return }
            overlayView.cancelTextAnnotation()
        }
        overlayView.textBoxDraftRect = NSRect(
            x: min(start.x, point.x), y: min(start.y, point.y),
            width: abs(point.x - start.x), height: abs(point.y - start.y))
    }

    /// Opens a fixed-width box where a Text-tool drag was released: the outline's width,
    /// hanging from its top edge. The height follows whatever gets typed.
    private func finishTextBoxDrag() {
        defer {
            overlayView.textBoxDragStart = nil
            overlayView.textBoxDraftRect = nil
        }
        guard let rect = overlayView.textBoxDraftRect, overlayView.currentTool == .text else {
            return
        }
        let textLeft = rect.minX + OverlayView.textFieldInsets.left
        overlayView.currentTextAnnotation = newTextAnnotation(
            at: NSPoint(x: textLeft, y: rect.maxY),
            wrapWidth: max(
                TextAnnotation.minimumWrapWidth,
                rect.width - OverlayView.textFieldHorizontalChrome))
        overlayView.createTextField(at: NSPoint(x: textLeft, y: rect.maxY), topEdge: rect.maxY)
    }

    override func mouseDragged(with event: NSEvent) {
        if quickPicker != nil {
            handleQuickPickerMouseMovement(screenPoint: convertPoint(toScreen: event.locationInWindow))
            return
        }

        // Update cursor highlight position during drag (animation loop handles rendering)
        let cursorManager = CursorHighlightManager.shared
        if cursorManager.isActive && cursorManager.isMouseDown {
            cursorManager.cursorPosition = NSEvent.mouseLocation
            // No notification needed - animation loop already running from mouseDown
        }

        let currentPoint = event.locationInWindow
        overlayView.lastMousePosition = currentPoint  // Track mouse position for paste

        // Ahead of the selection branches, which a mid-drag switch to Select would reach.
        if let strokeTool = activeFreehandTool {
            continueFreehandStroke(strokeTool, to: currentPoint, timestamp: event.timestamp)
            return
        }
        if let shapeTool = activeShapeTool {
            continueShape(shapeTool, to: currentPoint)
            return
        }
        
        // Handle rectangle selection drawing
        if overlayView.currentTool == .select && overlayView.isDrawingSelectionRect {
            overlayView.selectionRectEnd = currentPoint
            return
        }
        
        // Handle drag: the annotation changes size in place, it does not move with the cursor.
        if overlayView.resizeHandle != nil {
            updateResize(to: currentPoint)
            return
        }
        // A picker or undo can end a resize while the button is down. The rest of that drag must
        // not fall through and move the selection.
        if pressGrabbedHandle && overlayView.currentTool == .select { return }

        // Handle selection dragging
        if overlayView.currentTool == .select && !overlayView.selectedObjects.isEmpty {
            // Get or set drag start point
            let dragStart = overlayView.selectionDragOffset ?? currentPoint
            if overlayView.selectionDragOffset == nil {
                overlayView.selectionDragOffset = currentPoint
                return  // Wait for next drag event to actually move
            }
            
            let delta = NSPoint(
                x: currentPoint.x - dragStart.x,
                y: currentPoint.y - dragStart.y
            )
            
            if overlayView.selectionHasSampledRedaction {
                overlayView.beginRedactionDrag()
            }
            overlayView.moveSelectedObjects(by: delta)
            overlayView.selectionDragOffset = currentPoint
            return
        }

        if overlayView.currentTool == .text, overlayView.textBoxDragStart != nil {
            continueTextBoxDrag(to: currentPoint)
            return
        }

        if let draggedIndex = overlayView.draggedTextAnnotationIndex,
            let dragOffset = overlayView.dragOffset
        {
            // The label can vanish mid-drag if fade compaction outruns the remap.
            guard draggedIndex < overlayView.textAnnotations.count else {
                overlayView.draggedTextAnnotationIndex = nil
                overlayView.originalTextPosition = nil
                overlayView.dragOffset = nil
                return
            }
            // Update the position of the dragged text annotation
            let newPosition = NSPoint(
                x: currentPoint.x - dragOffset.x,
                y: currentPoint.y - dragOffset.y
            )
            overlayView.textAnnotations[draggedIndex].position = newPosition
            return
        }

        // Drawing tools latch at mouseDown above, so only the eraser acts on currentTool here.
        if overlayView.currentTool == .eraser {
            overlayView.eraseAtPoint(currentPoint)
        }
    }

    private func continueShape(_ tool: ToolType, to currentPoint: NSPoint) {
        switch tool {
        case .arrow:
            overlayView.currentArrow?.endPoint = isShiftConstraintActive
                ? currentPoint.snappedToStraightLine(from: anchorPoint)
                : currentPoint
        case .line:
            overlayView.currentLine?.endPoint = isShiftConstraintActive
                ? currentPoint.snappedToStraightLine(from: anchorPoint)
                : currentPoint
        case .rectangle, .filledRectangle, .redact:
            var newStart = anchorPoint
            var newEnd = currentPoint

            if isCenterModeActive {
                let dx = currentPoint.x - anchorPoint.x
                let dy = currentPoint.y - anchorPoint.y
                newStart = NSPoint(x: anchorPoint.x - dx, y: anchorPoint.y - dy)
                newEnd = NSPoint(x: anchorPoint.x + dx, y: anchorPoint.y + dy)
            }

            if isShiftConstraintActive {
                (newStart, newEnd) = constrainToSquare(
                    start: newStart,
                    end: newEnd,
                    anchor: anchorPoint,
                    centerMode: isCenterModeActive
                )
            }

            overlayView.currentRectangle?.startPoint = newStart
            overlayView.currentRectangle?.endPoint = newEnd
        case .circle, .filledCircle:
            var newStart = anchorPoint
            var newEnd = currentPoint

            if isCenterModeActive {
                let dx = currentPoint.x - anchorPoint.x
                let dy = currentPoint.y - anchorPoint.y
                newStart = NSPoint(x: anchorPoint.x - dx, y: anchorPoint.y - dy)
                newEnd = NSPoint(x: anchorPoint.x + dx, y: anchorPoint.y + dy)
            }

            if isShiftConstraintActive {
                (newStart, newEnd) = constrainToSquare(
                    start: newStart,
                    end: newEnd,
                    anchor: anchorPoint,
                    centerMode: isCenterModeActive
                )
            }

            overlayView.currentCircle?.startPoint = newStart
            overlayView.currentCircle?.endPoint = newEnd
        default:
            break
        }
    }

    private func continueFreehandStroke(_ tool: ToolType, to point: NSPoint, timestamp: TimeInterval) {
        if isShiftConstraintActive {
            if tool == .pen {
                updatePathWithShiftConstraint(
                    path: &overlayView.currentPath,
                    to: point,
                    timestamp: timestamp
                )
            } else {
                updatePathWithShiftConstraint(
                    path: &overlayView.currentHighlight,
                    to: point,
                    timestamp: timestamp
                )
            }
            overlayView.rebuildCurrentFreehandStroke(tool: tool)
        } else {
            overlayView.appendFreehandPoint(
                TimedPoint(point: point, timestamp: timestamp),
                tool: tool
            )
        }
    }

    /// Stamps the stroke at pen up, which is when its Fade Mode hold starts.
    private func commitFreehandStroke(_ tool: ToolType) {
        guard var stroke = overlayView.endFreehandStroke(tool: tool), !stroke.points.isEmpty else { return }
        stroke.creationTime = CACurrentMediaTime()

        if tool == .pen {
            overlayView.registerUndo(action: .addPath(stroke))
            overlayView.paths.append(stroke)
        } else {
            overlayView.registerUndo(action: .addHighlight(stroke))
            overlayView.highlightPaths.append(stroke)
        }
    }

    /// Whether a shape drawn between these points is big enough to keep.
    private static func isShape(from start: NSPoint, to end: NSPoint) -> Bool {
        hypot(end.x - start.x, end.y - start.y) >= shapeDragThreshold
    }

    /// Commits the shape being drawn, or drops it when it's too small to be one. Returns whether it
    /// was committed.
    private func commitShape(_ tool: ToolType) -> Bool {
        switch tool {
        case .arrow:
            defer { overlayView.currentArrow = nil }
            guard var arrow = overlayView.currentArrow, Self.isShape(from: arrow.startPoint, to: arrow.endPoint)
            else { return false }
            arrow.creationTime = CACurrentMediaTime()
            overlayView.registerUndo(action: .addArrow(arrow))
            overlayView.arrows.append(arrow)
        case .line:
            defer { overlayView.currentLine = nil }
            guard var line = overlayView.currentLine, Self.isShape(from: line.startPoint, to: line.endPoint)
            else { return false }
            line.creationTime = CACurrentMediaTime()
            overlayView.registerUndo(action: .addLine(line))
            overlayView.lines.append(line)
        case .rectangle, .filledRectangle, .redact:
            defer { overlayView.currentRectangle = nil }
            guard var rectangle = overlayView.currentRectangle,
                Self.isShape(from: rectangle.startPoint, to: rectangle.endPoint)
            else { return false }
            // A redaction has no outline, so a perfectly flat one would be invisible.
            if rectangle.isRedaction, rectangle.bounds.isEmpty { return false }
            rectangle.creationTime = CACurrentMediaTime()
            // Keep the live sample on screen, but not on the undo stack.
            var undoRectangle = rectangle
            undoRectangle.sample = nil
            overlayView.registerUndo(action: .addRectangle(undoRectangle))
            overlayView.rectangles.append(rectangle)
        case .circle, .filledCircle:
            defer { overlayView.currentCircle = nil }
            guard var circle = overlayView.currentCircle, Self.isShape(from: circle.startPoint, to: circle.endPoint)
            else { return false }
            circle.creationTime = CACurrentMediaTime()
            overlayView.registerUndo(action: .addCircle(circle))
            overlayView.circles.append(circle)
        default:
            return false
        }
        return true
    }

    // Discards the in-flight stroke and restores mouse coalescing. Dropping the
    // latch alone would freeze the stroke on screen with no commit, fade, or clear path.
    private func cancelFreehandStroke() {
        restoreMouseCoalescing()
        guard let tool = activeFreehandTool else { return }
        _ = overlayView.endFreehandStroke(tool: tool)
        activeFreehandTool = nil
    }

    /// Commits the live freehand stroke or shape on the tool its drag started with, and ends
    /// any redaction preview. Returns whether anything was committed.
    @discardableResult
    private func commitLiveDrawing() -> Bool {
        overlayView.endRedactionDrag()
        restoreMouseCoalescing()
        var committed = false
        if let strokeTool = activeFreehandTool {
            commitFreehandStroke(strokeTool)
            activeFreehandTool = nil
            committed = true
        }
        if let shapeTool = activeShapeTool {
            if commitShape(shapeTool) { committed = true }
            activeShapeTool = nil
        }
        return committed
    }

    /// Drops live freehand and shape previews without committing them.
    private func discardLiveDrawing() {
        cancelFreehandStroke()
        activeShapeTool = nil
        _ = overlayView.endFreehandStroke(tool: .pen)
        _ = overlayView.endFreehandStroke(tool: .highlighter)
        overlayView.currentArrow = nil
        overlayView.currentLine = nil
        overlayView.currentRectangle = nil
        overlayView.currentCircle = nil
        // The picker about to open swallows the mouse-up. A label's resize stays live, so a size
        // picked mid-drag still applies to it.
        if overlayView.isResizingShape { overlayView.endResize() }
        overlayView.endRedactionDrag()
        overlayView.cancelTextBoxDrag()
    }

    func prepareForAlwaysOnMode() {
        // Always-On is click-through, so a picker left open could never finish.
        cancelRegionPicker()
        cancelQuickPicker()
        // Click-through can swallow the mouse-up too, so a shape or stroke still being drawn is
        // dropped, as when a picker opens. A move or resize of a finished one is kept.
        discardLiveDrawing()
        overlayView.endResize()
        // Nothing can be selected there, so no selection box or handles stay behind.
        overlayView.endSelectionMove()
        overlayView.clearSelection()
    }

    private func beginUncoalescedFreehandInput() {
        if mouseCoalescingSnapshot == nil {
            mouseCoalescingSnapshot = NSEvent.isMouseCoalescingEnabled
        }
        NSEvent.isMouseCoalescingEnabled = false
    }

    private func restoreMouseCoalescing() {
        guard let snapshot = mouseCoalescingSnapshot else { return }
        NSEvent.isMouseCoalescingEnabled = snapshot
        mouseCoalescingSnapshot = nil
    }

    override func mouseUp(with event: NSEvent) {
        // Before any early return, so a tool switch mid-drag never leaves the snapshot held.
        overlayView.endRedactionDrag()

        if pickerConsumedMouseDown {
            pickerConsumedMouseDown = false
            restoreMouseCoalescing()
            return
        }
        if quickPicker != nil {
            restoreMouseCoalescing()
            return
        }

        // Commit before the selection and text branches below, which return early.
        commitLiveDrawing()

        // Last, once a label drag or any resize has ended: an annotation that expired meanwhile goes
        // now instead of waiting for the next hold to end.
        let endsLabelDragOrResize = overlayView.draggedTextAnnotationIndex != nil || overlayView.resizeHandle != nil
        defer {
            if overlayView.fadeMode {
                if endsLabelDragOrResize { overlayView.compactExpiredAnnotations() }
                startFadeLoop()
            }
        }

        let cursorManager = CursorHighlightManager.shared
        if cursorManager.isActive {
            cursorManager.startReleaseAnimation()
            cursorManager.isMouseDown = false
            NotificationCenter.default.post(name: .cursorHighlightNeedsUpdate, object: nil)
        }

        // Handle rectangle selection end
        if overlayView.currentTool == .select && overlayView.isDrawingSelectionRect {
            // Below the threshold it was a click, which mouse down already handled. Its tiny marquee
            // would still select an outline shape whose hollow inside was clicked.
            if let start = overlayView.selectionRectStart, let end = overlayView.selectionRectEnd,
                hypot(end.x - start.x, end.y - start.y) >= Self.marqueeDragThreshold
            {
                let rect = NSRect(
                    x: min(start.x, end.x),
                    y: min(start.y, end.y),
                    width: abs(end.x - start.x),
                    height: abs(end.y - start.y)
                )
                
                // Find objects in rectangle
                let objectsInRect = overlayView.findObjectsInRect(rect)
                
                // Check if shift is still pressed
                let shiftPressed = event.modifierFlags.contains(.shift)
                if shiftPressed {
                    // Add to existing selection
                    overlayView.selectedObjects.formUnion(objectsInRect)
                } else {
                    // Replace selection
                    overlayView.selectedObjects = objectsInRect
                }
            }
            
            overlayView.isDrawingSelectionRect = false
            overlayView.selectionRectStart = nil
            overlayView.selectionRectEnd = nil
            return
        }
        
        // End a handle drag before the move branch below, which would otherwise register a move
        // undo for a selection that never moved, even when something else already ended the resize.
        if pressGrabbedHandle {
            pressGrabbedHandle = false
            overlayView.endResize()
            return
        }

        // Handle selection drag end
        if overlayView.currentTool == .select && !overlayView.selectedObjects.isEmpty {
            overlayView.endSelectionMove()
            return
        }

        if overlayView.textBoxDragStart != nil {
            finishTextBoxDrag()
        }

        if let draggedIndex = overlayView.draggedTextAnnotationIndex {
            if draggedIndex < overlayView.textAnnotations.count {
                let oldPosition =
                    overlayView.originalTextPosition
                    ?? overlayView.textAnnotations[draggedIndex].position
                let newPosition = overlayView.textAnnotations[draggedIndex].position
                if newPosition != oldPosition {
                    overlayView.registerUndo(
                        action: .moveText(
                            overlayView.textAnnotations[draggedIndex].id, oldPosition, newPosition))
                }
            }
            overlayView.draggedTextAnnotationIndex = nil
            overlayView.originalTextPosition = nil
            overlayView.dragOffset = nil
        }

        wasOptionPressedOnMouseDown = false
        isCenterModeActive = false
        wasShiftPressedOnMouseDown = false
        isShiftConstraintActive = false
    }

    override func keyDown(with event: NSEvent) {
        // Read-only (Always-On) mode owns no keyboard input: a stray key must never edit the
        // annotations or change modes.
        guard !overlayView.isReadOnlyMode else { return }
        guard let chord = KeyChord(event: event) else {
            super.keyDown(with: event)
            return
        }
        if let regionPicker {
            regionPicker.handleKey(chord)
            return
        }
        if handleQuickPickerKeyDown(chord) {
            return
        }

        if handleOverlayShortcut(chord) { return }
        // The field editor already handles typing before it reaches the window.
        // Do not let an unhandled editing key reach another window's shortcuts.
        guard !isEditingAnnotationText else { return }
        if event.keyCode == 53 {
            restoreMouseCoalescing()
            cancelFreehandStroke()
        }

        // These follow the layout's Command layer, not QWERTY key positions (see `KeyChord`).
        // Command+W is in `performKeyEquivalent`.
        if ShortcutBinding("z", modifiers: .command)
            .matches(chord, on: .command, ignoring: [.option, .control])
        {
            overlayView.undo()
            return
        }
        if ShortcutBinding("z", modifiers: [.command, .shift])
            .matches(chord, on: .command, ignoring: [.option, .control])
        {
            overlayView.redo()
            return
        }
        if ShortcutBinding("r", modifiers: .command).matches(chord, on: .command, ignoring: .control),
            overlayView.currentTool == .counter
        {
            overlayView.resetCounter()
            showToggleFeedback("Counter Reset", icon: "🔄")
            return
        }

        switch event.keyCode {
        case 53:  // ESC key
            if event.modifierFlags.contains(.shift) {
                AppDelegate.shared?.closeOverlayAndEnableAlwaysOn()
            } else {
                AppDelegate.shared?.toggleOverlay()
            }
        case 51, 117:  // Delete/Backspace and Forward Delete
            // Only the reserved chords: Command + Delete and Option + Delete belong to Clear All
            // or whatever they are bound to, and do nothing when unbound.
            if ShortcutBinding(chord: chord)?.isReserved == true {
                overlayView.deleteLastItem()
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        let optionPressed = event.modifierFlags.contains(.option)
        let shiftPressed = event.modifierFlags.contains(.shift)

        // Handle Option key for center mode (rectangles and circles)
        if !isOptionCurrentlyPressed && optionPressed {
            if !wasOptionPressedOnMouseDown {
                recenterAnchorForCurrentShape()
            }
            isCenterModeActive = true
        } else if isOptionCurrentlyPressed && !optionPressed {
            if isCenterModeActive {
                reanchorFromCenterToCorner()
            }
            isCenterModeActive = false
        }

        // Handle Shift key for straight line constraint
        if !wasShiftPressedOnMouseDown {
            if !isShiftCurrentlyPressed && shiftPressed {
                isShiftConstraintActive = true
            } else if isShiftCurrentlyPressed && !shiftPressed {
                isShiftConstraintActive = false
            }
        }

        isOptionCurrentlyPressed = optionPressed
        isShiftCurrentlyPressed = shiftPressed

        overlayView.updateCursor()
        // The shape follows a modifier right away, without waiting for the pointer to move.
        if overlayView.isResizingShape {
            updateResize(to: overlayView.lastMousePosition)
        }
    }

    private func updateResize(to point: NSPoint) {
        overlayView.updateResize(
            to: point, isConstrained: isShiftConstraintActive, fromCenter: isCenterModeActive)
    }

    private func recenterAnchorForCurrentShape() {
        if let rect = overlayView.currentRectangle {
            let boundingRect = NSRect(
                x: min(rect.startPoint.x, rect.endPoint.x),
                y: min(rect.startPoint.y, rect.endPoint.y),
                width: abs(rect.endPoint.x - rect.startPoint.x),
                height: abs(rect.endPoint.y - rect.startPoint.y)
            )
            anchorPoint = NSPoint(x: boundingRect.midX, y: boundingRect.midY)
        } else if let circle = overlayView.currentCircle {
            let boundingRect = NSRect(
                x: min(circle.startPoint.x, circle.endPoint.x),
                y: min(circle.startPoint.y, circle.endPoint.y),
                width: abs(circle.endPoint.x - circle.startPoint.x),
                height: abs(circle.endPoint.y - circle.startPoint.y)
            )
            anchorPoint = NSPoint(x: boundingRect.midX, y: boundingRect.midY)
        }
    }

    /// Reanchors the shape from center mode to corner mode by setting anchor to the shape's startPoint
    private func reanchorFromCenterToCorner() {
        if let rect = overlayView.currentRectangle {
            anchorPoint = rect.startPoint
        } else if let circle = overlayView.currentCircle {
            anchorPoint = circle.startPoint
        }
    }

    /// Updates a drawing path with shift constraint, keeping only start and snapped endpoint
    /// - Parameters:
    ///   - path: The drawing path to update (pen or highlighter)
    ///   - current: The current mouse position
    ///   - timestamp: The current timestamp
    private func updatePathWithShiftConstraint(
        path: inout DrawingPath?,
        to current: NSPoint,
        timestamp: TimeInterval
    ) {
        guard var currentPath = path, !currentPath.points.isEmpty else { return }
        let startPoint = currentPath.points[0].point
        let snappedPoint = current.snappedToStraightLine(from: startPoint)
        currentPath.points = [
            TimedPoint(point: startPoint, timestamp: currentPath.points[0].timestamp),
            TimedPoint(point: snappedPoint, timestamp: timestamp)
        ]
        path = currentPath
    }

    /// Constrains a bounding box to a square while preserving drag direction
    private func constrainToSquare(
        start: NSPoint,
        end: NSPoint,
        anchor: NSPoint,
        centerMode: Bool
    ) -> (start: NSPoint, end: NSPoint) {
        let width = abs(end.x - start.x)
        let height = abs(end.y - start.y)
        let size = max(width, height)

        let signX: CGFloat = end.x >= start.x ? 1.0 : -1.0
        let signY: CGFloat = end.y >= start.y ? 1.0 : -1.0

        if centerMode {
            // `start` and `end` already span the whole box around the anchor.
            let half = size / 2
            return (
                NSPoint(x: anchor.x - signX * half, y: anchor.y - signY * half),
                NSPoint(x: anchor.x + signX * half, y: anchor.y + signY * half)
            )
        } else {
            return (start, NSPoint(x: start.x + signX * size, y: start.y + signY * size))
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if CursorHighlightManager.shared.resizeClearArea(with: event) { return }

        // Check if Command key is pressed
        let cmdPressed = event.modifierFlags.contains(.command)
        
        if cmdPressed {
            if isTextSizingContext {
                scrollWheelForFontSize(with: event)
            } else if overlayView.currentTool == .counter {
                scrollWheelForCounterSize(with: event)
            } else {
                scrollWheelForLineWidth(with: event)
            }
        } else {
            // Default scroll behavior
            super.scrollWheel(with: event)
        }
    }
    
    override func otherMouseDown(with event: NSEvent) {
        if quickPicker != nil {
            cancelQuickPicker()
            return
        }

        switch event.buttonNumber {
        case 3:
            overlayView.undo()
        case 4:
            overlayView.redo()
        default:
            super.otherMouseDown(with: event)
        }
    }
    
    private func scrollWheelForLineWidth(with event: NSEvent) {
        let scrollDelta = event.scrollingDeltaY
        guard scrollDelta != 0 else { return }

        let ratio: CGFloat = 0.25
        let increment: CGFloat = scrollDelta > 0 ? ratio : -ratio
        let newWidth =
            (round((overlayView.currentLineWidth + increment) / ratio) * ratio)
            .clamped(to: lineWidthRange)
        applyLineWidth(newWidth)
    }

    func applyLineWidth(_ width: CGFloat, showsFeedback: Bool = true) {
        guard width != overlayView.currentLineWidth else { return }
        pickerSettings[.lineWidth] = width
        runtimeOverlayWindows.forEach { $0.overlayView.currentLineWidth = width }
        if showsFeedback {
            showLineWidthFeedback(width)
        }
    }

    private func showLineWidthFeedback(_ width: CGFloat) {
        let text = String(format: "Line Width: %.2f px", width)
        showFeedback(text, lineColor: overlayView.currentColor, lineWidth: width)
    }

    private func scrollWheelForFontSize(with event: NSEvent) {
        let scrollDelta = event.scrollingDeltaY
        guard scrollDelta != 0 else { return }

        let increment: CGFloat = scrollDelta > 0 ? 1 : -1
        let base = selectedLabelFontSize ?? pickerSettings[.textFontSize]
        let size = (base + increment).clamped(to: textAnnotationFontSizeRange)
        applyTextFontSize(size)
    }

    func applyTextFontSize(_ requestedSize: CGFloat, showsFeedback: Bool = true) {
        let size = requestedSize.clamped(to: textAnnotationFontSizeRange)

        // A placed label resizes from the same entry points as the Text tool: ladder,
        // picker, and Cmd+scroll. Sizing one label leaves the size of the next one alone.
        if sizesSelectedLabel {
            guard size != overlayView.selectedTextFontSize() else { return }
            overlayView.setSelectedTextFontSize(size)
            if showsFeedback {
                showFontSizeFeedback(size)
            }
            return
        }

        guard size != pickerSettings[.textFontSize]
            || runtimeOverlayWindows.contains(where: {
                $0.overlayView.activeTextField != nil
                    && $0.overlayView.currentTextAnnotation?.fontSize != size
            })
        else { return }
        pickerSettings[.textFontSize] = size

        runtimeOverlayWindows.forEach { $0.overlayView.setActiveTextFontSize(size) }

        if showsFeedback {
            showFontSizeFeedback(size)
        }
    }

    func stepTextFontSize(_ direction: Int) {
        let currentSize =
            overlayView.currentTextAnnotation?.fontSize
            ?? selectedLabelFontSize
            ?? pickerSettings[.textFontSize]
        applyTextFontSize(
            QuickPickerView.steppedValue(
                in: QuickPickerView.fontSizeOptions,
                current: currentSize,
                direction: direction))
    }

    func toggleTextBackground() {
        let enabled = !(overlayView.currentTextAnnotation?.hasBackground
            ?? pickerSettings[.textBackground])
        pickerSettings[.textBackground] = enabled

        runtimeOverlayWindows.forEach { $0.overlayView.currentTextAnnotation?.hasBackground = enabled }

        showFeedback(enabled ? "Label background on" : "Label background off")
    }

    private func showFontSizeFeedback(_ size: CGFloat) {
        showFeedback(String(format: "Font Size: %.0f pt", size))
    }

    private func scrollWheelForCounterSize(with event: NSEvent) {
        let scrollDelta = event.scrollingDeltaY
        guard scrollDelta != 0 else { return }

        let increment: CGFloat = scrollDelta > 0 ? 1 : -1
        let size =
            (pickerSettings[.counterFontSize] + increment)
            .clamped(to: counterFontSizeRange)
        applyCounterFontSize(size)
    }

    func applyCounterFontSize(_ size: CGFloat, showsFeedback: Bool = true) {
        guard size != pickerSettings[.counterFontSize] else { return }
        pickerSettings[.counterFontSize] = size
        if showsFeedback {
            showCounterSizeFeedback(size)
        }
    }

    private func showCounterSizeFeedback(_ size: CGFloat) {
        showFeedback(String(format: "Counter Size: %.0f pt", size))
    }

    private func stepActiveLadder(_ direction: Int) {
        if isTextSizingContext {
            stepTextFontSize(direction)
            return
        }

        if overlayView.currentTool == .counter {
            applyCounterFontSize(
                QuickPickerView.steppedValue(
                    in: QuickPickerView.counterSizeOptions,
                    current: pickerSettings[.counterFontSize],
                    direction: direction))
            return
        }

        applyLineWidth(
            QuickPickerView.steppedValue(
                in: QuickPickerView.widthOptions,
                current: overlayView.currentLineWidth,
                direction: direction))
    }
    
    private func toggleBackgroundDimming(with chord: KeyChord) {
        guard !chord.isRepeat else { return }
        let manager = CursorHighlightManager.shared
        manager.toggleBackgroundDimmingFromShortcut()
        showDimmingFeedback(manager.backgroundDimmingEnabled)
    }

    func showDimmingFeedback(_ enabled: Bool) {
        showToggleFeedback(enabled ? "Dimming On" : "Dimming Off", icon: enabled ? "🌘" : "☀️")
    }

    func showToggleFeedback(_ text: String, icon: String) {
        let hideToolFeedback = pickerSettings[.hideToolFeedback]
        guard !hideToolFeedback else { return }
        showFeedback("\(icon) \(text)")
    }

    func showColorFeedback(_ slot: PaletteSlot) {
        let hideToolFeedback = pickerSettings[.hideToolFeedback]
        guard !hideToolFeedback else { return }
        showFeedback(
            "🎨 \(overlayView.palette.name(of: slot))",
            lineColor: overlayView.palette.color(of: slot),
            lineWidth: overlayView.currentLineWidth)
    }

    func showToolFeedback(_ tool: ToolType) {
        // Check if tool feedback is hidden in settings (default: false, meaning show feedback)
        let hideToolFeedback = pickerSettings[.hideToolFeedback]
        guard !hideToolFeedback else { return }

        let toolName: String
        let icon: String

        switch tool {
        case .pen:
            toolName = "Pen"
            icon = "✒️"
        case .arrow:
            toolName = "Arrow"
            icon = "➡️"
        case .line:
            toolName = "Line"
            icon = "📏"
        case .highlighter:
            toolName = "Highlighter"
            icon = "🟨"
        case .rectangle:
            toolName = "Rectangle"
            icon = "🔲"
        case .circle:
            toolName = "Oval"
            icon = "⭕"
        case .filledRectangle:
            toolName = "Filled Rectangle"
            icon = "⬛"
        case .filledCircle:
            toolName = "Filled Oval"
            icon = "⚫"
        case .redact:
            toolName = "Redact"
            icon = "🕶️"
        case .counter:
            toolName = "Counter"
            icon = "🔢"
        case .text:
            toolName = "Text"
            icon = "📝"
        case .select:
            toolName = "Select"
            icon = "👆"
        case .eraser:
            toolName = "Eraser"
            icon = "🧹"
        }

        let currentWidth = overlayView.currentLineWidth

        switch tool {
        case .pen, .arrow, .line, .highlighter, .rectangle, .circle, .filledRectangle, .filledCircle:
            let widthText = String(format: "%.2f px", currentWidth)
            let text = "\(icon) \(toolName) • \(widthText)"
            showFeedback(text, lineColor: overlayView.currentColor, lineWidth: currentWidth)
        case .redact, .counter, .text, .select, .eraser:
            let text = "\(icon) \(toolName)"
            showFeedback(text, lineColor: overlayView.currentColor)
        }
    }
    
    /// Shows a feedback message at the bottom center of the screen
    /// - Parameters:
    ///   - text: The message to display
    ///   - duration: How long to show the message (default: 1.5 seconds)
    ///   - fadeOutDuration: How long the fade out animation takes (default: 0.5 seconds)
    ///   - lineColor: Optional line color for preview (default: nil for no line)
    ///   - lineWidth: Optional line width for preview (default: nil for no line)
    
    private func showFeedback(
        _ text: String,
        duration: TimeInterval = 1.5,
        fadeOutDuration: TimeInterval = 0.5,
        lineColor: NSColor? = nil,
        lineWidth: CGFloat? = nil
    ) {
        removePreviousFeedback()
        
        let containerView = createFeedbackContainer(
            text: text,
            lineColor: lineColor,
            lineWidth: lineWidth
        )
        
        overlayView.addSubview(containerView)
        currentFeedbackView = containerView
        
        scheduleFeedbackRemoval(
            containerView: containerView,
            duration: duration,
            fadeOutDuration: fadeOutDuration
        )
    }
    
    private func removePreviousFeedback() {
        feedbackRemovalTask?.cancel()
        
        if let previousView = currentFeedbackView {
            previousView.removeFromSuperview()
            currentFeedbackView = nil
        }
    }
    
    private func createFeedbackContainer(
        text: String,
        lineColor: NSColor?,
        lineWidth: CGFloat?
    ) -> NSView {
        let feedbackLabel = createFeedbackLabel(text: text)
        let containerWidth = feedbackContainerWidth(fitting: feedbackLabel)
        let containerHeight: CGFloat = (lineWidth != nil) ? 80 : 50
        let containerFrame = calculateFeedbackContainerFrame(
            width: containerWidth,
            height: containerHeight,
            lineWidth: lineWidth
        )
        
        let containerView = NSView(frame: containerFrame)
        configureFeedbackContainerStyle(containerView)

        layoutFeedbackLabel(feedbackLabel, containerWidth: containerWidth, containerHeight: containerHeight)
        containerView.addSubview(feedbackLabel)
        
        if let lineColor = lineColor, let lineWidth = lineWidth {
            let lineView = createLinePreview(
                lineColor: lineColor,
                lineWidth: lineWidth,
                containerWidth: containerWidth
            )
            containerView.addSubview(lineView)
        }
        
        return containerView
    }
    
    /// Wide enough for the whole message, so a file name or a sentence is never cut short.
    /// Only a message wider than the display is capped, and its label truncates in the middle.
    private func feedbackContainerWidth(fitting label: NSTextField) -> CGFloat {
        let labelPadding: CGFloat = 10
        let extraMargin: CGFloat = 40
        let screenMargin: CGFloat = 20

        let minWidth: CGFloat = 150
        let maxWidth = max(minWidth, frame.width - screenMargin * 2)
        // The cell's own size includes its text insets, which a bare string measurement misses.
        let fittedWidth = (label.cell?.cellSize.width ?? label.fittingSize.width).rounded(.up)
        let calculatedWidth = fittedWidth + (labelPadding * 2) + extraMargin

        return min(max(minWidth, calculatedWidth), maxWidth)
    }
    
    private func calculateFeedbackContainerFrame(
        width: CGFloat,
        height: CGFloat,
        lineWidth: CGFloat?
    ) -> NSRect {
        let bottomPadding = feedbackBottomPadding
        let extraLinePadding = lineWidth != nil ? max(0, lineWidth! / 2) : 0
        
        return NSRect(
            x: (frame.width - width) / 2,
            y: bottomPadding + extraLinePadding,
            width: width,
            height: height
        )
    }
    
    private func configureFeedbackContainerStyle(_ containerView: NSView) {
        containerView.wantsLayer = true

        // Respect system appearance (Dark Mode vs Light Mode)
        let isDarkMode = isDarkModeActive()
        let backgroundColor: NSColor = isDarkMode
            ? NSColor.black.withAlphaComponent(0.75)
            : NSColor.white.withAlphaComponent(0.85)

        containerView.layer?.backgroundColor = backgroundColor.cgColor
        containerView.layer?.cornerRadius = 8
    }
    
    private func createFeedbackLabel(text: String) -> NSTextField {
        let feedbackLabel = NSTextField(labelWithString: text)
        feedbackLabel.font = NSFont.boldSystemFont(ofSize: 24)
        feedbackLabel.backgroundColor = .clear
        feedbackLabel.isBordered = false
        feedbackLabel.isEditable = false
        feedbackLabel.isSelectable = false
        feedbackLabel.alignment = .center
        feedbackLabel.maximumNumberOfLines = 1
        feedbackLabel.cell?.usesSingleLineMode = true
        // Only reached when the message is wider than the display. The middle goes, so the
        // start of the message and the end of a file name both stay readable.
        feedbackLabel.lineBreakMode = .byTruncatingMiddle

        // Set text color based on system appearance
        feedbackLabel.textColor = isDarkModeActive() ? .white : .black
        return feedbackLabel
    }

    private func layoutFeedbackLabel(_ label: NSTextField, containerWidth: CGFloat, containerHeight: CGFloat) {
        let labelPadding: CGFloat = 10
        let textVerticalPadding: CGFloat = 10
        let height = (label.cell?.cellSize.height ?? label.fittingSize.height).rounded(.up)
        label.frame = NSRect(
            x: labelPadding,
            y: containerHeight - height - textVerticalPadding,
            width: containerWidth - (labelPadding * 2),
            height: height
        )
    }
    
    private func createLinePreview(
        lineColor: NSColor,
        lineWidth: CGFloat,
        containerWidth: CGFloat
    ) -> LinePreviewView {
        let labelPadding: CGFloat = 10
        let textVerticalPadding: CGFloat = 10
        
        let lineView = LinePreviewView(frame: NSRect(
            x: labelPadding,
            y: textVerticalPadding,
            width: containerWidth - (labelPadding * 2),
            height: max(lineWidth, 10)
        ))
        lineView.lineColor = lineColor
        lineView.lineWidth = lineWidth
        
        return lineView
    }
    
    private func isDarkModeActive() -> Bool {
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func scheduleFeedbackRemoval(
        containerView: NSView,
        duration: TimeInterval,
        fadeOutDuration: TimeInterval
    ) {
        let totalDuration = duration + fadeOutDuration
        let removalTask = DispatchWorkItem { [weak self, weak containerView] in
            guard let view = containerView else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = fadeOutDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                view.animator().alphaValue = 0
            }, completionHandler: {
                view.removeFromSuperview()
                if self?.currentFeedbackView == view {
                    self?.currentFeedbackView = nil
                }
            })
        }
        
        feedbackRemovalTask = removalTask
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: removalTask)
        
        // Schedule removal in case animation doesn't complete
        DispatchQueue.main.asyncAfter(deadline: .now() + totalDuration + 0.5) { [weak self, weak containerView] in
            guard let view = containerView else { return }
            if view.superview != nil {
                view.removeFromSuperview()
                if self?.currentFeedbackView == view {
                    self?.currentFeedbackView = nil
                }
            }
        }
    }
    
    // MARK: - Keyboard Commands for Copy/Paste/Cut/Duplicate
    
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !overlayView.isReadOnlyMode else { return false }
        guard let chord = KeyChord(event: event) else {
            return super.performKeyEquivalent(with: event)
        }
        if let regionPicker {
            return regionPicker.handleKey(chord)
        }
        if handleQuickPickerKeyDown(chord) || handleOverlayShortcut(chord) { return true }

        // Command + Delete deletes to the start of the line while a label is being typed. Hand it
        // to the editor here: AppKit offers a declined key equivalent to the status menu next,
        // whose Clear All item would take it.
        if isEditingAnnotationText, ShortcutBinding("\u{7f}", modifiers: .command).matches(chord) {
            let editor = overlayView.activeTextField?.currentEditor() ?? (firstResponder as? NSText)
            editor?.keyDown(with: event)
            return true
        }

        // Command+W closes the overlay, following the layout's Command layer (see `KeyChord`).
        // It runs here, ahead of the text field and `keyDown`, so it also works while a label is
        // being typed.
        if ShortcutBinding("w", modifiers: .command)
            .matches(chord, on: .command, ignoring: [.shift, .option, .control])
        {
            AppDelegate.shared?.closeOverlay()
            return true
        }

        // Selection commands accept any extra modifiers. Command-B accepts only Shift.
        let selectionCommand = ["a", "c", "x", "v", "d"].first {
            ShortcutBinding($0, modifiers: .command).matches(chord, ignoring: [.shift, .option, .control])
        }
        let isTextBackgroundCommand = ShortcutBinding("b", modifiers: .command).matches(chord, ignoring: .shift)

        switch selectionCommand ?? (isTextBackgroundCommand ? "b" : nil) {
        case "a":
            // Defer to text field when editing text
            if overlayView.activeTextField != nil {
                return super.performKeyEquivalent(with: event)
            }

            let hasAnnotations = !overlayView.arrows.isEmpty || !overlayView.lines.isEmpty ||
                                !overlayView.paths.isEmpty || !overlayView.highlightPaths.isEmpty ||
                                !overlayView.rectangles.isEmpty || !overlayView.circles.isEmpty ||
                                !overlayView.textAnnotations.isEmpty || !overlayView.counterAnnotations.isEmpty

            if hasAnnotations {
                if overlayView.currentTool != .select {
                    AppDelegate.shared?.enableSelectMode(NSMenuItem())
                }
                overlayView.selectAllObjects()
            }

            return true

        case "c":
            guard overlayView.currentTool == .select else {
                return super.performKeyEquivalent(with: event)
            }
            overlayView.copySelectedObjects()
            return true

        case "x":
            guard overlayView.currentTool == .select else {
                return super.performKeyEquivalent(with: event)
            }
            overlayView.cutSelectedObjects()
            return true

        case "v":
            guard overlayView.currentTool == .select else {
                return super.performKeyEquivalent(with: event)
            }
            overlayView.pasteObjects()
            return true

        case "d":
            guard overlayView.currentTool == .select else {
                return super.performKeyEquivalent(with: event)
            }
            overlayView.duplicateSelectedObjects()
            return true

        case "b":
            // Command-B toggles the label background whenever the text tool is in play,
            // with or without an active field. Bare "b" stays Toggle Board; that path runs
            // in keyDown and only fires when no modifier is held.
            guard overlayView.currentTool == .text || overlayView.activeTextField != nil else {
                return super.performKeyEquivalent(with: event)
            }
            toggleTextBackground()
            return true


        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}

// Helper view to draw a line preview in the feedback overlay
class LinePreviewView: NSView {
    var lineColor: NSColor = .white
    var lineWidth: CGFloat = 3.0
    
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        
        let path = NSBezierPath()
        let startPoint = NSPoint(x: 0, y: bounds.midY)
        let endPoint = NSPoint(x: bounds.width, y: bounds.midY)
        
        path.move(to: startPoint)
        path.line(to: endPoint)
        
        lineColor.setStroke()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.stroke()
    }
}
