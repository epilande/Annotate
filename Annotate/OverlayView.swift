import Cocoa

/// Custom text field that intercepts Cmd+Enter to prevent system alert sound
@MainActor
class AnnotationTextField: NSTextField {
    var onCommandReturn: (() -> Void)?
    var onFontSizeStep: ((Int) -> Void)?
    var onToggleBackground: (() -> Void)?

    /// The unclamped left-edge x the field targets before any right-edge shifting. Set when
    /// the field is created so that shrinking text after a left-shift can move it back toward
    /// its natural position instead of staying stuck to the left.
    var anchorX: CGFloat = 0

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, let color = textColor, let editor = currentEditor() {
            AnnotationTextEditorContrast.apply(to: editor, textColor: color)
        }
        return accepted
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) {
            if event.keyCode == 36 {
                onCommandReturn?()
                return true
            }
            // Shift is allowed because Command-Shift-equals is how "+" is typed on a US
            // layout, but Option and Control belong to other key equivalents.
            if let chord = KeyChord(event: event) {
                func matches(_ keys: String...) -> Bool {
                    keys.contains { ShortcutBinding($0, modifiers: .command).matches(chord, ignoring: .shift) }
                }
                if matches("=", "+") {
                    onFontSizeStep?(1)
                    return true
                }
                if matches("-", "_") {
                    onFontSizeStep?(-1)
                    return true
                }
                if matches("b") {
                    onToggleBackground?()
                    return true
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Custom text field cell that adds padding/insets to the text drawing area
class PaddedTextFieldCell: NSTextFieldCell {
    private let padding = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)

    private func insetRect(for rect: NSRect) -> NSRect {
        NSRect(
            x: rect.origin.x + padding.left,
            y: rect.origin.y + padding.top,
            width: rect.width - padding.left - padding.right,
            height: rect.height - padding.top - padding.bottom
        )
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        super.drawingRect(forBounds: insetRect(for: rect))
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: insetRect(for: rect), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
        applyEditorContrast(to: textObj)
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: insetRect(for: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
        applyEditorContrast(to: textObj)
    }

    override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
        let editor = super.setUpFieldEditorAttributes(textObj)
        applyEditorContrast(to: editor)
        return editor
    }

    private func applyEditorContrast(to editor: NSText) {
        guard let color = textColor else { return }
        AnnotationTextEditorContrast.apply(to: editor, textColor: color)
    }
}

@MainActor
class OverlayView: NSView, NSTextFieldDelegate {
    var adaptColorsToBoardType: Bool = true

    /// Everything committed to the canvas. Any change redraws the view.
    var document = OverlayDocument() {
        didSet {
            needsDisplay = true
            updateHandleCursorRects()
        }
    }

    var arrows: [Arrow] {
        get { document.arrows }
        _modify { yield &document.arrows }
    }
    var currentArrow: Arrow? {
        didSet { invalidateLivePreview(oldValue.map(\.redrawBounds), currentArrow.map(\.redrawBounds)) }
    }

    var lines: [Line] {
        get { document.lines }
        _modify { yield &document.lines }
    }
    var currentLine: Line? {
        didSet { invalidateLivePreview(oldValue.map(\.redrawBounds), currentLine.map(\.redrawBounds)) }
    }

    var paths: [DrawingPath] {
        get { document.paths }
        _modify { yield &document.paths }
    }
    var currentPath: DrawingPath?

    var highlightPaths: [DrawingPath] {
        get { document.highlightPaths }
        _modify { yield &document.highlightPaths }
    }
    var currentHighlight: DrawingPath?
    private var currentPathBezier: NSBezierPath?
    private var currentHighlightBezier: NSBezierPath?

    var rectangles: [Rectangle] {
        get { document.rectangles }
        _modify { yield &document.rectangles }
    }
    var currentRectangle: Rectangle? {
        didSet { invalidateLivePreview(oldValue.map(\.redrawBounds), currentRectangle.map(\.redrawBounds)) }
    }

    /// Supplies pixels for pixelate/blur redactions. Tests swap in a stub so drawing a
    /// redaction never asks for Screen Recording access.
    var redactionSampler: RedactionSampling = ScreenSampler.shared
    /// Capture of this overlay's display that every sample is cropped from. A full-display
    /// capture weighs tens of megabytes, so it is held only while a redaction drag is active
    /// or samples are outstanding, then released.
    private(set) var redactionSnapshot: DisplaySnapshot?
    private(set) var isCapturingSnapshot = false
    /// Only one filter pass runs at a time. The next pass reads the newest geometry, so
    /// drag positions that went by while a pass ran are skipped rather than queued.
    private(set) var isFilteringSamples = false
    /// Set while a pixelate or blur redaction is being drawn or moved, which keeps the
    /// snapshot alive between drag events.
    private(set) var isRedactionDragActive = false
    /// Bumped when outstanding captures and filters must be ignored (overlay hidden, Clear
    /// All), so their results never land on what is there now.
    private var redactionSampleGeneration = 0
    /// Bumped per drag. Only results from the current drag may update a dragged redaction
    /// whose bounds have moved on since the request.
    private var redactionDragID = 0
    /// Keeps a drag from retrying a failed capture on every mouse event.
    private var snapshotFailedDuringDrag = false
    /// Samples that could not be made. A failed key is not retried on every redraw; the set
    /// clears on Clear All and after any successful capture, and a moved rectangle gets a
    /// new key anyway.
    private var failedSampleKeys: Set<RedactionSampleKey> = []

    var circles: [Circle] {
        get { document.circles }
        _modify { yield &document.circles }
    }
    var currentCircle: Circle? {
        didSet { invalidateLivePreview(oldValue.map(\.redrawBounds), currentCircle.map(\.redrawBounds)) }
    }

    var textAnnotations: [TextAnnotation] {
        get { document.textAnnotations }
        _modify { yield &document.textAnnotations }
    }
    /// Annotation being created/edited; holds color and font size for finalize. Not rendered.
    var currentTextAnnotation: TextAnnotation?
    var activeTextField: NSTextField?
    var originalTextPosition: NSPoint?
    var draggedTextAnnotationIndex: Int?
    var dragOffset: NSPoint?
    var editingTextAnnotationIndex: Int? {
        get { document.editingTextAnnotationIndex }
        _modify { yield &document.editingTextAnnotationIndex }
    }

    /// Index of the label written by the last `finalizeTextAnnotation` call, or nil when that
    /// call committed nothing. Lets `commitTextField` select what the user just placed.
    private(set) var lastCommittedTextIndex: Int?

    var counterAnnotations: [CounterAnnotation] {
        get { document.counterAnnotations }
        _modify { yield &document.counterAnnotations }
    }
    var nextCounterNumber: Int {
        get { document.nextCounterNumber }
        _modify { yield &document.nextCounterNumber }
    }

    let eraserRadius: CGFloat = 12.0

    var selectedObjects: Set<SelectedObject> {
        get { document.selectedObjects }
        _modify { yield &document.selectedObjects }
    }
    var selectionDragOffset: NSPoint? {
        get { document.selectionDragOffset }
        _modify { yield &document.selectionDragOffset }
    }
    var selectionOriginalData: [SelectedObject: Any] {
        get { document.selectionOriginalData }
        _modify { yield &document.selectionOriginalData }
    }

    var isDrawingSelectionRect: Bool {
        get { document.isDrawingSelectionRect }
        _modify { yield &document.isDrawingSelectionRect }
    }
    var selectionRectStart: NSPoint? {
        get { document.selectionRectStart }
        _modify { yield &document.selectionRectStart }
    }
    var selectionRectEnd: NSPoint? {
        get { document.selectionRectEnd }
        _modify { yield &document.selectionRectEnd }
    }

    /// The handle being dragged, plus what it resizes as it was at mouse down. Every drag event
    /// measures against that start state, so a gesture cannot accumulate rounding drift across
    /// frames. The annotation is found by its id, so deletes and fade compaction mid-gesture cannot
    /// point it at another one.
    var resizeHandle: ResizeHandle?
    var resizeStart: ResizeGesture?

    enum ResizeGesture {
        /// A label's width, with the selection box its handles were drawn on.
        case label(original: TextAnnotation, bounds: NSRect)
        /// A rectangle, oval or redaction, with where the pointer pressed.
        case shape(id: UUID, resize: BoxResize, press: NSPoint)
        /// One end of a line or arrow, with where the pointer pressed.
        case line(id: UUID, move: EndpointMove, press: NSPoint)
    }

    /// Where the label being resized sits in `textAnnotations` right now.
    private var resizingTextIndex: Int? {
        guard case .label(let original, _) = resizeStart else { return nil }
        return textAnnotations.firstIndex { $0.id == original.id }
    }

    /// Where a Text-tool press on empty canvas began. Dragging from there far enough turns
    /// the click into a fixed-width box, whose outline is `textBoxDraftRect` until release.
    var textBoxDragStart: NSPoint?
    var textBoxDraftRect: NSRect? {
        didSet {
            invalidateLivePreview(
                oldValue.map(redrawBounds(forTextBoxDraft:)),
                textBoxDraftRect.map(redrawBounds(forTextBoxDraft:)))
        }
    }
    static let textBoxDraftLineWidth: CGFloat = 1.5

    /// Drops a Text-tool box drag in progress, so its mouse-up opens nothing.
    func cancelTextBoxDrag() {
        guard textBoxDragStart != nil || textBoxDraftRect != nil else { return }
        textBoxDragStart = nil
        textBoxDraftRect = nil
    }

    var clipboard: [ClipboardItem] = []
    var lastMousePosition: NSPoint = .zero

    var currentColor: NSColor = .systemRed {
        didSet { notifyToolbarChanged() }
    }
    var currentTool: ToolType = .pen {
        didSet {
            // A tool change mid-drag ends a resize where it is, so its mouse-up or the next
            // gesture under any tool cannot pick it up again.
            if currentTool != oldValue {
                endResize()
                updateHandleCursorRects()
            }
            notifyToolbarChanged()
        }
    }
    var currentLineWidth: CGFloat = 3.0 {
        didSet { notifyToolbarChanged() }
    }

    var fadeMode: Bool = true {
        // Whatever has finished fading goes before Persist could bring it back.
        willSet { if fadeMode && !newValue { compactExpiredAnnotations() } }
        didSet {
            notifyToolbarChanged()
            guard fadeMode != oldValue else { return }
            // Anything caught mid-fade by a switch to Persist eases back to full strength.
            let now = fadeClock()
            persistRestoreStart = !fadeMode && isAnythingDimmed(at: now) ? now : nil
            redrawAllAnnotations()
            (window as? OverlayWindow)?.stopFadeLoop()
            startFadeLoopIfNeeded()
        }
    }
    /// Seconds an annotation holds at full opacity in Fade Mode. `AppDelegate` keeps it in step
    /// with the Fade Delay setting.
    var fadeDelay: CFTimeInterval = defaultFadeDelay {
        didSet {
            guard fadeMode, fadeDelay != oldValue else { return }
            // Something mid-fade can be back in its hold now, or the other way around, and the
            // scheduled tick may come too late.
            redrawAllAnnotations()
            if !isFadeFrozen { startFadeLoopIfNeeded() }
        }
    }
    /// How long the fade-out after the hold takes. Not configurable.
    let fadeOutDuration: CFTimeInterval = 0.625
    /// Age at which an annotation is gone in Fade Mode.
    var fadeDuration: CFTimeInterval { fadeDelay + fadeOutDuration }
    /// The time fade alphas and expiry are measured at. Test hook: production keeps the media
    /// clock that creation times are stamped with.
    var fadeClock: () -> CFTimeInterval = CACurrentMediaTime
    /// The running clock while `freezeFade()` holds `fadeClock` still, or nil.
    private var clockBeforeFreeze: (() -> CFTimeInterval)?
    /// Whether `freezeFade()` is holding every annotation at its current fade.
    var isFadeFrozen: Bool { clockBeforeFreeze != nil }
    /// How long annotations caught mid-fade take to return to full strength after a switch
    /// to Persist.
    let persistRestoreDuration: CFTimeInterval = 0.15
    /// When Persist began easing dimmed annotations back, or nil when nothing was dimmed.
    private var persistRestoreStart: CFTimeInterval?

    /// The fade settings as one value, which the renderer and expiry both measure against.
    var fade: FadePolicy {
        FadePolicy(
            isFadeMode: fadeMode,
            delay: fadeDelay,
            outDuration: fadeOutDuration,
            persistRestoreStart: persistRestoreStart,
            persistRestoreDuration: persistRestoreDuration)
    }

    /// Test hook. Production always resolves through `AppDelegate.shared` or `.standard`.
    var pickerUserDefaultsOverride: UserDefaults? {
        didSet {
            paletteOverride = pickerUserDefaultsOverride.map { PaletteStore(settings: SettingsStore(defaults: $0)) }
        }
    }
    private var paletteOverride: PaletteStore?
    /// The palette this overlay's color picker shows and picks from.
    var palette: PaletteStore { paletteOverride ?? .current }

    /// Mirrors `OverlayWindow.pickerSettings` so the view and the window resolve tool
    /// defaults through the same store.
    var pickerSettings: SettingsStore {
        pickerUserDefaultsOverride.map(SettingsStore.init(defaults:)) ?? AppDelegate.shared?.settings ?? .standard
    }
    var isReadOnlyMode: Bool = false {
        didSet { updateHandleCursorRects() }
    }

    private var cursorTrackingArea: NSTrackingArea?

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        updateCursorTrackingArea()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        updateCursorTrackingArea()
    }

    /// Keeps the overlay toolbar in step with the tool, color, width and fade state.
    private func notifyToolbarChanged() {
        (window as? OverlayWindow)?.refreshToolbar()
    }

    // MARK: - Cursor Management

    private static let transparentCursor: NSCursor = {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.clear.setFill()
            rect.fill()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 8, y: 8))
    }()

    private func updateCursorTrackingArea() {
        if let existing = cursorTrackingArea {
            removeTrackingArea(existing)
        }

        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        cursorTrackingArea = trackingArea
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateCursorTrackingArea()
    }

    /// A cursor that replaces every tool and cursor-style cursor on this canvas while set, as
    /// Capture Area's crosshair does while its picker is open. The canvas owns the window's
    /// cursor-update tracking area, so it, not the picker on top, answers cursor updates; left
    /// to itself it would fall back to the arrow.
    var cursorOverride: NSCursor? {
        didSet {
            guard cursorOverride !== oldValue else { return }
            window?.invalidateCursorRects(for: self)
            updateCursor()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        // The pointer just reached this display's overlay, which sends no mouse-moved events, so
        // the cursor effects here can't count on one to start their animation loop.
        if CursorHighlightManager.shared.needsAnimationLoop {
            NotificationCenter.default.post(name: .cursorHighlightNeedsUpdate, object: nil)
        }
        if let cursorOverride {
            cursorOverride.set()
            return
        }
        // Over a handle, the annotation's size is what is about to change. An active cursor style
        // stands in for every cursor but a label's.
        if let handle = resizeHandle ?? self.handle(at: convert(event.locationInWindow, from: nil)),
            handle.isLabelSide || !shouldShowActiveCursorForThisOverlay() {
            Self.cursor(for: handle).set()
            return
        }
        updateCursor()
        if !shouldShowActiveCursorForThisOverlay() && currentTool != .text {
            super.cursorUpdate(with: event)
        }
    }

    private func shouldShowActiveCursorForThisOverlay() -> Bool {
        guard let screen = window?.screen else { return false }
        return CursorHighlightManager.shared.shouldShowActiveCursorOnScreen(screen)
    }

    func updateCursor() {
        if let cursorOverride {
            CursorHighlightManager.shared.showSystemCursor()
            cursorOverride.set()
            return
        }
        // Show I-beam cursor in text mode when no text field is active, on the overlay taking
        // input only: editing the current color in Settings runs this too, with the overlay
        // hidden, in Always-On Mode, or open on another display.
        if currentTool == .text && activeTextField == nil && !isReadOnlyMode
            && window?.isVisible == true && window?.isKeyWindow == true {
            NSCursor.iBeam.set()
            return
        }

        let manager = CursorHighlightManager.shared
        if shouldShowActiveCursorForThisOverlay() {
            Self.transparentCursor.set()
            manager.hideSystemCursor()
        } else {
            manager.showSystemCursor()
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if let cursorOverride {
            addCursorRect(bounds, cursor: cursorOverride)
        } else if currentTool == .text && activeTextField == nil {
            addCursorRect(bounds, cursor: .iBeam)
        } else if shouldShowActiveCursorForThisOverlay() {
            addCursorRect(bounds, cursor: Self.transparentCursor)
        } else {
            for spot in cursorSpots {
                addCursorRect(spot.hitRect, cursor: Self.cursor(for: spot.handle))
            }
        }
    }

    private static func cursor(for handle: ResizeHandle) -> NSCursor {
        guard case let .box(x, y) = handle else {
            // An end of a line goes anywhere, so no resize direction fits it.
            return handle.isLabelSide ? .resizeLeftRight : .crosshair
        }
        guard #available(macOS 15.0, *) else {
            // macOS 14 has no public diagonal resize cursor.
            if x != nil && y != nil { return .crosshair }
            return y == nil ? .resizeLeftRight : .resizeUpDown
        }
        let position: NSCursor.FrameResizePosition =
            switch (x, y) {
            case (.min, .min): .bottomLeft
            case (.max, .min): .bottomRight
            case (.min, .max): .topLeft
            case (.max, .max): .topRight
            case (.min, nil): .left
            case (.max, nil): .right
            case (nil, .min): .bottom
            case (nil, _): .top
            }
        return .frameResize(position: position, directions: .all)
    }

    /// The handles the current cursor rects were made for.
    private var lastCursorSpots: [HandleSpot] = []

    /// Has AppKit ask for the cursor rects again when the handles appear, move or go away.
    /// Waits for a resize in progress to end, since that drag sets the cursor itself. `force` covers
    /// one that ends at its old size, with the pointer off the handle.
    private func updateHandleCursorRects(force: Bool = false) {
        guard resizeHandle == nil else { return }
        let spots = cursorSpots
        guard force || spots != lastCursorSpots else { return }
        lastCursorSpots = spots
        window?.invalidateCursorRects(for: self)
        // The tool and read-only mode show and hide the handles without changing the document.
        redrawAllAnnotations()
    }

    override var undoManager: UndoManager? {
        return window?.undoManager
    }

    /// This display's step in a Clear All that emptied several displays, while that step can
    /// still be undone and redone together with theirs. See `LinkedClear`.
    var clearLink: ClearLink?

    /// Undoes this display's last step. When that step is its part of a Clear All that emptied
    /// several displays, the others get theirs back too.
    func undo() {
        undoOnThisDisplay()?.undo(besides: self)
    }

    /// Redoes this display's last undone step, and a linked Clear All on the other displays.
    func redo() {
        redoOnThisDisplay()?.redo(besides: self)
    }

    /// Undoes this display's last step alone. Returns the linked clear when the step was this
    /// display's part of one.
    @discardableResult
    func undoOnThisDisplay() -> LinkedClear? {
        // A resize still in progress becomes its own step first, so this undoes it.
        endResize()
        // An undone object leaves its index behind in the selection, which would draw a
        // selection box over an object that is no longer there.
        clearSelectionForHistoryStep()
        let linkedClear = undoManager?.canUndo == true ? clearLink?.recordUndo() : nil
        undoManager?.undo()
        startFadeLoopIfNeeded()
        return linkedClear
    }

    /// Redoes this display's last undone step alone. Returns the linked clear when the step was
    /// this display's part of one.
    @discardableResult
    func redoOnThisDisplay() -> LinkedClear? {
        endResize()
        clearSelectionForHistoryStep()
        let linkedClear = undoManager?.canRedo == true ? clearLink?.recordRedo() : nil
        undoManager?.redo()
        startFadeLoopIfNeeded()
        return linkedClear
    }

    /// Drops the selection before an undo or redo reshuffles the annotation arrays.
    private func clearSelectionForHistoryStep() {
        guard !selectedObjects.isEmpty else { return }
        selectedObjects.removeAll()
    }

    /// Holds every annotation at its current fade while Capture Area's picker is open. Fade
    /// Mode's default hold is shorter than a drag, so without this an area would empty before
    /// it was picked. Wraps the clock rather than replacing it, so a test clock keeps running
    /// underneath.
    func freezeFade() {
        guard clockBeforeFreeze == nil else { return }
        let running = fadeClock
        let frozenAt = running()
        clockBeforeFreeze = running
        fadeClock = { frozenAt }
        (window as? OverlayWindow)?.stopFadeLoop()
    }
    /// Drops the selection, and a selection rectangle still being drawn.
    func clearSelection() {
        selectedObjects.removeAll()
        isDrawingSelectionRect = false
        selectionRectStart = nil
        selectionRectEnd = nil
    }


    /// Lets the fade run on the real clock again. Each annotation picks up the fade its age
    /// gives it; creation times stay as they are, since undo finds annotations by them.
    func resumeFade() {
        guard let running = clockBeforeFreeze else { return }
        clockBeforeFreeze = nil
        fadeClock = running
        advanceFade()
        startFadeLoopIfNeeded()
    }

    func startFadeLoopIfNeeded() {
        compactExpiredAnnotations()
        guard isAnythingFading() else { return }
        (window as? OverlayWindow)?.startFadeLoop()
    }

    /// One fade-loop tick. Fading alphas follow the clock rather than the document, so what is
    /// past its hold repaints even when compaction leaves the document as it was. Everything
    /// else looks the same as on the last tick and is left alone.
    func advanceFade() {
        compactExpiredAnnotations()
        // In Persist, only what was dimmed at the switch is easing back.
        guard let time = fadeMode ? fadeClock() : persistRestoreStart else { return }
        for item in fadingItems where time - item.creationTime > fadeDelay {
            let bounds = item.redrawBounds()
            if !bounds.isNull { invalidateLivePreview(nil, bounds) }
        }
    }

    /// Repaints the whole overlay for a change outside the document that alters how every
    /// annotation draws: the fade mode, the fade delay, or board color adaptation.
    private func redrawAllAnnotations() {
        needsDisplay = true
    }

    func registerUndo(action: DrawingAction) {
        let manager = undoManager
        // A new step of this display's own ends its part in a linked Clear All. Steps registered
        // while undoing or redoing only record how to reverse the step being taken.
        if let manager, manager.isUndoRegistrationEnabled, !manager.isUndoing, !manager.isRedoing {
            clearLink = nil
        }
        switch action {
        case .addPath(let path):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    // By id, not last: undoing a delete or an erase appends, so the added
                    // annotation may no longer be last.
                    if let index = target.paths.lastIndex(where: { $0.id == path.id }) {
                        target.paths.remove(at: index)
                        target.registerUndo(action: .removePath(path))
                    }
                }
            }
        case .addArrow(let arrow):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    // By id, not last: undoing a delete or an erase appends, so the added
                    // annotation may no longer be last.
                    if let index = target.arrows.lastIndex(where: { $0.id == arrow.id }) {
                        target.arrows.remove(at: index)
                        target.registerUndo(action: .removeArrow(arrow))
                    }
                }
            }
        case .addLine(let line):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    // By id, not last: undoing a delete or an erase appends, so the added
                    // annotation may no longer be last.
                    if let index = target.lines.lastIndex(where: { $0.id == line.id }) {
                        target.lines.remove(at: index)
                        target.registerUndo(action: .removeLine(line))
                    }
                }
            }
        case .addHighlight(let highlight):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    // By id, not last: undoing a delete or an erase appends, so the added
                    // annotation may no longer be last.
                    if let index = target.highlightPaths.lastIndex(where: { $0.id == highlight.id }) {
                        target.highlightPaths.remove(at: index)
                        target.registerUndo(action: .removeHighlight(highlight))
                    }
                }
            }
        case .removePath(let path):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.paths.append(path)
                    target.registerUndo(action: .addPath(path))
                }
            }
        case .removeArrow(let arrow):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.arrows.append(arrow)
                    target.registerUndo(action: .addArrow(arrow))
                }
            }
        case .removeLine(let line):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.lines.append(line)
                    target.registerUndo(action: .addLine(line))
                }
            }
        case .removeHighlight(let highlight):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.highlightPaths.append(highlight)
                    target.registerUndo(action: .addHighlight(highlight))
                }
            }
        case .addRectangle(let rectangle):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    // By id, not last: in Fade Mode an outline added later can fade out and be
                    // compacted away, leaving a redaction last. Removing that instead would
                    // uncover what it hides.
                    if let index = target.rectangles.lastIndex(where: { $0.id == rectangle.id }) {
                        target.rectangles.remove(at: index)
                        target.registerUndo(action: .removeRectangle(rectangle))
                    }
                }
            }
        case .removeRectangle(let rectangle):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.rectangles.append(rectangle)
                    target.registerUndo(action: .addRectangle(rectangle))
                }
            }
        case .addCircle(let circle):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    // Match by id: Delete Last removes the newest circle of the active tool's
                    // kind, and undoing that appends it, so this circle may not be last.
                    if let index = target.circles.lastIndex(where: { $0.id == circle.id }) {
                        target.circles.remove(at: index)
                        target.registerUndo(action: .removeCircle(circle))
                    }
                }
            }
        case .removeCircle(let circle):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.circles.append(circle)
                    target.registerUndo(action: .addCircle(circle))
                }
            }
        case .addText(let annotation):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    if let index = target.textAnnotations.lastIndex(where: { $0.id == annotation.id }) {
                        target.textAnnotations.remove(at: index)
                        target.registerUndo(action: .removeText(annotation))
                    }
                }
            }
        case .removeText(let annotation):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.textAnnotations.append(annotation)
                    target.registerUndo(action: .addText(annotation))
                }
            }
        case let .moveText(id, oldPosition, newPosition):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    if let index = target.textAnnotations.firstIndex(where: { $0.id == id }) {
                        target.textAnnotations[index].position = oldPosition
                        target.registerUndo(action: .moveText(id, newPosition, oldPosition))
                    }
                }
            }
        case .resizeText(let from, let to):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    // By identity, not index: deletes, undo and fade compaction all move
                    // labels around. A label that has faded away has nothing to restore.
                    guard let index = target.textAnnotations.firstIndex(where: { $0.id == from.id })
                    else { return }
                    target.textAnnotations[index] = from
                    target.registerUndo(action: .resizeText(to, from))
                }
            }
        case let .moveArrow(id, fromStart, fromEnd, toStart, toEnd):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    if let index = target.arrows.firstIndex(where: { $0.id == id }) {
                        target.arrows[index].startPoint = fromStart
                        target.arrows[index].endPoint = fromEnd
                        target.registerUndo(action: .moveArrow(id, toStart, toEnd, fromStart, fromEnd))
                    }
                }
            }
        case let .moveLine(id, fromStart, fromEnd, toStart, toEnd):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    if let index = target.lines.firstIndex(where: { $0.id == id }) {
                        target.lines[index].startPoint = fromStart
                        target.lines[index].endPoint = fromEnd
                        target.registerUndo(action: .moveLine(id, toStart, toEnd, fromStart, fromEnd))
                    }
                }
            }
        case let .moveRectangle(id, fromStart, fromEnd, toStart, toEnd):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    if let index = target.rectangles.firstIndex(where: { $0.id == id }) {
                        target.rectangles[index].startPoint = fromStart
                        target.rectangles[index].endPoint = fromEnd
                        target.rectangles[index].sample = nil
                        target.registerUndo(action: .moveRectangle(id, toStart, toEnd, fromStart, fromEnd))
                    }
                }
            }
        case let .moveCircle(id, fromStart, fromEnd, toStart, toEnd):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    // By id, since deleting an circle or undoing that shifts the indices.
                    if let index = target.circles.firstIndex(where: { $0.id == id }) {
                        target.circles[index].startPoint = fromStart
                        target.circles[index].endPoint = fromEnd
                        target.registerUndo(action: .moveCircle(id, toStart, toEnd, fromStart, fromEnd))
                    }
                }
            }
        case let .movePath(id, delta):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    if let index = target.paths.firstIndex(where: { $0.id == id }) {
                        // Undo: move back by negative delta
                        Self.translate(&target.paths[index], by: NSPoint(x: -delta.x, y: -delta.y))
                        target.rebuildPathGeometry(&target.paths[index])
                        target.registerUndo(action: .movePath(id, NSPoint(x: -delta.x, y: -delta.y)))
                    }
                }
            }
        case let .moveHighlight(id, delta):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    if let index = target.highlightPaths.firstIndex(where: { $0.id == id }) {
                        // Undo: move back by negative delta
                        Self.translate(&target.highlightPaths[index], by: NSPoint(x: -delta.x, y: -delta.y))
                        target.rebuildPathGeometry(&target.highlightPaths[index])
                        target.registerUndo(action: .moveHighlight(id, NSPoint(x: -delta.x, y: -delta.y)))
                    }
                }
            }
        case let .moveCounter(id, from, to):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    if let index = target.counterAnnotations.firstIndex(where: { $0.id == id }) {
                        target.counterAnnotations[index].position = from
                        target.registerUndo(action: .moveCounter(id, to, from))
                    }
                }
            }
        case .addCounter(let counter):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    if let index = target.counterAnnotations.lastIndex(where: { $0.id == counter.id }) {
                        target.counterAnnotations.remove(at: index)
                        target.nextCounterNumber = max(1, target.nextCounterNumber - 1)
                        target.registerUndo(action: .removeCounter(counter))
                    }
                }
            }
        case .removeCounter(let counter):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.counterAnnotations.append(counter)
                    target.nextCounterNumber = max(target.nextCounterNumber, counter.number + 1)
                    target.registerUndo(action: .addCounter(counter))
                }
            }
        case .clearAll(
            let paths, let arrows, let lines, let highlights, let rectangles, let circles,
            let textAnnotations,
            let counterAnnotations):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.paths = paths
                    target.arrows = arrows
                    target.lines = lines
                    target.highlightPaths = highlights
                    target.rectangles = rectangles
                    target.circles = circles
                    target.textAnnotations = textAnnotations
                    target.counterAnnotations = counterAnnotations
                    target.nextCounterNumber =
                        counterAnnotations.map { $0.number }.max().map { $0 + 1 } ?? 1
                    // Redo clears through the same path as Clear All, so the Undo after it has
                    // what Redo removed to restore.
                    target.undoManager?.registerUndo(withTarget: target) { target in
                        MainActor.assumeIsolated { target.clearContents() }
                    }
                }
            }
        case .pasteObjects(_):
            // Paste undo is handled by individual add actions for each pasted object
            break
        case .cutObjects(_):
            // Cut undo is handled by individual remove actions for each cut object
            break
        case .eraseAnnotations(
            let paths, let arrows, let lines, let highlights, let rectangles, let circles,
            let textAnnotations, let counterAnnotations):
            // Reciprocal undo pattern: eraseAnnotations ↔ restoreAnnotations
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.paths.append(contentsOf: paths)
                    target.arrows.append(contentsOf: arrows)
                    target.lines.append(contentsOf: lines)
                    target.highlightPaths.append(contentsOf: highlights)
                    target.rectangles.append(contentsOf: rectangles)
                    target.circles.append(contentsOf: circles)
                    target.textAnnotations.append(contentsOf: textAnnotations)
                    target.counterAnnotations.append(contentsOf: counterAnnotations)
                    target.nextCounterNumber =
                        target.counterAnnotations.map { $0.number }.max().map { $0 + 1 } ?? 1
                    target.registerUndo(action: .restoreAnnotations(
                        paths, arrows, lines, highlights, rectangles, circles, textAnnotations, counterAnnotations
                    ))
                }
            }
        case .restoreAnnotations(
            let paths, let arrows, let lines, let highlights, let rectangles, let circles,
            let textAnnotations, let counterAnnotations):
            manager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.paths.removeAll { item in paths.contains(item) }
                    target.arrows.removeAll { item in arrows.contains(item) }
                    target.lines.removeAll { item in lines.contains(item) }
                    target.highlightPaths.removeAll { item in highlights.contains(item) }
                    target.rectangles.removeAll { item in rectangles.contains(item) }
                    target.circles.removeAll { item in circles.contains(item) }
                    target.textAnnotations.removeAll { item in textAnnotations.contains(item) }
                    target.counterAnnotations.removeAll { item in counterAnnotations.contains(item) }
                    target.nextCounterNumber =
                        target.counterAnnotations.map { $0.number }.max().map { $0 + 1 } ?? 1
                    target.registerUndo(action: .eraseAnnotations(
                        paths, arrows, lines, highlights, rectangles, circles, textAnnotations, counterAnnotations
                    ))
                }
            }
        }
    }

    func beginFreehandStroke(_ stroke: DrawingPath, tool: ToolType) {
        var stroke = stroke
        stroke.bezierPath = AnnotationRenderer.makeBezierPath(points: stroke.points)
        stroke.recacheBounds()
        switch tool {
        case .pen:
            currentPath = stroke
            currentPathBezier = stroke.bezierPath
        case .highlighter:
            currentHighlight = stroke
            currentHighlightBezier = stroke.bezierPath
        default:
            preconditionFailure("Freehand strokes require pen or highlighter")
        }
        invalidateLivePreview(nil, stroke.redrawBounds(tool: tool))
    }

    // Drops the point when the stroke was already cancelled mid-drag.
    func appendFreehandPoint(_ point: TimedPoint, tool: ToolType) {
        let previous: TimedPoint?
        let lineWidth: CGFloat
        switch tool {
        case .pen:
            guard let width = currentPath?.lineWidth, currentPathBezier != nil else { return }
            lineWidth = width
            previous = currentPath?.points.last
            currentPath?.points.append(point)
            currentPath?.expandCachedBounds(with: point.point)
            currentPathBezier?.line(to: point.point)
        case .highlighter:
            guard let width = currentHighlight?.lineWidth, currentHighlightBezier != nil else { return }
            lineWidth = width
            previous = currentHighlight?.points.last
            currentHighlight?.points.append(point)
            currentHighlight?.expandCachedBounds(with: point.point)
            currentHighlightBezier?.line(to: point.point)
        default:
            preconditionFailure("Freehand strokes require pen or highlighter")
        }
        // Pad with the stroke's own width. The picker width can change mid-drag.
        let padding = lineWidth * tool.strokeWidthMultiplier / 2 + 6
        invalidateLivePreview(
            nil, AnnotationRenderer.paddedBounds(previous?.point ?? point.point, point.point, padding: padding))
    }

    func rebuildCurrentFreehandStroke(tool: ToolType) {
        switch tool {
        case .pen:
            guard var path = currentPath else { return }
            rebuildPathGeometry(&path)
            currentPath = path
            currentPathBezier = path.bezierPath
        case .highlighter:
            guard var path = currentHighlight else { return }
            rebuildPathGeometry(&path)
            currentHighlight = path
            currentHighlightBezier = path.bezierPath
        default:
            preconditionFailure("Freehand strokes require pen or highlighter")
        }
        needsDisplay = true
    }

    func endFreehandStroke(tool: ToolType) -> DrawingPath? {
        let stroke: DrawingPath
        switch tool {
        case .pen:
            guard var path = currentPath else { return nil }
            path.bezierPath = currentPathBezier
            currentPath = nil
            currentPathBezier = nil
            stroke = path
        case .highlighter:
            guard var path = currentHighlight else { return nil }
            path.bezierPath = currentHighlightBezier
            currentHighlight = nil
            currentHighlightBezier = nil
            stroke = path
        default:
            preconditionFailure("Freehand strokes require pen or highlighter")
        }
        needsDisplay = true
        return stroke
    }

    /// Repaints the strip a live preview left and the one it covers now, so dragging a
    /// shape or stroke never repaints the whole overlay. A fade tick repaints each fading
    /// annotation the same way.
    private func invalidateLivePreview(_ old: NSRect?, _ new: NSRect?) {
        switch (old, new) {
        case let (old?, new?): setNeedsDisplay(old.union(new))
        case let (rect?, nil), let (nil, rect?): setNeedsDisplay(rect)
        case (nil, nil): break
        }
    }

    /// Moves every point in one write, so a long stroke redraws once rather than per point.
    private static func translate(_ path: inout DrawingPath, by delta: NSPoint) {
        for i in path.points.indices {
            path.points[i].point.x += delta.x
            path.points[i].point.y += delta.y
        }
    }

    private func rebuildPathGeometry(_ path: inout DrawingPath) {
        path.bezierPath = AnnotationRenderer.makeBezierPath(points: path.points)
        path.recacheBounds()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let context = NSGraphicsContext.current?.cgContext {
            renderer(dirtyRect: dirtyRect).draw(in: context)
        }
        // Chrome is not part of the picture the renderer makes, so it paints over it here.
        drawSelection(dirtyRect: dirtyRect)
        updateRedactionSamples()
    }

    /// Paints this overlay's document as it stands, live previews included.
    func renderer(dirtyRect: NSRect = .infinite) -> AnnotationRenderer {
        AnnotationRenderer(
            document: document,
            live: LivePreviews(
                arrow: currentArrow,
                line: currentLine,
                path: currentPath,
                pathBezier: currentPathBezier,
                highlight: currentHighlight,
                highlightBezier: currentHighlightBezier,
                rectangle: currentRectangle,
                circle: currentCircle),
            board: BoardManager.shared.appearance,
            fade: fade,
            now: fadeClock(),
            canvas: bounds,
            dirtyRect: dirtyRect)
    }

    private func drawSelection(dirtyRect: NSRect) {
        if !selectedObjects.isEmpty {
            let box = calculateSelectionBoundingBox()
            if intersectsDirtyRect(box, dirtyRect) {
                drawSelectionBoundingBox(box)
            }
        }

        if let rect = textBoxDraftRect, intersectsDirtyRect(rect, dirtyRect) {
            let path = NSBezierPath(rect: rect)
            path.lineWidth = Self.textBoxDraftLineWidth
            path.setLineDash([5, 3], count: 2, phase: 0)
            currentColor.withAlphaComponent(0.8).setStroke()
            path.stroke()
        }

        if isDrawingSelectionRect, let start = selectionRectStart, let end = selectionRectEnd {
            let rect = NSRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            )

            if intersectsDirtyRect(rect, dirtyRect) {
                let path = NSBezierPath(rect: rect)
                path.lineWidth = 2
                path.setLineDash([5, 3], count: 2, phase: 0)
                NSColor.systemBlue.withAlphaComponent(0.3).setFill()
                NSColor.systemBlue.setStroke()
                path.fill()
                path.stroke()
            }
        }
    }
    
    // MARK: - Selection Bounding Box
    
    func calculateSelectionBoundingBox() -> NSRect {
        guard !selectedObjects.isEmpty else { return .zero }
        
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        
        for obj in selectedObjects {
            let objBounds = getObjectBounds(obj)
            minX = min(minX, objBounds.minX)
            minY = min(minY, objBounds.minY)
            maxX = max(maxX, objBounds.maxX)
            maxY = max(maxY, objBounds.maxY)
        }
        
        // Add padding
        let padding = Self.selectionPadding
        return NSRect(
            x: minX - padding,
            y: minY - padding,
            width: (maxX - minX) + (padding * 2),
            height: (maxY - minY) + (padding * 2)
        )
    }
    
    func getObjectBounds(_ object: SelectedObject) -> NSRect {
        switch object {
        case .arrow(let index):
            guard index < arrows.count else { return .zero }
            let arrow = arrows[index]
            return NSRect(
                x: min(arrow.startPoint.x, arrow.endPoint.x),
                y: min(arrow.startPoint.y, arrow.endPoint.y),
                width: abs(arrow.endPoint.x - arrow.startPoint.x),
                height: abs(arrow.endPoint.y - arrow.startPoint.y)
            )
            
        case .line(let index):
            guard index < lines.count else { return .zero }
            let line = lines[index]
            return NSRect(
                x: min(line.startPoint.x, line.endPoint.x),
                y: min(line.startPoint.y, line.endPoint.y),
                width: abs(line.endPoint.x - line.startPoint.x),
                height: abs(line.endPoint.y - line.startPoint.y)
            )
            
        case .rectangle(let index):
            guard index < rectangles.count else { return .zero }
            let rect = rectangles[index]
            return NSRect(
                x: min(rect.startPoint.x, rect.endPoint.x),
                y: min(rect.startPoint.y, rect.endPoint.y),
                width: abs(rect.endPoint.x - rect.startPoint.x),
                height: abs(rect.endPoint.y - rect.startPoint.y)
            )
            
        case .circle(let index):
            guard index < circles.count else { return .zero }
            let circle = circles[index]
            return NSRect(
                x: min(circle.startPoint.x, circle.endPoint.x),
                y: min(circle.startPoint.y, circle.endPoint.y),
                width: abs(circle.endPoint.x - circle.startPoint.x),
                height: abs(circle.endPoint.y - circle.startPoint.y)
            )
            
        case .path(let index):
            guard index < paths.count else { return .zero }
            let path = paths[index]
            guard !path.points.isEmpty else { return .zero }
            
            var minX = path.points[0].point.x
            var minY = path.points[0].point.y
            var maxX = path.points[0].point.x
            var maxY = path.points[0].point.y
            
            for point in path.points {
                minX = min(minX, point.point.x)
                minY = min(minY, point.point.y)
                maxX = max(maxX, point.point.x)
                maxY = max(maxY, point.point.y)
            }
            
            return NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            
        case .highlight(let index):
            guard index < highlightPaths.count else { return .zero }
            let path = highlightPaths[index]
            guard !path.points.isEmpty else { return .zero }
            
            var minX = path.points[0].point.x
            var minY = path.points[0].point.y
            var maxX = path.points[0].point.x
            var maxY = path.points[0].point.y
            
            for point in path.points {
                minX = min(minX, point.point.x)
                minY = min(minY, point.point.y)
                maxX = max(maxX, point.point.x)
                maxY = max(maxY, point.point.y)
            }
            
            return NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            
        case .text(let index):
            guard index < textAnnotations.count else { return .zero }
            return getTextRect(for: textAnnotations[index])
            
        case .counter(let index):
            guard index < counterAnnotations.count else { return .zero }
            return counterAnnotations[index].badgeRect

        case .none:
            return .zero
        }
    }
    
    private func drawSelectionBoundingBox(_ rect: NSRect) {
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 2.0
        path.setLineDash([5.0, 3.0], count: 2, phase: 0)
        NSColor.systemBlue.withAlphaComponent(0.8).setStroke()
        path.stroke()

        // A multi-selection has no one box to change, so it keeps the plain dashed rectangle.
        for spot in handleSpots(on: rect) {
            let square = NSBezierPath(rect: spot.rect)
            square.lineWidth = 1.5
            NSColor.white.withAlphaComponent(0.95).setFill()
            square.fill()
            NSColor.systemBlue.setStroke()
            square.stroke()
        }
    }

    // MARK: - Resizing

    /// The label a size or width change applies to: only a single selected text annotation
    /// has one box to change, so anything larger gets no handles.
    func selectedTextIndex() -> Int? {
        guard selectedObjects.count == 1, case .text(let index) = selectedObjects.first!,
            index < textAnnotations.count
        else { return nil }
        return index
    }

    /// The selected label's font size. Size ladders, the size picker and Cmd+scroll all
    /// read and step this, so a label can be resized after it was placed.
    func selectedTextFontSize() -> CGFloat? {
        selectedTextIndex().map { textAnnotations[$0].fontSize }
    }

    /// The one selected shape, line or arrow, or nil when anything else is selected.
    private func selectedShape() -> (object: SelectedObject, id: UUID, start: NSPoint, end: NSPoint)? {
        guard selectedObjects.count == 1, let object = selectedObjects.first else { return nil }
        switch object {
        case .rectangle(let index) where index < rectangles.count:
            let rectangle = rectangles[index]
            return (object, rectangle.id, rectangle.startPoint, rectangle.endPoint)
        case .circle(let index) where index < circles.count:
            let circle = circles[index]
            return (object, circle.id, circle.startPoint, circle.endPoint)
        case .line(let index) where index < lines.count:
            let line = lines[index]
            return (object, line.id, line.startPoint, line.endPoint)
        case .arrow(let index) where index < arrows.count:
            let arrow = arrows[index]
        guard !isReadOnlyMode else { return [] }
            return (object, arrow.id, arrow.startPoint, arrow.endPoint)
        default:
            return nil
        }
    }

    /// The handles on the selection: both sides of a single label, the corners and edges of a
    /// single shape, or the ends of a single line or arrow. Anything else has none.
    /// `box` is the selection box when the caller already has it, since measuring a label is slow.
    func handleSpots(on box: NSRect? = nil) -> [HandleSpot] {
        if selectedTextIndex() != nil { return HandleSpot.onLabel(box ?? calculateSelectionBoundingBox()) }
        guard currentTool == .select, let shape = selectedShape() else { return [] }
        switch shape.object {
        case .line, .arrow:
            return HandleSpot.onLine(from: shape.start, to: shape.end, padding: Self.selectionPadding)
        default:
            return HandleSpot.onShape(box ?? calculateSelectionBoundingBox())
        }
    }

    /// The handles that change the cursor on hover. A label's don't.
    private var cursorSpots: [HandleSpot] { selectedTextIndex() == nil ? handleSpots() : [] }

    /// The handle under `point`, or nil when there is none.
    func handle(at point: NSPoint) -> ResizeHandle? {
        handleSpots().first { $0.hitRect.contains(point) }?.handle
    }

    /// Captures where the gesture starts: the selected annotation as it was, plus the box the
    /// handles were drawn on for a label, or where the pointer pressed for a shape.
    func beginResize(_ handle: ResizeHandle, at press: NSPoint) {
        guard handleSpots().contains(where: { $0.handle == handle }) else { return }
        switch handle {
        case let .box(x, y):
            guard let shape = selectedShape() else { return }
            resizeStart = .shape(
                id: shape.id,
                resize: BoxResize(start: shape.start, end: shape.end, x: x, y: y),
                press: press)
        case .start, .end:
            guard let line = selectedShape() else { return }
            resizeStart = .line(
                id: line.id,
                move: EndpointMove(start: line.start, end: line.end, movesStart: handle == .start),
                press: press)
        case .left, .right:
            guard let index = selectedTextIndex() else { return }
            resizeStart = .label(
                original: textAnnotations[index], bounds: calculateSelectionBoundingBox())
        }
        resizeHandle = handle
    }

    /// Follows the pointer to `point`. `isConstrained` keeps a shape's ratio or snaps a line's angle,
    /// and `fromCenter` applies to shapes only.
    func updateResize(to point: NSPoint, isConstrained: Bool = false, fromCenter: Bool = false) {
        switch resizeStart {
        case let .label(original, bounds):
            updateTextResize(from: original, in: bounds, to: point)
        case let .shape(id, resize, press):
            let travel = NSPoint(x: point.x - press.x, y: point.y - press.y)
            let result = resize.applying(travel: travel, keepsAspect: isConstrained, fromCenter: fromCenter)
            updateShapeResize(id, to: (result.start, result.end), holding: result.handle)
        case let .line(id, move, press):
            let travel = NSPoint(x: point.x - press.x, y: point.y - press.y)
            updateShapeResize(
                id,
                to: move.applying(travel: travel, snaps: isConstrained),
                holding: move.movesStart ? .start : .end)
        case nil:
            break
        }
    }

    /// Where the shape, line or arrow with this id sits right now.
    private func shape(withID id: UUID) -> SelectedObject? {
        if let index = rectangles.firstIndex(where: { $0.id == id }) { return .rectangle(index: index) }
        if let index = circles.firstIndex(where: { $0.id == id }) { return .circle(index: index) }
        if let index = lines.firstIndex(where: { $0.id == id }) { return .line(index: index) }
        return arrows.firstIndex { $0.id == id }.map { .arrow(index: $0) }
    }

    /// Writes only the two points, so the shape keeps its place in the stack and its fade.
    private func updateShapeResize(
        _ id: UUID, to new: (start: NSPoint, end: NSPoint), holding handle: ResizeHandle
    ) {
        // Deleted or faded away mid-drag, or a modifier tapped before the pointer moved.
        guard let object = shape(withID: id),
            let points = getObjectPosition(object) as? (NSPoint, NSPoint),
            points != (new.start, new.end)
        else { return }
        switch object {
        case .rectangle(let index):
            if rectangles[index].needsSample { beginRedactionDrag() }
            rectangles[index].startPoint = new.start
            rectangles[index].endPoint = new.end
        case .circle(let index):
            circles[index].startPoint = new.start
            circles[index].endPoint = new.end
        case .line(let index):
            lines[index].startPoint = new.start
            lines[index].endPoint = new.end
        case .arrow(let index):
            arrows[index].startPoint = new.start
            arrows[index].endPoint = new.end
        default:
            break
        }
        resizeHandle = handle
        if !shouldShowActiveCursorForThisOverlay() { Self.cursor(for: handle).set() }
    }

    /// Whether anything but a label is being resized.
    var isResizingShape: Bool { resizeHandle.map { !$0.isLabelSide } ?? false }

    /// Gives the label a fixed width from the dragged side. The opposite side and the top
    /// edge stay put; the text rewraps and the box grows or shrinks downward.
    private func updateTextResize(from original: TextAnnotation, in old: NSRect, to point: NSPoint) {
        guard let handle = resizeHandle, let index = resizingTextIndex else { return }

        let insets =
            original.hasBackground ? TextAnnotation.pillInsets : Self.plainLabelSlop
        let padding = Self.selectionPadding * 2 + insets.left + insets.right
        // Clamped short of the opposite side, so dragging past it can never flip the label,
        // and to the widest text the screen allows, so editing it never has to rewrap.
        let minimumBoxWidth = TextAnnotation.minimumWrapWidth + padding
        let maximumBoxWidth = max(minimumBoxWidth, maximumTextLayoutWidth + padding)
        var minX = old.minX, maxX = old.maxX
        switch handle {
        case .left: minX = min(max(point.x, maxX - maximumBoxWidth), maxX - minimumBoxWidth)
        case .right: maxX = max(min(point.x, minX + maximumBoxWidth), minX + minimumBoxWidth)
        default: return
        }

        var annotation = original
        annotation.wrapWidth = (maxX - minX) - padding

        // Measure at the new width, then pad back out so the fixed edges line up with the
        // box the handles were drawn on rather than the raw text rect inside it.
        let measured = annotation.bounds(fallbackInsets: Self.plainLabelSlop)
            .insetBy(dx: -Self.selectionPadding, dy: -Self.selectionPadding)
        let originX = handle == .left ? maxX - measured.width : old.minX
        let originY = old.maxY - measured.height
        annotation.position = NSPoint(
            x: originX + Self.selectionPadding + insets.left,
            y: originY + Self.selectionPadding + insets.bottom)

        textAnnotations[index] = annotation
    }

    /// Ends the gesture, leaving the whole resize as one undo step, or none when nothing changed.
    /// Safe to call when no resize is in progress, which is how interruptions settle one.
    func endResize() {
        guard let start = resizeStart else { return }
        defer {
            resizeHandle = nil
            resizeStart = nil
            if case .shape = start { endRedactionDrag() }
            updateHandleCursorRects(force: true)
        }
        switch start {
        case .label(let original, _):
            guard let index = resizingTextIndex else { return }
            let resized = textAnnotations[index]
            guard resized != original else { return }
            registerUndo(action: .resizeText(original, resized))
        case let .shape(id, resize, _):
            registerResizeUndo(id, from: (resize.start, resize.end))
        case let .line(id, move, _):
            registerResizeUndo(id, from: (move.start, move.end))
        }
    }

    /// A move's undo step already sets both points, which is all a resize changes.
    private func registerResizeUndo(_ id: UUID, from old: (NSPoint, NSPoint)) {
        guard let object = shape(withID: id), let points = getObjectPosition(object) else { return }
        registerMoveUndo(object: object, from: old, to: points)
    }

    /// Applies a picked size to the single selected label, leaving the old one undoable.
    func setSelectedTextFontSize(_ size: CGFloat) {
        guard let index = selectedTextIndex(), size != textAnnotations[index].fontSize else {
            return
        }
        // Mid side handle drag, the drag so far becomes its own step and the rest of it
        // carries on from the new size, so neither change overwrites the other.
        let heldHandle = resizeHandle
        endResize()
        defer {
            if let heldHandle { beginResize(heldHandle, at: lastMousePosition) }
        }

        let original = textAnnotations[index]
        var updated = original
        updated.fontSize = size
        // Keep the top edge, so a bigger size grows the label downward like typing does.
        updated.pinTextTop(to: original.textTop)
        textAnnotations[index] = updated
        registerUndo(action: .resizeText(original, updated))
    }
    
    /// Check if a point is inside the bounding box of any selected object
    func isPointInSelectionBoundingBox(_ point: NSPoint) -> Bool {
        guard !selectedObjects.isEmpty else { return false }
        let boundingBox = calculateSelectionBoundingBox()
        return boundingBox.contains(point)
    }

    private typealias RedactionLayer = OverlayDocument.RedactionLayer

    var redactionIndicesByCreation: [Int] { document.redactionIndicesByCreation }

    /// Whether a covering shape (a redaction, filled rectangle or filled circle) newer than
    /// something created at `creationTime` covers `point`, so interactions do not reach what
    /// it hides. A filled shape that has faded out no longer covers anything. Coverage is
    /// what the shape paints, so a filled shape's outline counts as well as its inside.
    func isPointCovered(_ point: NSPoint, over creationTime: CFTimeInterval?) -> Bool {
        let time = RedactionLayer.time(of: creationTime)
        func isNewer(_ other: CFTimeInterval?) -> Bool { RedactionLayer.time(of: other) > time }
        let byRectangle = rectangles.indices.contains { index in
            let rectangle = rectangles[index]
            return rectangle.coversOlder && isNewer(rectangle.creationTime)
                && rectangle.ink.contains(point) && !isFadedOut(.rectangle(index: index))
        }
        return byRectangle || circles.indices.contains { index in
            let circle = circles[index]
            return circle.coversOlder && isNewer(circle.creationTime)
                && circle.ink.contains(point) && !isFadedOut(.circle(index: index))
        }
    }

    /// Whether a newer redaction hides any part of a label as drawn. Dragging or editing
    /// such a label would bring out what the redaction hides, so it stays out of reach.
    /// A redaction that only touches the label's click slop does not count.
    func isTextCoveredByRedaction(_ annotation: TextAnnotation) -> Bool {
        let time = RedactionLayer.time(of: annotation.creationTime)
        let drawnBounds = annotation.bounds(fallbackInsets: NSEdgeInsetsZero)
        return rectangles.contains {
            $0.isRedaction && RedactionLayer.time(of: $0.creationTime) > time && $0.bounds.intersects(drawnBounds)
        }
    }

    /// Whether selection chrome around `bounds` needs painting. Its outline and handles reach a
    /// little past `bounds`, so a dirty area that only touches those counts too.
    private func intersectsDirtyRect(_ bounds: NSRect, _ dirtyRect: NSRect) -> Bool {
        if bounds.isNull { return false }
        return bounds.insetBy(dx: -6, dy: -6).intersects(dirtyRect)
    }

    private func redrawBounds(forTextBoxDraft rect: NSRect) -> NSRect {
        let padding = Self.textBoxDraftLineWidth / 2 + 6
        return rect.insetBy(dx: -padding, dy: -padding)
    }

    /// Whether anything that fades is past its hold at `now`, so it draws below full strength.
    private func isAnythingDimmed(at now: CFTimeInterval) -> Bool {
        fadingItems.contains { now - $0.creationTime > fadeDelay }
    }

    func compactExpiredAnnotations() {
        guard fadeMode else { return }
        let now = fadeClock()
        let fade = fade

        compactItems(
            \.arrows,
            keep: { fade.alpha(creationTime: $0.creationTime, at: now) != nil },
            extractIndex: { if case .arrow(let index) = $0 { return index }; return nil },
            make: { .arrow(index: $0) }
        )
        compactItems(
            \.lines,
            keep: { fade.alpha(creationTime: $0.creationTime, at: now) != nil },
            extractIndex: { if case .line(let index) = $0 { return index }; return nil },
            make: { .line(index: $0) }
        )
        compactItems(
            \.rectangles,
            keep: { fade.alpha(for: $0, at: now) != nil },
            extractIndex: { if case .rectangle(let index) = $0 { return index }; return nil },
            make: { .rectangle(index: $0) }
        )
        compactItems(
            \.circles,
            keep: { fade.alpha(creationTime: $0.creationTime, at: now) != nil },
            extractIndex: { if case .circle(let index) = $0 { return index }; return nil },
            make: { .circle(index: $0) }
        )
        compactItems(
            \.counterAnnotations,
            keep: { fade.alpha(creationTime: $0.creationTime, at: now) != nil },
            extractIndex: { if case .counter(let index) = $0 { return index }; return nil },
            make: { .counter(index: $0) }
        )
        // A label being edited, dragged or resized is addressed by a standalone index, so it
        // has to survive compaction and then follow its annotation to the new slot.
        let protectedTextIndices = Set(
            [editingTextAnnotationIndex, draggedTextAnnotationIndex, resizingTextIndex]
                .compactMap { $0 })
        let textIndexMap = compactItems(
            \.textAnnotations,
            keep: { fade.alpha(creationTime: $0.creationTime, at: now) != nil },
            protectedIndices: protectedTextIndices,
            extractIndex: { if case .text(let index) = $0 { return index }; return nil },
            make: { .text(index: $0) }
        )
        if let textIndexMap {
            editingTextAnnotationIndex = editingTextAnnotationIndex.flatMap { textIndexMap[$0] }
            draggedTextAnnotationIndex = draggedTextAnnotationIndex.flatMap { textIndexMap[$0] }
        }
        compactItems(
            \.paths,
            keep: { fade.alpha(creationTime: $0.creationTime, at: now) != nil },
            extractIndex: { if case .path(let index) = $0 { return index }; return nil },
            make: { .path(index: $0) }
        )
        compactItems(
            \.highlightPaths,
            keep: { fade.alpha(creationTime: $0.creationTime, at: now) != nil },
            extractIndex: { if case .highlight(let index) = $0 { return index }; return nil },
            make: { .highlight(index: $0) }
        )
    }

    /// Drops the items `keep` rejects and remaps the selection onto the surviving indices.
    ///
    /// Indices listed in `protectedIndices` are kept even when `keep` rejects them, for
    /// callers that hold a standalone index into the array. Returns the old-to-new index
    /// map so those callers can follow their index, or nil when nothing was removed.
    @discardableResult
    private func compactItems<T>(
        _ itemsKey: WritableKeyPath<OverlayDocument, [T]>,
        keep: (T) -> Bool,
        protectedIndices: Set<Int> = [],
        extractIndex: (SelectedObject) -> Int?,
        make: (Int) -> SelectedObject
    ) -> [Int: Int]? {
        let items = document[keyPath: itemsKey]
        var newItems: [T] = []
        var indexMap: [Int: Int] = [:]
        newItems.reserveCapacity(items.count)
        for (oldIndex, item) in items.enumerated() {
            if keep(item) || protectedIndices.contains(oldIndex) {
                indexMap[oldIndex] = newItems.count
                newItems.append(item)
            }
        }
        guard newItems.count != items.count else { return nil }
        document[keyPath: itemsKey] = newItems
        remapSelection(indexMap: indexMap, extractIndex: extractIndex, make: make)
        return indexMap
    }

    private func remapSelection(
        indexMap: [Int: Int],
        extractIndex: (SelectedObject) -> Int?,
        make: (Int) -> SelectedObject
    ) {
        selectedObjects = Set(selectedObjects.compactMap { object in
            guard let oldIndex = extractIndex(object) else { return object }
            return indexMap[oldIndex].map(make)
        })

        var remappedOriginal: [SelectedObject: Any] = [:]
        for (object, data) in selectionOriginalData {
            if let oldIndex = extractIndex(object) {
                if let newIndex = indexMap[oldIndex] {
                    remappedOriginal[make(newIndex)] = data
                }
            } else {
                remappedOriginal[object] = data
            }
        }
        selectionOriginalData = remappedOriginal
    }

    /// Fill solid redactions draw with on the current board. See `BoardAppearance`.
    var redactionPlaceholderColor: NSColor {
        BoardManager.shared.appearance.redactionPlaceholderColor
    }

    /// Whether the board currently covers the screen. Sampling behind our own app while a
    /// board is up would reveal what the board hides, so redactions draw solid then.
    private var isBoardVisible: Bool {
        BoardManager.shared.isEnabled
    }

    // MARK: - Redaction sampling

    /// A redaction that can receive a sample: the one being drawn, or a settled one.
    private enum RedactionSampleTarget {
        case current
        case settled(Int)

        var isCurrent: Bool {
            if case .current = self { return true }
            return false
        }

        var settledIndex: Int? {
            if case .settled(let index) = self { return index }
            return nil
        }
    }

    /// Whether a pixelate or blur redaction lacks a sample for where it sits now.
    private func needsFreshSample(_ rectangle: Rectangle) -> Bool {
        guard rectangle.needsSample, rectangle.bounds.width >= 1, rectangle.bounds.height >= 1 else {
            return false
        }
        let key = RedactionSampleKey(rectangle)
        return rectangle.sample?.key != key && !failedSampleKeys.contains(key)
    }

    private func redactionsNeedingSamples() -> [(target: RedactionSampleTarget, key: RedactionSampleKey)] {
        var needed: [(target: RedactionSampleTarget, key: RedactionSampleKey)] = []
        if let rectangle = currentRectangle, needsFreshSample(rectangle) {
            needed.append((.current, RedactionSampleKey(rectangle)))
        }
        for index in rectangles.indices where needsFreshSample(rectangles[index]) {
            needed.append((.settled(index), RedactionSampleKey(rectangles[index])))
        }
        return needed
    }

    /// Keeps every pixelate and blur redaction's sample in step with where it sits. Runs
    /// from the draw loop, so creation, drags, undo/redo and paste all funnel through one
    /// path: capture the display once, crop and filter from that capture, and release it
    /// once nothing needs it.
    private func updateRedactionSamples() {
        guard !isBoardVisible, redactionSampler.canSample else {
            redactionSnapshot = nil
            return
        }
        let needed = redactionsNeedingSamples()
        guard !needed.isEmpty else {
            if !isRedactionDragActive && !isFilteringSamples {
                redactionSnapshot = nil
            }
            return
        }
        guard let snapshot = redactionSnapshot else {
            captureRedactionSnapshot()
            return
        }
        guard !isFilteringSamples else { return }
        filterRedactionSamples(needed, from: snapshot)
    }

    private func captureRedactionSnapshot() {
        guard redactionSnapshot == nil, !isCapturingSnapshot, !isBoardVisible,
            redactionSampler.canSample, !(isRedactionDragActive && snapshotFailedDuringDrag)
        else { return }
        isCapturingSnapshot = true
        let generation = redactionSampleGeneration
        redactionSampler.captureDisplay(under: self) { [weak self] snapshot in
            guard let self else { return }
            self.isCapturingSnapshot = false
            guard generation == self.redactionSampleGeneration else {
                self.setNeedsDisplayForSampledRedactions()
                return
            }
            guard let snapshot else {
                if self.isRedactionDragActive {
                    self.snapshotFailedDuringDrag = true
                }
                for item in self.redactionsNeedingSamples() {
                    self.failedSampleKeys.insert(item.key)
                }
                return
            }
            // A capture works again, so earlier failures deserve another try.
            self.failedSampleKeys.removeAll()
            self.redactionSnapshot = snapshot
            self.updateRedactionSamples()
        }
    }

    private func filterRedactionSamples(
        _ needed: [(target: RedactionSampleTarget, key: RedactionSampleKey)], from snapshot: DisplaySnapshot
    ) {
        isFilteringSamples = true
        let generation = redactionSampleGeneration
        let dragID = redactionDragID
        let requests = needed.map {
            RedactionFilterRequest(screenRect: screenRect(fromView: $0.key.bounds), style: $0.key.style)
        }
        redactionSampler.filter(requests, from: snapshot) { [weak self] results in
            guard let self else { return }
            self.isFilteringSamples = false
            guard generation == self.redactionSampleGeneration else {
                self.setNeedsDisplayForSampledRedactions()
                return
            }
            for (item, result) in zip(needed, results) {
                guard let result else {
                    self.failedSampleKeys.insert(item.key)
                    continue
                }
                let sample = RedactionSample(
                    image: result.image, bounds: self.viewRect(fromScreen: result.screenRect), key: item.key)
                self.applySample(sample, to: item.target, fromDrag: dragID)
            }
            self.setNeedsDisplayForSampledRedactions()
            // Filter the newest geometry next, or release the snapshot if all caught up.
            self.updateRedactionSamples()
        }
    }

    /// Stores a sample on every redaction it matches exactly. A redaction still being
    /// dragged in the same drag also takes it when its bounds have moved on: the sample
    /// paints only where its pixels came from, and the newest geometry is filtered next.
    private func applySample(_ sample: RedactionSample, to target: RedactionSampleTarget, fromDrag dragID: Int) {
        let isSameDrag = isRedactionDragActive && dragID == redactionDragID
        if let rectangle = currentRectangle, rectangle.style == sample.key.style,
            RedactionSampleKey(rectangle) == sample.key || (isSameDrag && target.isCurrent)
        {
            currentRectangle?.sample = sample
        }
        for index in rectangles.indices where rectangles[index].style == sample.key.style {
            let isDraggedTarget =
                isSameDrag && target.settledIndex == index
                && selectedObjects.contains(.rectangle(index: index))
            if RedactionSampleKey(rectangles[index]) == sample.key || isDraggedTarget {
                rectangles[index].sample = sample
            }
        }
    }

    private func setNeedsDisplayForSampledRedactions() {
        for rectangle in rectangles where rectangle.needsSample {
            setNeedsDisplay(rectangle.redrawBounds)
        }
        if let rectangle = currentRectangle, rectangle.needsSample {
            setNeedsDisplay(rectangle.redrawBounds)
        }
    }

    /// Starts a live preview when a pixelate or blur redaction begins being drawn or moved.
    /// The display is captured right away so the preview can show within the first frames.
    func beginRedactionDrag() {
        guard !isRedactionDragActive else { return }
        isRedactionDragActive = true
        redactionDragID += 1
        snapshotFailedDuringDrag = false
        // Always start from a fresh picture; a pass still using the old one keeps its own copy.
        redactionSnapshot = nil
        captureRedactionSnapshot()
    }

    /// Ends the live preview. The snapshot stays until the settled geometry has its sample.
    func endRedactionDrag() {
        guard isRedactionDragActive else { return }
        isRedactionDragActive = false
        snapshotFailedDuringDrag = false
        updateRedactionSamples()
        setNeedsDisplayForSampledRedactions()
    }

    /// Drops every sample, the snapshot and anything in flight. Called when the overlay
    /// hides: what sat under a redaction may have changed by the time it shows again, so
    /// its pixels are retaken from a fresh capture instead of showing a stale picture.
    func discardRedactionSamples() {
        redactionSampleGeneration += 1
        redactionSnapshot = nil
        isRedactionDragActive = false
        snapshotFailedDuringDrag = false
        failedSampleKeys.removeAll()
        for index in rectangles.indices {
            rectangles[index].sample = nil
        }
        currentRectangle?.sample = nil
    }

    /// Maps a view rect to Cocoa screen coordinates. Without a window (tests) the view is
    /// treated as sitting at the screen origin.
    private func screenRect(fromView rect: NSRect) -> NSRect {
        guard let window else { return rect }
        return window.convertToScreen(convert(rect, to: nil))
    }

    private func viewRect(fromScreen rect: NSRect) -> NSRect {
        guard let window else { return rect }
        return convert(window.convertFromScreen(rect), from: nil)
    }

    func clearArrows() {
        arrows.removeAll()
        currentArrow = nil
    }

    /// Resets the counter number back to 1 without clearing existing counter annotations.
    func resetCounter() {
        nextCounterNumber = 1
    }

    /// Clears every annotation on the canvas. Returns whether anything was actually cleared, so
    /// user-initiated call sites can give feedback while programmatic ones stay silent.
    @discardableResult
    func clearAll() -> Bool {
        cleanupActiveTextField()
        endResize()
        cancelTextBoxDrag()

        _ = endFreehandStroke(tool: .pen)
        _ = endFreehandStroke(tool: .highlighter)

        // Only register undo if there's something to clear
        let hasContent =
            !paths.isEmpty || !arrows.isEmpty || !lines.isEmpty || !highlightPaths.isEmpty
            || !rectangles.isEmpty
            || !circles.isEmpty || !textAnnotations.isEmpty || !counterAnnotations.isEmpty
        if hasContent {
            clearContents()
        }
        failedSampleKeys.removeAll()

        return hasContent
    }

    /// Empties the canvas as one undoable step, even when it is already empty, so a Redo that
    /// clears again always leaves an Undo step behind.
    private func clearContents() {
        let oldPaths = paths
        let oldArrows = arrows
        let oldLines = lines
        let oldHighlights = highlightPaths
        // Undo resamples instead of restoring an old capture.
        let oldRectangles = rectangles.map { rectangle -> Rectangle in
            var rectangle = rectangle
            rectangle.sample = nil
            return rectangle
        }
        let oldCircles = circles
        let oldTextAnnotations = textAnnotations
        let oldCounterAnnotations = counterAnnotations
        registerUndo(
            action: .clearAll(
                oldPaths,
                oldArrows,
                oldLines,
                oldHighlights,
                oldRectangles,
                oldCircles,
                oldTextAnnotations,
                oldCounterAnnotations))

        paths.removeAll()
        arrows.removeAll()
        lines.removeAll()
        highlightPaths.removeAll()
        rectangles.removeAll()
        circles.removeAll()
        textAnnotations.removeAll()
        counterAnnotations.removeAll()
        nextCounterNumber = 1
        currentArrow = nil
        currentLine = nil
        currentRectangle = nil
        currentCircle = nil
        currentTextAnnotation = nil

        selectedObjects.removeAll()
        selectionRectStart = nil
        selectionRectEnd = nil
        isDrawingSelectionRect = false
        selectionDragOffset = nil
        selectionOriginalData = [:]
    }

    func deleteLastItem() {
        switch currentTool {
        case .pen:
            guard !paths.isEmpty else { return }
            let lastPath = paths.last!
            registerUndo(action: .removePath(lastPath))
            paths.removeLast()
        case .arrow:
            guard !arrows.isEmpty else { return }
            let lastArrow = arrows.last!
            registerUndo(action: .removeArrow(lastArrow))
            arrows.removeLast()
        case .line:
            guard !lines.isEmpty else { return }
            let lastLine = lines.last!
            registerUndo(action: .removeLine(lastLine))
            lines.removeLast()
        case .highlighter:
            guard !highlightPaths.isEmpty else { return }
            let lastHighlight = highlightPaths.last!
            registerUndo(action: .removeHighlight(lastHighlight))
            highlightPaths.removeLast()
        case .rectangle, .filledRectangle, .redact:
            // Only the active tool's kind, so the Rectangle tool never deletes a redaction.
            let tool = currentTool
            guard let index = rectangles.lastIndex(where: { rectangle in
                switch tool {
                case .redact: return rectangle.isRedaction
                case .filledRectangle: return rectangle.style == .filled
                default: return rectangle.style == .outline
                }
            }) else { return }
            var lastRectangle = rectangles[index]
            // Undo resamples instead of restoring an old capture.
            lastRectangle.sample = nil
            registerUndo(action: .removeRectangle(lastRectangle))
            rectangles.remove(at: index)
        case .circle, .filledCircle:
            // Only the active tool's kind, as for rectangles.
            let wantsFilled = currentTool == .filledCircle
            guard let index = circles.lastIndex(where: { $0.filled == wantsFilled }) else { return }
            registerUndo(action: .removeCircle(circles[index]))
            circles.remove(at: index)
        case .text:
            guard !textAnnotations.isEmpty else { return }
            let lastText = textAnnotations.last!
            registerUndo(action: .removeText(lastText))
            textAnnotations.removeLast()
        case .counter:
            guard !counterAnnotations.isEmpty else { return }
            let lastCounter = counterAnnotations.last!
            registerUndo(action: .removeCounter(lastCounter))
            counterAnnotations.removeLast()
            nextCounterNumber = max(1, nextCounterNumber - 1)
        case .select:
            // In select mode, delete the selected objects if any
            if !selectedObjects.isEmpty {
                deleteSelectedObjects()
            }
        case .eraser:
            // Eraser doesn't create items, so nothing to delete
            break
        }
    }
    
    func deleteSelectedObjects() {
        guard !selectedObjects.isEmpty else { return }
        // Undo then brings back the size from before the drag along with the shape.
        endResize()

        // Sort objects by type and index (descending) to delete from end first
        // This prevents index shifting issues
        let sortedObjects = selectedObjects.sorted { obj1, obj2 in
            let (type1, idx1) = obj1.sortValue
            let (type2, idx2) = obj2.sortValue
            if type1 != type2 { return type1 < type2 }
            return idx1 > idx2 // Descending index order
        }

        for object in sortedObjects {
            deleteObject(object)
        }

        selectedObjects.removeAll()
    }
    
    private func deleteObject(_ object: SelectedObject) {
        switch object {
        case .arrow(let index):
            guard index < arrows.count else { return }
            let arrow = arrows[index]
            registerUndo(action: .removeArrow(arrow))
            arrows.remove(at: index)
            
        case .line(let index):
            guard index < lines.count else { return }
            let line = lines[index]
            registerUndo(action: .removeLine(line))
            lines.remove(at: index)
            
        case .rectangle(let index):
            guard index < rectangles.count else { return }
            var rect = rectangles[index]
            // Undo resamples instead of restoring an old capture.
            rect.sample = nil
            registerUndo(action: .removeRectangle(rect))
            rectangles.remove(at: index)
            
        case .circle(let index):
            guard index < circles.count else { return }
            let circle = circles[index]
            registerUndo(action: .removeCircle(circle))
            circles.remove(at: index)
            
        case .path(let index):
            guard index < paths.count else { return }
            let path = paths[index]
            registerUndo(action: .removePath(path))
            paths.remove(at: index)
            
        case .highlight(let index):
            guard index < highlightPaths.count else { return }
            let highlight = highlightPaths[index]
            registerUndo(action: .removeHighlight(highlight))
            highlightPaths.remove(at: index)
            
        case .text(let index):
            guard index < textAnnotations.count else { return }
            let text = textAnnotations[index]
            registerUndo(action: .removeText(text))
            textAnnotations.remove(at: index)
            
        case .counter(let index):
            guard index < counterAnnotations.count else { return }
            let counter = counterAnnotations[index]
            registerUndo(action: .removeCounter(counter))
            counterAnnotations.remove(at: index)
            nextCounterNumber = max(1, nextCounterNumber - 1)
            
        case .none:
            break
        }
    }
    
    // MARK: - Copy/Paste/Cut/Duplicate
    
    /// Copy selected objects to clipboard
    func copySelectedObjects() {
        guard !selectedObjects.isEmpty else { return }

        clipboard.removeAll()

        let sortedObjects = selectedObjects.sorted { obj1, obj2 in
            let (type1, idx1) = obj1.sortValue
            let (type2, idx2) = obj2.sortValue
            return type1 < type2 || (type1 == type2 && idx1 < idx2)
        }

        for object in sortedObjects {
            switch object {
            case .arrow(let index):
                guard index < arrows.count else { continue }
                clipboard.append(.arrow(arrows[index]))

            case .line(let index):
                guard index < lines.count else { continue }
                clipboard.append(.line(lines[index]))

            case .rectangle(let index):
                guard index < rectangles.count else { continue }
                // A paste resamples where it lands, so the clipboard never holds a capture.
                var rectangle = rectangles[index]
                rectangle.sample = nil
                clipboard.append(.rectangle(rectangle))

            case .circle(let index):
                guard index < circles.count else { continue }
                clipboard.append(.circle(circles[index]))

            case .path(let index):
                guard index < paths.count else { continue }
                clipboard.append(.path(paths[index]))

            case .highlight(let index):
                guard index < highlightPaths.count else { continue }
                clipboard.append(.highlight(highlightPaths[index]))

            case .text(let index):
                guard index < textAnnotations.count else { continue }
                clipboard.append(.text(textAnnotations[index]))

            case .counter(let index):
                guard index < counterAnnotations.count else { continue }
                clipboard.append(.counter(counterAnnotations[index]))

            case .none:
                continue
            }
        }
    }
    
    /// Cut selected objects (copy + delete)
    func cutSelectedObjects() {
        guard !selectedObjects.isEmpty else { return }
        
        copySelectedObjects()
        deleteSelectedObjects()
    }
    
    /// Paste objects from clipboard at current cursor position
    func pasteObjects() {
        guard !clipboard.isEmpty else { return }
        
        // Get current mouse cursor position in window coordinates
        guard let window = window else { return }
        let screenLocation = NSEvent.mouseLocation
        let windowLocation = window.convertPoint(fromScreen: screenLocation)
        let cursorPosition = convert(windowLocation, from: nil)
        
        // Calculate the center of the clipboard objects
        let clipboardCenter = calculateClipboardCenter()
        
        // Calculate offset to move clipboard center to cursor position
        let offsetX = cursorPosition.x - clipboardCenter.x
        let offsetY = cursorPosition.y - clipboardCenter.y
        
        // Use internal paste method
        pasteObjectsWithOffset(offsetX: offsetX, offsetY: offsetY)
    }
    
    /// Fresh creation times for pasted objects, so they land above everything already
    /// drawn. They keep their original creation order a microsecond apart, so a pasted
    /// redaction still hides the copies of what it covered.
    private static func pasteCreationTimes(
        for items: [ClipboardItem], now: CFTimeInterval = CACurrentMediaTime()
    ) -> [CFTimeInterval] {
        let oldestFirst = items.indices.sorted {
            let lhs = RedactionLayer.time(of: items[$0].creationTime)
            let rhs = RedactionLayer.time(of: items[$1].creationTime)
            return lhs != rhs ? lhs < rhs : $0 < $1
        }
        var times = [CFTimeInterval](repeating: now, count: items.count)
        for (rank, index) in oldestFirst.enumerated() {
            times[index] = now + CFTimeInterval(rank) * 1e-6
        }
        return times
    }

    /// Internal method to paste objects with specific offset
    private func pasteObjectsWithOffset(offsetX: CGFloat, offsetY: CGFloat) {
        guard !clipboard.isEmpty else { return }

        var pastedObjects: [SelectedObject] = []
        let pasteTimes = Self.pasteCreationTimes(for: clipboard)

        for (item, pasteTime) in zip(clipboard, pasteTimes) {
            switch item {
            case .arrow(var arrow):
                arrow.id = UUID()
                arrow.startPoint = NSPoint(x: arrow.startPoint.x + offsetX, y: arrow.startPoint.y + offsetY)
                arrow.endPoint = NSPoint(x: arrow.endPoint.x + offsetX, y: arrow.endPoint.y + offsetY)
                arrow.creationTime = pasteTime
                arrows.append(arrow)
                registerUndo(action: .addArrow(arrow))
                pastedObjects.append(.arrow(index: arrows.count - 1))

            case .line(var line):
                line.id = UUID()
                line.startPoint = NSPoint(x: line.startPoint.x + offsetX, y: line.startPoint.y + offsetY)
                line.endPoint = NSPoint(x: line.endPoint.x + offsetX, y: line.endPoint.y + offsetY)
                line.creationTime = pasteTime
                lines.append(line)
                registerUndo(action: .addLine(line))
                pastedObjects.append(.line(index: lines.count - 1))

            case .rectangle(var rect):
                rect.id = UUID()
                rect.startPoint = NSPoint(x: rect.startPoint.x + offsetX, y: rect.startPoint.y + offsetY)
                rect.endPoint = NSPoint(x: rect.endPoint.x + offsetX, y: rect.endPoint.y + offsetY)
                rect.sample = nil
                rect.creationTime = pasteTime
                rectangles.append(rect)
                registerUndo(action: .addRectangle(rect))
                pastedObjects.append(.rectangle(index: rectangles.count - 1))

            case .circle(var circle):
                circle.id = UUID()
                circle.startPoint = NSPoint(x: circle.startPoint.x + offsetX, y: circle.startPoint.y + offsetY)
                circle.endPoint = NSPoint(x: circle.endPoint.x + offsetX, y: circle.endPoint.y + offsetY)
                circle.creationTime = pasteTime
                circles.append(circle)
                registerUndo(action: .addCircle(circle))
                pastedObjects.append(.circle(index: circles.count - 1))

            case .path(var path):
                path.id = UUID()
                path.points = path.points.map { timedPoint in
                    TimedPoint(
                        point: NSPoint(x: timedPoint.point.x + offsetX, y: timedPoint.point.y + offsetY),
                        timestamp: timedPoint.timestamp
                    )
                }
                rebuildPathGeometry(&path)
                path.creationTime = pasteTime
                paths.append(path)
                registerUndo(action: .addPath(path))
                pastedObjects.append(.path(index: paths.count - 1))

            case .highlight(var highlight):
                highlight.id = UUID()
                highlight.points = highlight.points.map { timedPoint in
                    TimedPoint(
                        point: NSPoint(x: timedPoint.point.x + offsetX, y: timedPoint.point.y + offsetY),
                        timestamp: timedPoint.timestamp
                    )
                }
                rebuildPathGeometry(&highlight)
                highlight.creationTime = pasteTime
                highlightPaths.append(highlight)
                registerUndo(action: .addHighlight(highlight))
                pastedObjects.append(.highlight(index: highlightPaths.count - 1))

            case .text(var text):
                text.id = UUID()
                text.position = NSPoint(x: text.position.x + offsetX, y: text.position.y + offsetY)
                text.creationTime = pasteTime
                textAnnotations.append(text)
                registerUndo(action: .addText(text))
                pastedObjects.append(.text(index: textAnnotations.count - 1))

            case .counter(var counter):
                counter.id = UUID()
                counter.position = NSPoint(x: counter.position.x + offsetX, y: counter.position.y + offsetY)
                counter.number = nextCounterNumber
                counter.creationTime = pasteTime
                counterAnnotations.append(counter)
                registerUndo(action: .addCounter(counter))
                pastedObjects.append(.counter(index: counterAnnotations.count - 1))
                nextCounterNumber += 1
            }
        }

        selectedObjects = Set(pastedObjects)
        currentTool = .select

        startFadeLoopIfNeeded()
        if fadeMode {
            (window as? OverlayWindow)?.startFadeLoop()
        }
    }
    
    /// Calculate the center point of objects in clipboard
    func calculateClipboardCenter() -> NSPoint {
        guard !clipboard.isEmpty else { return .zero }

        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        for item in clipboard {
            switch item {
            case .arrow(let arrow):
                minX = min(minX, min(arrow.startPoint.x, arrow.endPoint.x))
                minY = min(minY, min(arrow.startPoint.y, arrow.endPoint.y))
                maxX = max(maxX, max(arrow.startPoint.x, arrow.endPoint.x))
                maxY = max(maxY, max(arrow.startPoint.y, arrow.endPoint.y))

            case .line(let line):
                minX = min(minX, min(line.startPoint.x, line.endPoint.x))
                minY = min(minY, min(line.startPoint.y, line.endPoint.y))
                maxX = max(maxX, max(line.startPoint.x, line.endPoint.x))
                maxY = max(maxY, max(line.startPoint.y, line.endPoint.y))

            case .rectangle(let rect):
                minX = min(minX, min(rect.startPoint.x, rect.endPoint.x))
                minY = min(minY, min(rect.startPoint.y, rect.endPoint.y))
                maxX = max(maxX, max(rect.startPoint.x, rect.endPoint.x))
                maxY = max(maxY, max(rect.startPoint.y, rect.endPoint.y))

            case .circle(let circle):
                minX = min(minX, min(circle.startPoint.x, circle.endPoint.x))
                minY = min(minY, min(circle.startPoint.y, circle.endPoint.y))
                maxX = max(maxX, max(circle.startPoint.x, circle.endPoint.x))
                maxY = max(maxY, max(circle.startPoint.y, circle.endPoint.y))

            case .path(let path):
                guard !path.points.isEmpty else { continue }
                for point in path.points {
                    minX = min(minX, point.point.x)
                    minY = min(minY, point.point.y)
                    maxX = max(maxX, point.point.x)
                    maxY = max(maxY, point.point.y)
                }

            case .highlight(let highlight):
                guard !highlight.points.isEmpty else { continue }
                for point in highlight.points {
                    minX = min(minX, point.point.x)
                    minY = min(minY, point.point.y)
                    maxX = max(maxX, point.point.x)
                    maxY = max(maxY, point.point.y)
                }

            case .text(let text):
                let estimatedWidth: CGFloat = CGFloat(text.text.count) * 8.0
                let estimatedHeight: CGFloat = 20.0
                minX = min(minX, text.position.x)
                minY = min(minY, text.position.y)
                maxX = max(maxX, text.position.x + estimatedWidth)
                maxY = max(maxY, text.position.y + estimatedHeight)

            case .counter(let counter):
                let box = counter.badgeRect
                minX = min(minX, box.minX)
                minY = min(minY, box.minY)
                maxX = max(maxX, box.maxX)
                maxY = max(maxY, box.maxY)
            }
        }

        return NSPoint(x: (minX + maxX) / 2.0, y: (minY + maxY) / 2.0)
    }
    
    /// Duplicate selected objects with a small offset
    func duplicateSelectedObjects() {
        guard !selectedObjects.isEmpty else { return }
        
        // Save current selection to clipboard
        copySelectedObjects()
        
        // Calculate offset (20 pixels down and right)
        let duplicateOffset: CGFloat = 20.0
        let offsetX = duplicateOffset
        let offsetY = -duplicateOffset  // Negative for visual downward movement
        
        // Use internal paste method with fixed offset
        pasteObjectsWithOffset(offsetX: offsetX, offsetY: offsetY)
    }
    
    func selectAllObjects() {
        selectedObjects.removeAll()

        let objectCollections: [(count: Int, factory: (Int) -> SelectedObject)] = [
            (arrows.count, { .arrow(index: $0) }),
            (lines.count, { .line(index: $0) }),
            (paths.count, { .path(index: $0) }),
            (highlightPaths.count, { .highlight(index: $0) }),
            (rectangles.count, { .rectangle(index: $0) }),
            (circles.count, { .circle(index: $0) }),
            (textAnnotations.count, { .text(index: $0) }),
            (counterAnnotations.count, { .counter(index: $0) })
        ]

        for (count, factory) in objectCollections {
            for i in 0..<count {
                selectedObjects.insert(factory(i))
            }
        }
    }

    /// Opens the text field for `currentTextAnnotation` with its text's left edge at
    /// `point.x`. A new field centers its first line on `point`, or hangs below `topEdge`
    /// when one is given; an edited one lines up with the label drawn at `point`.
    func createTextField(
        at point: NSPoint, withText existingText: String = "", topEdge: CGFloat? = nil
    ) {
        if let existingField = activeTextField {
            finalizeTextAnnotation(existingField)
        }

        let isEditing = !existingText.isEmpty
        let fontSize = currentTextAnnotation?.fontSize ?? pickerSettings[.textFontSize]
        let font = NSFont.systemFont(ofSize: fontSize)
        let fieldX = point.x - Self.textFieldInsets.left
        // Measured before the width cap below can change, so this is the label as drawn.
        let editedTextTop = point.y + textFieldTextSize(forText: existingText, font: font).height

        // An auto-width label wraps where it would run off the right edge, keeping its left
        // edge where it was placed. A label being edited keeps the width it already wrapped
        // at unless it has since moved too close to the edge for it. Right at the edge it
        // keeps a minimum width, and the field slides left instead.
        // Either way the width stays within what the screen allows, so the field never has
        // to be clamped narrower than the width the label wraps at.
        if let wrapWidth = currentTextAnnotation?.wrapWidth {
            currentTextAnnotation?.wrapWidth = min(wrapWidth, maximumTextLayoutWidth)
        } else {
            let screenWidth = window?.frame.width ?? bounds.width
            let room =
                screenWidth - Self.textFieldScreenMargin - fieldX
                - Self.textFieldHorizontalChrome
            let previous = isEditing ? currentTextAnnotation?.maxWidth : nil
            currentTextAnnotation?.maxWidth = min(
                maximumTextLayoutWidth,
                max(Self.minimumAutoWrapWidth, min(previous ?? .greatestFiniteMagnitude, room)))
        }

        // An edited field opens with its text's top edge right over the label's, so nothing
        // jumps when it opens or closes.
        let boxSize = textFieldBoxSize(forText: existingText, font: font)
        let fieldY: CGFloat
        if isEditing {
            fieldY = editedTextTop + Self.textFieldInsets.top - boxSize.height
        } else if let topEdge {
            fieldY = topEdge - boxSize.height
        } else {
            fieldY = point.y - boxSize.height / 2
        }
        let textField = AnnotationTextField(
            frame: NSRect(x: fieldX, y: fieldY, width: boxSize.width, height: boxSize.height))
        textField.cell = PaddedTextFieldCell()
        textField.onCommandReturn = { [weak self, weak textField] in
            guard let self = self, let textField = textField else { return }
            self.commitTextField(textField)
        }
        textField.onFontSizeStep = { [weak self] direction in
            (self?.window as? OverlayWindow)?.stepTextFontSize(direction)
        }
        textField.onToggleBackground = { [weak self] in
            (self?.window as? OverlayWindow)?.toggleTextBackground()
        }
        activeTextField = textField
        // Remember where the field started so resize can slide it back right as text shrinks.
        textField.anchorX = textField.frame.origin.x
        textField.font = font

        let editorTextColor = adaptColorForBoard(currentColor, boardType: currentBoardType)

        textField.isBordered = false
        textField.isEditable = true
        textField.isSelectable = true
        textField.isBezeled = false
        textField.usesSingleLineMode = false
        // Wrapping is always on: the field is sized so it only wraps where the label will.
        textField.cell?.wraps = true
        textField.cell?.truncatesLastVisibleLine = false
        textField.stringValue = existingText
        textField.target = self
        textField.delegate = self
        textField.action = #selector(commitTextField(_:))

        textField.wantsLayer = true
        textField.layer?.cornerRadius = 6
        textField.layer?.borderWidth = 2

        textField.layer?.borderColor = isEditing
            ? NSColor.systemOrange.withAlphaComponent(0.8).cgColor
            : currentColor.withAlphaComponent(0.7).cgColor

        textField.layer?.shadowColor = NSColor.black.cgColor
        textField.layer?.shadowOffset = CGSize(width: 0, height: 2)
        textField.layer?.shadowRadius = 6
        textField.layer?.shadowOpacity = 0.2
        textField.layer?.masksToBounds = false

        // Style the field and the focused native editor from the annotation color so
        // Dark Mode cannot paint a dark field-editor fill behind black (or other
        // low-contrast) text. Committed drawing still uses `currentTextAnnotation.color`.
        AnnotationTextEditorContrast.apply(to: textField, textColor: editorTextColor)

        self.addSubview(textField)
        textField.becomeFirstResponder()

        // Select all text if editing existing annotation
        if !existingText.isEmpty {
            textField.currentEditor()?.selectAll(nil)
        }
    }

    private func cleanupActiveTextField() {
        let textField = activeTextField
        activeTextField = nil  // Set to nil FIRST so controlTextDidEndEditing guard fails
        textField?.removeFromSuperview()
        currentTextAnnotation = nil
        editingTextAnnotationIndex = nil
        window?.makeFirstResponder(nil)
    }

    func cancelTextAnnotation() {
        cleanupActiveTextField()
    }

    /// Commits the field, then honors the opt-in switch to Select so the label the user
    /// just placed can be moved right away.
    ///
    /// The tool switch runs the per-window loop by hand instead of going through
    /// `AppDelegate.switchTool(to:)`: that call toggles always-on mode, flashes the tool
    /// feedback HUD, and persists the choice as the last used tool, none of which should
    /// happen for an internal switch the user did not ask for.
    ///
    /// Only the gestures that mean "place this label" come through here: Enter, Cmd+Enter,
    /// Esc on a field with text, and clicking away on the canvas. The other paths stay on
    /// `finalizeTextAnnotation` on purpose, because none of them is the user finishing a
    /// label: losing focus (`controlTextDidEndEditing`), pressing a toolbar button
    /// (`OverlayWindow.performToolbarAction`), closing the overlay or flipping always-on
    /// mode (`AppDelegate`), and `createTextField` closing whatever field is still open
    /// before it opens a new one.
    @objc func commitTextField(_ textField: NSTextField) {
        finalizeTextAnnotation(textField)

        guard pickerSettings[.selectAfterPlacingText],
              let committedIndex = lastCommittedTextIndex else { return }

        // Only broadcast to the live overlay set when this view is one of those
        // windows. A detached view (unit tests, previews) must not rewrite
        // another suite's current tool or last-used menu.
        if let appDelegate = AppDelegate.shared,
            appDelegate.overlayWindows.values.contains(where: { $0.overlayView === self })
        {
            appDelegate.overlayWindows.values.forEach { window in
                window.overlayView.currentTool = .select
                window.invalidateCursorRects(for: window.overlayView)
                window.overlayView.updateCursor()
            }
            appDelegate.updateCurrentToolMenuItem(to: .select)
        } else {
            currentTool = .select
        }

        selectedObjects = [.text(index: committedIndex)]
    }

    @objc func finalizeTextAnnotation(_ sender: NSTextField) {
        lastCommittedTextIndex = nil
        let typedText = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // The field draws its text from the top, inset by PaddedTextFieldCell's padding, so
        // the label keeps that left edge and that top edge.
        let textLeft = sender.frame.minX + Self.textFieldInsets.left
        let textTop = sender.frame.maxY - Self.textFieldInsets.top
        sender.removeFromSuperview()
        activeTextField = nil
        window?.makeFirstResponder(nil)

        guard let currentText = currentTextAnnotation else {
            editingTextAnnotationIndex = nil
            return
        }

        if !typedText.isEmpty {
            // Finishing an edit restarts the fade clock. Keeping the original creationTime
            // would let a label the user just retyped disappear immediately.
            let isEdit = editingTextAnnotationIndex != nil
            var finalAnnotation = TextAnnotation(
                text: typedText,
                position: NSPoint(x: textLeft, y: textTop),
                color: currentText.color,
                fontSize: currentText.fontSize,
                hasBackground: currentText.hasBackground,
                wrapWidth: currentText.wrapWidth,
                maxWidth: currentText.maxWidth,
                creationTime: isEdit
                    ? CACurrentMediaTime() : (currentText.creationTime ?? CACurrentMediaTime()),
                id: currentText.id
            )
            finalAnnotation.pinTextTop(to: textTop)

            if let editingIndex = editingTextAnnotationIndex {
                if editingIndex < textAnnotations.count {
                    // One step that swaps this label back by id. A remove plus an add would
                    // undo the add by removing the newest label and append the old text.
                    registerUndo(action: .resizeText(textAnnotations[editingIndex], finalAnnotation))
                    textAnnotations[editingIndex] = finalAnnotation
                    lastCommittedTextIndex = editingIndex
                }
                editingTextAnnotationIndex = nil
            } else {
                registerUndo(action: .addText(finalAnnotation))
                textAnnotations.append(finalAnnotation)
                lastCommittedTextIndex = textAnnotations.count - 1
            }
            if fadeMode {
                (window as? OverlayWindow)?.startFadeLoop()
            }
        } else if let editingIndex = editingTextAnnotationIndex {
            if editingIndex < textAnnotations.count {
                let oldAnnotation = textAnnotations[editingIndex]
                registerUndo(action: .removeText(oldAnnotation))
                textAnnotations.remove(at: editingIndex)
            }
            editingTextAnnotationIndex = nil
        }

        currentTextAnnotation = nil
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector)
        -> Bool
    {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            guard let textField = control as? NSTextField else {
                cancelTextAnnotation()
                return true
            }

            // Esc mirrors Enter for a field with text so a label is never lost by reflex,
            // and still discards an empty field without leaving text mode.
            let hasText = !textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if hasText {
                commitTextField(textField)
            } else {
                cancelTextAnnotation()
            }
            return true
        } else if commandSelector == #selector(insertNewline(_:)) {
            guard let textField = control as? NSTextField else { return false }

            // Cmd+Enter is handled by AnnotationTextField.performKeyEquivalent
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                // A line break inside the same label. The field grows downward to fit it.
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            } else {
                commitTextField(textField)
                return true
            }
        }

        return false
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if let textField = notification.object as? NSTextField,
           textField === activeTextField {
            finalizeTextAnnotation(textField)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let textField = notification.object as? NSTextField,
              textField === activeTextField else { return }
        resizeActiveTextField(textField)
    }

    /// Minimum width of the active text-editing field.
    private static let textFieldMinWidth: CGFloat = 100
    /// Padding `PaddedTextFieldCell` puts around the text.
    static let textFieldInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
    /// Horizontal space the field adds around its text: the cell insets plus the field
    /// editor's 2 pt line fragment padding on each side. A field this much wider than a
    /// label's layout width wraps its lines exactly where the label does.
    static let textFieldHorizontalChrome: CGFloat = 20
    /// Gap kept between the field and the screen's left and right edges.
    static let textFieldScreenMargin: CGFloat = 20
    /// Narrowest an auto-width label wraps at when it is placed near the right edge.
    static let minimumAutoWrapWidth: CGFloat = 160

    /// Widest any label may lay out its text: the screen minus the field's margins and
    /// chrome. Every width the editor, the model and drawing use stays within it, so the
    /// field is never clamped narrower than the width the label wraps at.
    var maximumTextLayoutWidth: CGFloat {
        (window?.frame.width ?? bounds.width) - Self.textFieldScreenMargin * 2
            - Self.textFieldHorizontalChrome
    }

    /// Text size the field lays out, broken into lines at the width the committed label
    /// will wrap at.
    private func textFieldTextSize(forText text: String, font: NSFont) -> NSSize {
        let layoutWidth = currentTextAnnotation?.layoutWidth ?? .greatestFiniteMagnitude
        return TextLayout(text: text, attributes: [.font: font], width: layoutWidth).size
    }

    /// The unclamped box size needed to fit `text` at `font`, including the field's
    /// padding (horizontal cursor slack and a 32pt height floor). Callers apply any
    /// screen-edge clamping themselves. Single source of truth for text-field sizing.
    private func textFieldBoxSize(forText text: String, font: NSFont) -> NSSize {
        // An empty field, or one whose text ends in a line break, still needs a line for
        // the cursor. "Ay" is a full ascender+descender sample.
        let needsCursorLine = text.isEmpty || text.hasSuffix("\n")
        let textHeight = textFieldTextSize(
            forText: needsCursorLine ? text + "Ay" : text, font: font
        ).height
        let height = max(32, textHeight + Self.textFieldInsets.top + Self.textFieldInsets.bottom)

        if let wrapWidth = currentTextAnnotation?.wrapWidth {
            return NSSize(width: wrapWidth + Self.textFieldHorizontalChrome, height: height)
        }
        // Auto width: the field follows the text with some slack for the cursor until the
        // text reaches the label's maximum width, where both start wrapping.
        let naturalWidth = text.size(withAttributes: [.font: font]).width
        var width = max(Self.textFieldMinWidth, naturalWidth + 32)
        if let maxWidth = currentTextAnnotation?.maxWidth {
            width = min(width, maxWidth + Self.textFieldHorizontalChrome)
        }
        return NSSize(width: width, height: height)
    }

    func resizeActiveTextField(_ textField: NSTextField) {
        let font = textField.font ?? NSFont.systemFont(ofSize: pickerSettings[.textFontSize])
        let box = textFieldBoxSize(forText: textField.stringValue, font: font)

        let margin = Self.textFieldScreenMargin
        let availableWidth = window?.frame.width ?? bounds.width

        // Fit the text, but never wider than the screen minus margins.
        let newWidth = min(box.width, availableWidth - margin * 2)
        // Anchor to where the field was created, sliding left only enough to keep the box on
        // screen. Using the anchor (not the current origin) lets it move back right as the text
        // shrinks, instead of staying stuck left after a previous overflow.
        let anchorX = (textField as? AnnotationTextField)?.anchorX ?? textField.frame.origin.x
        let newX = min(anchorX, availableWidth - margin - newWidth)
        // Hold the top edge, so new lines push the box downward.
        let top = textField.frame.maxY

        textField.frame = NSRect(x: newX, y: top - box.height, width: newWidth, height: box.height)
    }

    /// Restyles the open text field, if any, at `size` and records it for the label it commits.
    func setActiveTextFontSize(_ size: CGFloat) {
        guard let textField = activeTextField else { return }
        textField.font = NSFont.systemFont(ofSize: size)
        currentTextAnnotation?.fontSize = size
        resizeActiveTextField(textField)
        textField.needsDisplay = true
    }

    /// Everything that fades: when it was created, and the area it paints. Redactions never fade.
    /// The area is a closure because a label's takes a text layout to measure.
    private var fadingItems: [(creationTime: CFTimeInterval, redrawBounds: () -> NSRect)] {
        var items: [(creationTime: CFTimeInterval, redrawBounds: () -> NSRect)] = []
        func add(_ creationTime: CFTimeInterval?, _ redrawBounds: @escaping () -> NSRect) {
            if let creationTime { items.append((creationTime, redrawBounds)) }
        }
        arrows.forEach { arrow in add(arrow.creationTime) { arrow.redrawBounds } }
        lines.forEach { line in add(line.creationTime) { line.redrawBounds } }
        for rectangle in rectangles where !rectangle.isRedaction {
            add(rectangle.creationTime) { rectangle.redrawBounds }
        }
        circles.forEach { circle in add(circle.creationTime) { circle.redrawBounds } }
        textAnnotations.forEach { label in add(label.creationTime) { label.redrawBounds } }
        counterAnnotations.forEach { counter in add(counter.creationTime) { counter.redrawBounds } }
        paths.forEach { path in add(path.creationTime) { path.redrawBounds(tool: .pen) } }
        highlightPaths.forEach { path in add(path.creationTime) { path.redrawBounds(tool: .highlighter) } }
        return items
    }

    /// Seconds until the fade next changes what is on screen: 0 while something is fading out or
    /// easing back, the rest of the shortest hold otherwise, and nil with nothing left to fade.
    func timeUntilNextFadeChange() -> CFTimeInterval? {
        let now = fadeClock()
        guard fadeMode else { return fade.isRestoring(at: now) ? 0 : nil }
        return fadingItems
            .map { now - $0.creationTime }
            .filter { $0 < fadeDuration }
            .map { max(0, fadeDelay - $0) }
            .min()
    }

    func isAnythingFading() -> Bool {
        timeUntilNextFadeChange() != nil
    }

    func adaptColorForBoard(_ color: NSColor, boardType: BoardView.BoardType) -> NSColor {
        return BoardManager.shared.adaptColor(color, forBoardType: boardType)
    }

    var currentBoardType: BoardView.BoardType {
        return BoardManager.shared.currentBoardType
    }

    func updateAdaptColors(boardEnabled: Bool) {
        adaptColorsToBoardType = boardEnabled
        redrawAllAnnotations()
    }
    
    // MARK: - Selection and Hit Testing
    
    private func isFadedOut(_ object: SelectedObject) -> Bool {
        guard fadeMode else { return false }
        let now = fadeClock()
        let fade = fade
        switch object {
        case .arrow(let index):
            guard index < arrows.count else { return true }
            return fade.alpha(creationTime: arrows[index].creationTime, at: now) == nil
        case .line(let index):
            guard index < lines.count else { return true }
            return fade.alpha(creationTime: lines[index].creationTime, at: now) == nil
        case .rectangle(let index):
            guard index < rectangles.count else { return true }
            return fade.alpha(for: rectangles[index], at: now) == nil
        case .circle(let index):
            guard index < circles.count else { return true }
            return fade.alpha(creationTime: circles[index].creationTime, at: now) == nil
        case .counter(let index):
            guard index < counterAnnotations.count else { return true }
            return fade.alpha(creationTime: counterAnnotations[index].creationTime, at: now) == nil
        case .path(let index):
            guard index < paths.count else { return true }
            return fade.alpha(creationTime: paths[index].creationTime, at: now) == nil
        case .highlight(let index):
            guard index < highlightPaths.count else { return true }
            return fade.alpha(creationTime: highlightPaths[index].creationTime, at: now) == nil
        case .text(let index):
            guard index < textAnnotations.count else { return true }
            return fade.alpha(creationTime: textAnnotations[index].creationTime, at: now) == nil
        case .none:
            return false
        }
    }

    /// Find object at point, checking in reverse order (topmost/latest first)
    func findObjectAt(point: NSPoint) -> SelectedObject {
        // Walk the layers newest first, mirroring how draw stacks them: the annotations above
        // a covering shape, then the shape itself, then what it covers.
        var layer = RedactionLayer()
        for cover in document.coversByCreation.reversed() {
            layer.start = RedactionLayer.time(of: document.creationTime(of: cover))
            if let object = findAnnotation(at: point, in: layer) { return object }
            switch cover {
            case .rectangle(let index):
                if !isFadedOut(.rectangle(index: index)) && hitTestRectangle(rectangles[index], point: point) {
                    return .rectangle(index: index)
                }
            case .circle(let index):
                if !isFadedOut(.circle(index: index)) && hitTestCircle(circles[index], point: point) {
                    return .circle(index: index)
                }
            }
            layer = RedactionLayer(end: layer.start)
        }
        return findAnnotation(at: point, in: layer) ?? .none
    }

    /// The topmost annotation created within `layer` that contains `point`, apart from the
    /// covering shapes, which `findObjectAt` checks between layers.
    private func findAnnotation(at point: NSPoint, in layer: RedactionLayer) -> SelectedObject? {
        // Check in reverse order - last drawn is on top

        // 1. Check counters
        for (index, counter) in counterAnnotations.enumerated().reversed() where layer.contains(counter.creationTime) {
            if isFadedOut(.counter(index: index)) { continue }
            if hitTestCounter(counter, point: point) {
                return .counter(index: index)
            }
        }
        
        // 2. Check text annotations
        for (index, text) in textAnnotations.enumerated().reversed() where layer.contains(text.creationTime) {
            if hitTestText(text, point: point) {
                return .text(index: index)
            }
        }
        
        // 3. Check circles
        for (index, circle) in circles.enumerated().reversed()
            where !circle.coversOlder && layer.contains(circle.creationTime)
        {
            if isFadedOut(.circle(index: index)) { continue }
            if hitTestCircle(circle, point: point) {
                return .circle(index: index)
            }
        }
        
        // 4. Check rectangles
        for (index, rect) in rectangles.enumerated().reversed()
            where !rect.coversOlder && layer.contains(rect.creationTime)
        {
            if isFadedOut(.rectangle(index: index)) { continue }
            if hitTestRectangle(rect, point: point) {
                return .rectangle(index: index)
            }
        }
        
        // 5. Check highlight paths
        for (index, path) in highlightPaths.enumerated().reversed() where layer.contains(path.creationTime) {
            if isFadedOut(.highlight(index: index)) { continue }
            if hitTestPath(path, tool: .highlighter, point: point) {
                return .highlight(index: index)
            }
        }
        
        // 6. Check regular paths
        for (index, path) in paths.enumerated().reversed() where layer.contains(path.creationTime) {
            if isFadedOut(.path(index: index)) { continue }
            if hitTestPath(path, tool: .pen, point: point) {
                return .path(index: index)
            }
        }
        
        // 7. Check lines
        for (index, line) in lines.enumerated().reversed() where layer.contains(line.creationTime) {
            if isFadedOut(.line(index: index)) { continue }
            if hitTestLine(line, point: point) {
                return .line(index: index)
            }
        }
        
        // 8. Check arrows
        for (index, arrow) in arrows.enumerated().reversed() where layer.contains(arrow.creationTime) {
            if isFadedOut(.arrow(index: index)) { continue }
            if hitTestArrow(arrow, point: point) {
                return .arrow(index: index)
            }
        }
        
        return nil
    }
    
    func findObjectsInRect(_ rect: NSRect) -> Set<SelectedObject> {
        var foundObjects = Set<SelectedObject>()

        let objectCollections: [(count: Int, factory: (Int) -> SelectedObject)] = [
            (counterAnnotations.count, { .counter(index: $0) }),
            (textAnnotations.count, { .text(index: $0) }),
            (circles.count, { .circle(index: $0) }),
            (rectangles.count, { .rectangle(index: $0) }),
            (highlightPaths.count, { .highlight(index: $0) }),
            (paths.count, { .path(index: $0) }),
            (lines.count, { .line(index: $0) }),
            (arrows.count, { .arrow(index: $0) })
        ]

        for (count, factory) in objectCollections {
            for i in 0..<count {
                let selectedObject = factory(i)
                if isFadedOut(selectedObject) { continue }
                if objectIntersectsRect(selectedObject, rect: rect) {
                    foundObjects.insert(selectedObject)
                }
            }
        }

        return foundObjects
    }
    
    /// Check if an object intersects with a rectangle
    private func objectIntersectsRect(_ object: SelectedObject, rect: NSRect) -> Bool {
        switch object {
        case .arrow(let index):
            guard index < arrows.count else { return false }
            let arrow = arrows[index]
            return lineSegmentIntersectsRect(start: arrow.startPoint, end: arrow.endPoint, rect: rect)
            
        case .line(let index):
            guard index < lines.count else { return false }
            let line = lines[index]
            return lineSegmentIntersectsRect(start: line.startPoint, end: line.endPoint, rect: rect)
            
        case .rectangle(let index):
            guard index < rectangles.count else { return false }
            let r = rectangles[index]
            let objRect = NSRect(
                x: min(r.startPoint.x, r.endPoint.x),
                y: min(r.startPoint.y, r.endPoint.y),
                width: abs(r.endPoint.x - r.startPoint.x),
                height: abs(r.endPoint.y - r.startPoint.y)
            )
            return rect.intersects(objRect)
            
        case .circle(let index):
            guard index < circles.count else { return false }
            let c = circles[index]
            let circleRect = NSRect(
                x: min(c.startPoint.x, c.endPoint.x),
                y: min(c.startPoint.y, c.endPoint.y),
                width: abs(c.endPoint.x - c.startPoint.x),
                height: abs(c.endPoint.y - c.startPoint.y)
            )
            return rect.intersects(circleRect)
            
        case .path(let index):
            guard index < paths.count else { return false }
            let path = paths[index]
            for point in path.points {
                if rect.contains(point.point) {
                    return true
                }
            }
            return false
            
        case .highlight(let index):
            guard index < highlightPaths.count else { return false }
            let path = highlightPaths[index]
            for point in path.points {
                if rect.contains(point.point) {
                    return true
                }
            }
            return false
            
        case .text(let index):
            guard index < textAnnotations.count else { return false }
            let textRect = getTextRect(for: textAnnotations[index])
            return rect.intersects(textRect)
            
        case .counter(let index):
            guard index < counterAnnotations.count else { return false }
            return rect.intersects(counterAnnotations[index].badgeRect)

        case .none:
            return false
        }
    }

    /// Check if a line segment intersects with a rectangle
    private func lineSegmentIntersectsRect(start: NSPoint, end: NSPoint, rect: NSRect) -> Bool {
        // Check if either endpoint is inside the rectangle
        if rect.contains(start) || rect.contains(end) {
            return true
        }
        
        // Check if line intersects any edge of the rectangle
        let edges = [
            (NSPoint(x: rect.minX, y: rect.minY), NSPoint(x: rect.maxX, y: rect.minY)), // Bottom
            (NSPoint(x: rect.maxX, y: rect.minY), NSPoint(x: rect.maxX, y: rect.maxY)), // Right
            (NSPoint(x: rect.maxX, y: rect.maxY), NSPoint(x: rect.minX, y: rect.maxY)), // Top
            (NSPoint(x: rect.minX, y: rect.maxY), NSPoint(x: rect.minX, y: rect.minY))  // Left
        ]
        
        for (edgeStart, edgeEnd) in edges {
            if lineSegmentsIntersect(p1: start, p2: end, p3: edgeStart, p4: edgeEnd) {
                return true
            }
        }
        
        return false
    }
    
    /// Check if two line segments intersect
    private func lineSegmentsIntersect(p1: NSPoint, p2: NSPoint, p3: NSPoint, p4: NSPoint) -> Bool {
        let d = (p2.x - p1.x) * (p4.y - p3.y) - (p2.y - p1.y) * (p4.x - p3.x)
        if abs(d) < 0.001 { return false } // Parallel lines
        
        let t = ((p3.x - p1.x) * (p4.y - p3.y) - (p3.y - p1.y) * (p4.x - p3.x)) / d
        let u = ((p3.x - p1.x) * (p2.y - p1.y) - (p3.y - p1.y) * (p2.x - p1.x)) / d
        
        return t >= 0 && t <= 1 && u >= 0 && u <= 1
    }
    
    // MARK: - Hit Test Methods
    
    private func hitTestLine(_ line: Line, point: NSPoint) -> Bool {
        let baseTolerance = line.lineWidth / 2.0
        let minClickableTolerance: CGFloat = 5.0
        let tolerance = max(baseTolerance, minClickableTolerance)
        
        return distanceFromPointToLineSegment(
            point: point,
            lineStart: line.startPoint,
            lineEnd: line.endPoint
        ) <= tolerance
    }
    
    private func hitTestArrow(_ arrow: Arrow, point: NSPoint) -> Bool {
        let baseTolerance = arrow.lineWidth / 2.0
        let minClickableTolerance: CGFloat = 5.0
        let tolerance = max(baseTolerance, minClickableTolerance)
        
        // Check the main line
        let lineDistance = distanceFromPointToLineSegment(
            point: point,
            lineStart: arrow.startPoint,
            lineEnd: arrow.endPoint
        )
        
        if lineDistance <= tolerance {
            return true
        }
        
        // Also check if point is inside the arrowhead triangle
        let sideLength: CGFloat = max(10.0, arrow.lineWidth * 4.0)
        let dx = arrow.endPoint.x - arrow.startPoint.x
        let dy = arrow.endPoint.y - arrow.startPoint.y
        let angle = atan2(dy, dx)
        let height = sideLength * sqrt(3.0) / 2.0
        let halfBase = sideLength / 2.0
        
        let baseCenter = NSPoint(
            x: arrow.endPoint.x - height * cos(angle),
            y: arrow.endPoint.y - height * sin(angle)
        )
        
        let perpAngle = angle + .pi / 2
        let p1 = NSPoint(
            x: baseCenter.x + halfBase * cos(perpAngle),
            y: baseCenter.y + halfBase * sin(perpAngle)
        )
        let p2 = NSPoint(
            x: baseCenter.x - halfBase * cos(perpAngle),
            y: baseCenter.y - halfBase * sin(perpAngle)
        )
        
        return isPointInTriangle(point: point, v1: arrow.endPoint, v2: p1, v3: p2)
    }
    
    private func hitTestPath(_ path: DrawingPath, tool: ToolType, point: NSPoint) -> Bool {
        let baseTolerance = path.lineWidth * tool.strokeWidthMultiplier / 2
        let tolerance = max(baseTolerance, 5)

        guard path.points.count >= 2 else {
            guard let pathPoint = path.points.first?.point else { return false }
            return hypot(point.x - pathPoint.x, point.y - pathPoint.y) <= tolerance
        }

        for index in 0..<(path.points.count - 1) {
            let distance = distanceFromPointToLineSegment(
                point: point,
                lineStart: path.points[index].point,
                lineEnd: path.points[index + 1].point
            )
            if distance <= tolerance {
                return true
            }
        }
        return false
    }
    
    
    private func hitTestRectangle(_ rect: Rectangle, point: NSPoint) -> Bool {
        let bounds = rect.bounds

        // Outlines hit on the edge only; redactions (below) hit anywhere inside
        let baseTolerance = rect.lineWidth / 2.0
        let minClickableTolerance: CGFloat = 5.0
        let edgeTolerance = max(baseTolerance, minClickableTolerance)
        
        // Expand and shrink to create edge zone
        let outerBounds = bounds.insetBy(dx: -edgeTolerance, dy: -edgeTolerance)
        let innerBounds = bounds.insetBy(dx: edgeTolerance, dy: edgeTolerance)

        // A redaction or filled rectangle is a solid block, so its whole area is clickable.
        if rect.coversOlder { return outerBounds.contains(point) }

        // Point is on edge if it's in outer but not in inner
        return outerBounds.contains(point) && !innerBounds.contains(point)
    }
    
    private func hitTestCircle(_ circle: Circle, point: NSPoint) -> Bool {
        let ellipse = CGPath(
            ellipseIn: AnnotationRenderer.paddedBounds(circle.startPoint, circle.endPoint, padding: 0),
            transform: nil)

        // The outline is clickable within its own half width, or 5 points when it is thinner.
        // Measured in points from the ellipse itself, so the reach is the same all the way
        // round, however flat the circle is.
        let edgeTolerance = max(circle.lineWidth / 2.0, 5.0)
        let edge = ellipse.copy(
            strokingWithWidth: edgeTolerance * 2,
            lineCap: .butt,
            lineJoin: .miter,
            miterLimit: 10)
        if edge.contains(point) { return true }

        // A filled circle's whole area is clickable; an outline is not clickable inside.
        return circle.filled && ellipse.contains(point)
    }

    private func hitTestText(_ text: TextAnnotation, point: NSPoint) -> Bool {
        let textRect = getTextRect(for: text)
        return textRect.contains(point)
    }
    
    static var plainLabelSlop: NSEdgeInsets { AnnotationRenderer.plainLabelSlop }

    /// Space between a selected label's text and the dashed box (and its side handles) drawn
    /// on it. Kept in one place so drawing and the resize math agree on where the edges are.
    static let selectionPadding: CGFloat = 5.0

    private func getTextRect(for annotation: TextAnnotation) -> NSRect {
        AnnotationRenderer.textRect(for: annotation)
    }
    
    private func hitTestCounter(_ counter: CounterAnnotation, point: NSPoint) -> Bool {
        let radius = counter.radius
        let dx = point.x - counter.position.x
        let dy = point.y - counter.position.y
        let distance = sqrt(dx * dx + dy * dy)
        return distance <= radius
    }
    
    // MARK: - Helper Methods
    
    private func isPointInTriangle(point: NSPoint, v1: NSPoint, v2: NSPoint, v3: NSPoint) -> Bool {
        let denominator = ((v2.y - v3.y) * (v1.x - v3.x) + (v3.x - v2.x) * (v1.y - v3.y))
        guard denominator != 0 else { return false }
        
        let a = ((v2.y - v3.y) * (point.x - v3.x) + (v3.x - v2.x) * (point.y - v3.y)) / denominator
        let b = ((v3.y - v1.y) * (point.x - v3.x) + (v1.x - v3.x) * (point.y - v3.y)) / denominator
        let c = 1 - a - b
        
        return a >= 0 && a <= 1 && b >= 0 && b <= 1 && c >= 0 && c <= 1
    }
    
    private func distanceFromPointToLineSegment(point: NSPoint, lineStart: NSPoint, lineEnd: NSPoint) -> CGFloat {
        let dx = lineEnd.x - lineStart.x
        let dy = lineEnd.y - lineStart.y
        let lengthSquared = dx * dx + dy * dy
        
        if lengthSquared == 0 {
            let pdx = point.x - lineStart.x
            let pdy = point.y - lineStart.y
            return sqrt(pdx * pdx + pdy * pdy)
        }
        
        var t = ((point.x - lineStart.x) * dx + (point.y - lineStart.y) * dy) / lengthSquared
        t = max(0, min(1, t))
        
        let nearestX = lineStart.x + t * dx
        let nearestY = lineStart.y + t * dy
        
        let pdx = point.x - nearestX
        let pdy = point.y - nearestY
        return sqrt(pdx * pdx + pdy * pdy)
    }

    // MARK: - Eraser Logic

    func eraseAtPoint(_ point: NSPoint) {
        var deletedPaths: [DrawingPath] = []
        var deletedArrows: [Arrow] = []
        var deletedLines: [Line] = []
        var deletedHighlights: [DrawingPath] = []
        var deletedRectangles: [Rectangle] = []
        var deletedCircles: [Circle] = []
        var deletedTextAnnotations: [TextAnnotation] = []
        var deletedCounters: [CounterAnnotation] = []

        // Check pen paths
        for (index, path) in paths.enumerated().reversed() {
            if pathIntersectsPoint(path, tool: .pen, point: point, radius: eraserRadius) {
                deletedPaths.append(path)
                paths.remove(at: index)
            }
        }

        // Check highlighter paths
        for (index, path) in highlightPaths.enumerated().reversed() {
            if pathIntersectsPoint(path, tool: .highlighter, point: point, radius: eraserRadius) {
                deletedHighlights.append(path)
                highlightPaths.remove(at: index)
            }
        }

        // Check arrows
        for (index, arrow) in arrows.enumerated().reversed() {
            if lineIntersectsPoint(arrow.startPoint, arrow.endPoint, point: point, radius: eraserRadius) {
                deletedArrows.append(arrow)
                arrows.remove(at: index)
            }
        }

        // Check lines
        for (index, line) in lines.enumerated().reversed() {
            if lineIntersectsPoint(line.startPoint, line.endPoint, point: point, radius: eraserRadius) {
                deletedLines.append(line)
                lines.remove(at: index)
            }
        }

        // Check rectangles
        for (index, rectangle) in rectangles.enumerated().reversed() {
            if rectangleIntersectsPoint(rectangle, point: point, radius: eraserRadius) {
                // Undo resamples instead of restoring an old capture.
                var erased = rectangle
                erased.sample = nil
                deletedRectangles.append(erased)
                rectangles.remove(at: index)
            }
        }

        // Check circles
        for (index, circle) in circles.enumerated().reversed() {
            if circleIntersectsPoint(circle, point: point, radius: eraserRadius) {
                deletedCircles.append(circle)
                circles.remove(at: index)
            }
        }

        // Check text annotations
        for (index, text) in textAnnotations.enumerated().reversed() {
            if textIntersectsPoint(text, point: point, radius: eraserRadius) {
                deletedTextAnnotations.append(text)
                textAnnotations.remove(at: index)
            }
        }

        // Check counter annotations
        for (index, counter) in counterAnnotations.enumerated().reversed() {
            if counterIntersectsPoint(counter, point: point, radius: eraserRadius) {
                deletedCounters.append(counter)
                counterAnnotations.remove(at: index)
            }
        }

        // Register undo only if something was deleted
        if !deletedPaths.isEmpty || !deletedArrows.isEmpty || !deletedLines.isEmpty ||
            !deletedHighlights.isEmpty || !deletedRectangles.isEmpty || !deletedCircles.isEmpty ||
            !deletedTextAnnotations.isEmpty || !deletedCounters.isEmpty {

            registerUndo(action: .eraseAnnotations(
                deletedPaths, deletedArrows, deletedLines, deletedHighlights,
                deletedRectangles, deletedCircles, deletedTextAnnotations, deletedCounters
            ))
        }
    }

    private func pathIntersectsPoint(
        _ path: DrawingPath,
        tool: ToolType,
        point: NSPoint,
        radius: CGFloat
    ) -> Bool {
        let hitRadius = radius + path.lineWidth * tool.strokeWidthMultiplier / 2
        for timedPoint in path.points {
            let distance = hypot(timedPoint.point.x - point.x, timedPoint.point.y - point.y)
            if distance <= hitRadius {
                return true
            }
        }
        return false
    }

    private func lineIntersectsPoint(_ start: NSPoint, _ end: NSPoint, point: NSPoint, radius: CGFloat) -> Bool {
        let distance = distanceFromPointToLineSegment(point: point, lineStart: start, lineEnd: end)
        return distance <= radius
    }

    private func rectangleIntersectsPoint(_ rectangle: Rectangle, point: NSPoint, radius: CGFloat) -> Bool {
        // Check if point is near any of the four edges
        let bounds = rectangle.bounds

        // A redaction or filled rectangle is a solid block, so the eraser removes it from
        // anywhere inside.
        if rectangle.coversOlder && bounds.insetBy(dx: -radius, dy: -radius).contains(point) {
            return true
        }

        let topLeft = NSPoint(x: bounds.minX, y: bounds.minY)
        let topRight = NSPoint(x: bounds.maxX, y: bounds.minY)
        let bottomLeft = NSPoint(x: bounds.minX, y: bounds.maxY)
        let bottomRight = NSPoint(x: bounds.maxX, y: bounds.maxY)

        return lineIntersectsPoint(topLeft, topRight, point: point, radius: radius) ||
               lineIntersectsPoint(topRight, bottomRight, point: point, radius: radius) ||
               lineIntersectsPoint(bottomRight, bottomLeft, point: point, radius: radius) ||
               lineIntersectsPoint(bottomLeft, topLeft, point: point, radius: radius)
    }

    private func circleIntersectsPoint(_ circle: Circle, point: NSPoint, radius: CGFloat) -> Bool {
        let ellipse = CGPath(
            ellipseIn: AnnotationRenderer.paddedBounds(circle.startPoint, circle.endPoint, padding: 0),
            transform: nil)

        // Within the eraser's radius of the ellipse, measured in points so the reach is the
        // same all the way round, however flat the circle is.
        let reach = ellipse.copy(
            strokingWithWidth: radius * 2,
            lineCap: .butt,
            lineJoin: .miter,
            miterLimit: 10)
        if reach.contains(point) { return true }

        // The eraser removes a filled circle from anywhere inside.
        return circle.filled && ellipse.contains(point)
    }

    private func textIntersectsPoint(_ text: TextAnnotation, point: NSPoint, radius: CGFloat) -> Bool {
        let textRect = getTextRect(for: text)
        let expandedRect = textRect.insetBy(dx: -radius, dy: -radius)
        return expandedRect.contains(point)
    }

    private func counterIntersectsPoint(_ counter: CounterAnnotation, point: NSPoint, radius: CGFloat) -> Bool {
        let counterRadius = counter.radius
        let dx = point.x - counter.position.x
        let dy = point.y - counter.position.y
        let distance = sqrt(dx * dx + dy * dy)
        return distance <= (counterRadius + radius)
    }

    // MARK: - Object Movement
    
    /// Whether the selection includes a pixelate or blur redaction, which previews live
    /// while it is dragged.
    var selectionHasSampledRedaction: Bool {
        selectedObjects.contains {
            guard case .rectangle(let index) = $0, index < rectangles.count else { return false }
            return rectangles[index].needsSample
        }
    }

    func moveSelectedObjects(by delta: NSPoint) {
        for selectedObj in selectedObjects {
            moveObject(selectedObj, by: delta)
        }
    }
    
    private func moveObject(_ object: SelectedObject, by delta: NSPoint) {
        switch object {
        case .arrow(let index):
            guard index < arrows.count else { return }
            arrows[index].startPoint.x += delta.x
            arrows[index].startPoint.y += delta.y
            arrows[index].endPoint.x += delta.x
            arrows[index].endPoint.y += delta.y
            
        case .line(let index):
            guard index < lines.count else { return }
            lines[index].startPoint.x += delta.x
            lines[index].startPoint.y += delta.y
            lines[index].endPoint.x += delta.x
            lines[index].endPoint.y += delta.y
            
        case .rectangle(let index):
            guard index < rectangles.count else { return }
            rectangles[index].startPoint.x += delta.x
            rectangles[index].startPoint.y += delta.y
            rectangles[index].endPoint.x += delta.x
            rectangles[index].endPoint.y += delta.y
            // The sample keeps painting where it came from until the new spot's sample lands.
            
        case .circle(let index):
            guard index < circles.count else { return }
            circles[index].startPoint.x += delta.x
            circles[index].startPoint.y += delta.y
            circles[index].endPoint.x += delta.x
            circles[index].endPoint.y += delta.y
            
        case .path(let index):
            guard index < paths.count else { return }
            Self.translate(&paths[index], by: delta)
            rebuildPathGeometry(&paths[index])
            
        case .highlight(let index):
            guard index < highlightPaths.count else { return }
            Self.translate(&highlightPaths[index], by: delta)
            rebuildPathGeometry(&highlightPaths[index])
            
        case .text(let index):
            guard index < textAnnotations.count else { return }
            textAnnotations[index].position.x += delta.x
            textAnnotations[index].position.y += delta.y
            
        case .counter(let index):
            guard index < counterAnnotations.count else { return }
            counterAnnotations[index].position.x += delta.x
            counterAnnotations[index].position.y += delta.y
            
        case .none:
            break
        }
    }
    
    func getObjectPosition(_ object: SelectedObject) -> Any? {
        switch object {
        case .arrow(let index):
            guard index < arrows.count else { return nil }
            return (arrows[index].startPoint, arrows[index].endPoint)
        case .line(let index):
            guard index < lines.count else { return nil }
            return (lines[index].startPoint, lines[index].endPoint)
        case .rectangle(let index):
            guard index < rectangles.count else { return nil }
            return (rectangles[index].startPoint, rectangles[index].endPoint)
        case .circle(let index):
            guard index < circles.count else { return nil }
            return (circles[index].startPoint, circles[index].endPoint)
        case .text(let index):
            guard index < textAnnotations.count else { return nil }
            return textAnnotations[index].position
        case .counter(let index):
            guard index < counterAnnotations.count else { return nil }
            return counterAnnotations[index].position
        case .path(let index):
            guard index < paths.count else { return nil }
            return paths[index].points.map { $0.point }
        case .highlight(let index):
            guard index < highlightPaths.count else { return nil }
            return highlightPaths[index].points.map { $0.point }
        case .none:
            return nil
        }
    }
    
    /// Whether two `getObjectPosition` values differ by more than rounding. A drag that ends where
    /// Ends a drag of the selection, leaving each moved annotation an undo step.
    func endSelectionMove() {
        for object in selectedObjects {
            if let original = selectionOriginalData[object], let current = getObjectPosition(object) {
                registerMoveUndo(object: object, from: original, to: current)
            }
        }
        selectionDragOffset = nil
        selectionOriginalData.removeAll()
    }

    /// it began can leave a coordinate off by a tiny fraction.
    private static func positionChanged(from oldPos: Any, to newPos: Any) -> Bool {
        func points(_ position: Any) -> [NSPoint] {
            switch position {
            case let point as NSPoint: return [point]
            case let ends as (NSPoint, NSPoint): return [ends.0, ends.1]
            case let points as [NSPoint]: return points
            default: return []
            }
        }
        return zip(points(oldPos), points(newPos)).contains { hypot($1.x - $0.x, $1.y - $0.y) > 0.001 }
    }

    /// Registers undoing a move. A plain click passes the same position twice and adds no step, so
    /// it keeps the redo stack and any linked Clear All.
    func registerMoveUndo(object: SelectedObject, from oldPos: Any, to newPos: Any) {
        guard Self.positionChanged(from: oldPos, to: newPos) else { return }
        switch object {
        case .arrow(let index):
            if let oldPositions = oldPos as? (NSPoint, NSPoint),
               let newPositions = newPos as? (NSPoint, NSPoint), arrows.indices.contains(index) {
                registerUndo(action: .moveArrow(arrows[index].id, oldPositions.0, oldPositions.1, newPositions.0, newPositions.1))
            }
        case .line(let index):
            if let oldPositions = oldPos as? (NSPoint, NSPoint),
               let newPositions = newPos as? (NSPoint, NSPoint), lines.indices.contains(index) {
                registerUndo(action: .moveLine(lines[index].id, oldPositions.0, oldPositions.1, newPositions.0, newPositions.1))
            }
        case .rectangle(let index):
            if let oldPositions = oldPos as? (NSPoint, NSPoint),
               let newPositions = newPos as? (NSPoint, NSPoint), rectangles.indices.contains(index) {
                registerUndo(action: .moveRectangle(rectangles[index].id, oldPositions.0, oldPositions.1, newPositions.0, newPositions.1))
            }
        case .circle(let index):
            if let oldPositions = oldPos as? (NSPoint, NSPoint),
               let newPositions = newPos as? (NSPoint, NSPoint), circles.indices.contains(index) {
                let id = circles[index].id
                registerUndo(action: .moveCircle(id, oldPositions.0, oldPositions.1, newPositions.0, newPositions.1))
            }
        case .text(let index):
            if let oldPosition = oldPos as? NSPoint,
               let newPosition = newPos as? NSPoint, textAnnotations.indices.contains(index) {
                registerUndo(action: .moveText(textAnnotations[index].id, oldPosition, newPosition))
            }
        case .counter(let index):
            if let oldPosition = oldPos as? NSPoint,
               let newPosition = newPos as? NSPoint, counterAnnotations.indices.contains(index) {
                registerUndo(action: .moveCounter(counterAnnotations[index].id, oldPosition, newPosition))
            }
        case .path(let index):
            if let oldPoints = oldPos as? [NSPoint],
               let newPoints = newPos as? [NSPoint],
               oldPoints.count == newPoints.count && !oldPoints.isEmpty, paths.indices.contains(index) {
                let delta = NSPoint(
                    x: newPoints[0].x - oldPoints[0].x,
                    y: newPoints[0].y - oldPoints[0].y
                )
                registerUndo(action: .movePath(paths[index].id, delta))
            }
        case .highlight(let index):
            if let oldPoints = oldPos as? [NSPoint],
               let newPoints = newPos as? [NSPoint],
               oldPoints.count == newPoints.count && !oldPoints.isEmpty, highlightPaths.indices.contains(index) {
                let delta = NSPoint(
                    x: newPoints[0].x - oldPoints[0].x,
                    y: newPoints[0].y - oldPoints[0].y
                )
                registerUndo(action: .moveHighlight(highlightPaths[index].id, delta))
            }
        case .none:
            break
        }
    }
    
    // MARK: - Selection Visual Feedback
    
}
