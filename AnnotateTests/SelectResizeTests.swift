import XCTest

@testable import Annotate

/// Corner handle drags with the Select tool, through real mouse events.
@MainActor
final class SelectResizeTests: XCTestCase {
    var window: OverlayWindow!
    private var view: OverlayView { window.overlayView }
    private var sampler: StubRedactionSampler!
    private var originalBoardManager: BoardManager!

    // The shape under test spans (200, 200) to (400, 300), so its handles sit 5 pt outside that.
    private let start = NSPoint(x: 200, y: 200)
    private let end = NSPoint(x: 400, y: 300)
    private let topRight = NSPoint(x: 405, y: 305)
    private let bottomLeft = NSPoint(x: 195, y: 195)

    override func setUp() {
        super.setUp()
        TestWindows.recordOpenWindows()
        AppDelegate.shared = nil
        originalBoardManager = BoardManager.shared
        BoardManager.shared = BoardManager(userDefaults: TestUserDefaults.create())
        window = makeOverlay()
        sampler = StubRedactionSampler()
        view.redactionSampler = sampler
        view.pickerUserDefaultsOverride = TestUserDefaults.create()
    }

    override func tearDown() {
        view.pickerUserDefaultsOverride = nil
        window.stopFadeLoop()
        window.close()
        window = nil
        sampler = nil
        BoardManager.shared = originalBoardManager
        TestUserDefaults.removeSuite()
        assertNoLeakedWindows()
        super.tearDown()
    }

    private func makeOverlay(x: CGFloat = 0) -> OverlayWindow {
        let window = OverlayWindow(
            contentRect: NSRect(x: x, y: 0, width: 800, height: 600),
            styleMask: .borderless,
            backing: .buffered,
            defer: false)
        window.undoManager?.groupsByEvent = false
        window.overlayView.fadeMode = false
        window.overlayView.currentTool = .select
        return window
    }

    private func placeRectangle(style: RectangleStyle = .outline, selected: Bool = true) {
        var rectangle = TestFactory.createRectangle(start: start, end: end)
        rectangle.style = style
        view.rectangles = [rectangle]
        if selected { view.selectedObjects = [.rectangle(index: 0)] }
    }

    private func placeOval(filled: Bool = false) {
        var oval = TestFactory.createCircle(start: start, end: end)
        oval.filled = filled
        view.circles = [oval]
        view.selectedObjects = [.circle(index: 0)]
    }

    private func mouse(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
        try XCTUnwrap(TestEvents.createMouseEvent(type: type, location: point))
    }

    private func pressModifiers(_ flags: NSEvent.ModifierFlags) throws {
        window.flagsChanged(with: try XCTUnwrap(
            TestEvents.createKeyEvent(type: .flagsChanged, keyCode: 56, modifierFlags: flags)))
    }

    /// Runs `body` in one undo group, as one mouse-up makes in the app.
    private func asOneStep(_ body: () throws -> Void) rethrows {
        window.undoManager?.beginUndoGrouping()
        defer { window.undoManager?.endUndoGrouping() }
        try body()
    }

    private var canUndo: Bool { window.undoManager?.canUndo == true }

    // MARK: - Dragging a corner

    func testDraggingACornerResizesEveryKindOfRectangle() throws {
        for style in [RectangleStyle.outline, .filled, .solid, .pixelate, .blur] {
            placeRectangle(style: style)
            try window.sendMouseGesture(from: topRight, by: NSPoint(x: 50, y: 20))
            XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 200, y: 200, width: 250, height: 120), "\(style)")
            XCTAssertEqual(view.selectedObjects, [.rectangle(index: 0)])
        }
    }

    func testDraggingACornerResizesOvals() throws {
        for filled in [false, true] {
            placeOval(filled: filled)
            try window.sendMouseGesture(from: bottomLeft, by: NSPoint(x: -50, y: 20))
            XCTAssertEqual(view.circles[0].bounds, NSRect(x: 150, y: 220, width: 250, height: 80))
        }
    }

    func testTheCornerDoesNotJumpToThePointer() throws {
        placeRectangle()
        // Off center in the handle's hit area.
        try window.sendMouseGesture(from: NSPoint(x: 411, y: 299), by: NSPoint(x: 1, y: 0))
        XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 200, y: 200, width: 201, height: 100))
    }

    func testResizingChangesNothingButTheTwoPoints() throws {
        placeRectangle(style: .filled)
        view.rectangles[0].creationTime = 42
        let before = view.rectangles[0]
        try window.sendMouseGesture(from: topRight, by: NSPoint(x: 50, y: 20))
        var expected = before
        expected.endPoint = NSPoint(x: 450, y: 320)
        XCTAssertEqual(view.rectangles[0], expected)
        XCTAssertEqual(view.rectangles[0].creationTime, 42, "The fade and the stacking order go by this")
        XCTAssertEqual(view.rectangles[0].id, before.id)
    }

    func testAResizedFilledRectangleCoversWhatItGrewOver() throws {
        placeRectangle(style: .filled)
        view.rectangles[0].creationTime = 10
        let older = NSPoint(x: 430, y: 250)
        XCTAssertFalse(view.isPointCovered(older, over: 5))
        try window.sendMouseGesture(from: topRight, by: NSPoint(x: 50, y: 0))
        XCTAssertTrue(view.isPointCovered(older, over: 5))
        XCTAssertFalse(view.isPointCovered(older, over: 15))
    }

    // MARK: - Modifiers

    func testShiftOnAHandleKeepsTheRatioInsteadOfTogglingTheSelection() throws {
        placeRectangle()
        try window.sendMouseGesture(from: topRight, by: NSPoint(x: 100, y: 0), modifierFlags: .shift)
        XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 200, y: 200, width: 300, height: 150))
        XCTAssertEqual(view.selectedObjects, [.rectangle(index: 0)])
    }

    func testOptionResizesFromTheCenter() throws {
        placeOval()
        try window.sendMouseGesture(from: topRight, by: NSPoint(x: 20, y: 10), modifierFlags: .option)
        XCTAssertEqual(view.circles[0].bounds, NSRect(x: 180, y: 190, width: 240, height: 120))
    }

    func testAModifierPressedOrReleasedMidDragAppliesRightAway() throws {
        placeRectangle()
        window.mouseDown(with: try mouse(.leftMouseDown, topRight))
        window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 505, y: 305)))
        let free = NSRect(x: 200, y: 200, width: 300, height: 100)
        XCTAssertEqual(view.rectangles[0].bounds, free)

        try pressModifiers(.shift)
        XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 200, y: 200, width: 300, height: 150))
        try pressModifiers([])
        XCTAssertEqual(view.rectangles[0].bounds, free)
        try pressModifiers(.option)
        XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 100, y: 200, width: 400, height: 100))
        try pressModifiers([])
        XCTAssertEqual(view.rectangles[0].bounds, free)

        try asOneStep { window.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 505, y: 305))) }
        try pressModifiers(.shift)
        XCTAssertEqual(view.rectangles[0].bounds, free, "The drag is over")
    }

    func testDraggingPastTheOppositeCornerFlipsAndKeepsTheHandle() throws {
        placeRectangle()
        window.mouseDown(with: try mouse(.leftMouseDown, topRight))
        XCTAssertEqual(view.resizeHandle, .corner(x: .max, y: .max))
        window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 105, y: 305)))
        XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 100, y: 200, width: 100, height: 100))
        XCTAssertEqual(view.resizeHandle, .corner(x: .min, y: .max))
        window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 455, y: 305)))
        XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 200, y: 200, width: 250, height: 100))
        XCTAssertEqual(view.resizeHandle, .corner(x: .max, y: .max))
        try asOneStep { window.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 455, y: 305))) }
    }

    // MARK: - Undo

    func testOneDragIsOneUndoStep() throws {
        placeRectangle()
        placeOval()
        for object in [SelectedObject.rectangle(index: 0), .circle(index: 0)] {
            view.selectedObjects = [object]
            func bounds() -> NSRect { view.getObjectBounds(object) }
            let before = bounds()
            try asOneStep {
                window.mouseDown(with: try mouse(.leftMouseDown, topRight))
                for x in [415, 425, 435] {
                    window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: x, y: 325)))
                }
                window.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 435, y: 325)))
            }
            let after = bounds()
            XCTAssertEqual(after, NSRect(x: 200, y: 200, width: 230, height: 120))

            view.undo()
            XCTAssertEqual(bounds(), before)
            XCTAssertFalse(canUndo)
            view.redo()
            XCTAssertEqual(bounds(), after)
            view.undo()
        }
    }

    func testAPressThatChangesNothingAddsNoStepAndKeepsRedo() throws {
        placeRectangle()
        try window.sendMouseGesture(from: topRight, by: NSPoint(x: 50, y: 20))
        let resized = view.rectangles[0].bounds
        view.undo()
        view.selectedObjects = [.rectangle(index: 0)]

        for flags in [NSEvent.ModifierFlags(), .shift, .option] {
            try window.sendMouseGesture(from: topRight, modifierFlags: flags)
        }
        XCTAssertFalse(canUndo)
        XCTAssertEqual(view.selectedObjects, [.rectangle(index: 0)])

        view.redo()
        XCTAssertEqual(view.rectangles[0].bounds, resized)
    }

    func testDraggingOutAndBackAddsNoStep() throws {
        placeRectangle()
        window.mouseDown(with: try mouse(.leftMouseDown, topRight))
        window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 500, y: 400)))
        window.mouseDragged(with: try mouse(.leftMouseDragged, topRight))
        window.mouseUp(with: try mouse(.leftMouseUp, topRight))
        XCTAssertFalse(canUndo)
    }

    func testUndoFindsTheShapeAfterOlderOnesGoAway() throws {
        placeRectangle()
        view.rectangles.insert(TestFactory.createRectangle(), at: 0)
        view.selectedObjects = [.rectangle(index: 1)]
        let id = view.rectangles[1].id
        try window.sendMouseGesture(from: topRight, by: NSPoint(x: 50, y: 20))
        view.rectangles.remove(at: 0)

        view.undo()

        XCTAssertEqual(view.rectangles.map(\.id), [id])
        XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 200, y: 200, width: 200, height: 100))
    }

    func testARealResizeEndsALinkedClearAndAnEmptyPressDoesNot() throws {
        let other = makeOverlay(x: 800)
        defer {
            other.stopFadeLoop()
            other.close()
        }
        let windows = [window!, other]
        for isDrag in [false, true] {
            placeRectangle()
            other.overlayView.rectangles = [TestFactory.createRectangle()]
            windows.forEach { $0.undoManager?.beginUndoGrouping() }
            XCTAssertTrue(OverlayWindow.performClearAll(on: windows))
            windows.forEach { $0.undoManager?.endUndoGrouping() }
            placeRectangle()

            try window.sendMouseGesture(from: topRight, by: isDrag ? NSPoint(x: 50, y: 20) : .zero)
            view.undo()

            XCTAssertEqual(other.overlayView.rectangles.count, isDrag ? 0 : 1)
            windows.forEach { $0.undoManager?.removeAllActions() }
        }
    }

    // MARK: - Redactions

    func testAPixelateRedactionResamplesAfterAResizeAndAfterUndo() throws {
        placeRectangle(style: .pixelate)
        try sampleUntilSettled()
        XCTAssertEqual(view.rectangles[0].sample?.key, RedactionSampleKey(view.rectangles[0]))
        let capturesBefore = sampler.captureCount

        try window.sendMouseGesture(from: topRight, by: NSPoint(x: 50, y: 20))
        XCTAssertEqual(sampler.captureCount, capturesBefore + 1, "The drag starts from a fresh picture")
        try sampleUntilSettled()
        XCTAssertEqual(sampler.filterRequests.last?.map(\.screenRect.size), [NSSize(width: 250, height: 120)])
        XCTAssertEqual(view.rectangles[0].sample?.key, RedactionSampleKey(view.rectangles[0]))

        view.undo()
        XCTAssertNil(view.rectangles[0].sample, "The old pixels don't fit the restored size")
        try sampleUntilSettled()
        XCTAssertEqual(sampler.filterRequests.last?.map(\.screenRect.size), [NSSize(width: 200, height: 100)])
        XCTAssertEqual(view.rectangles[0].sample?.key, RedactionSampleKey(view.rectangles[0]))
    }

    func testTappingAModifierOnAHandleTakesNoPictureOfTheScreen() throws {
        placeRectangle(style: .pixelate)
        window.mouseDown(with: try mouse(.leftMouseDown, topRight))
        try pressModifiers(.shift)
        XCTAssertEqual(sampler.captureCount, 0)
        window.mouseUp(with: try mouse(.leftMouseUp, topRight))
        XCTAssertFalse(canUndo)
    }

    /// Draws and answers the sampler until it has nothing left to ask for.
    private func sampleUntilSettled() throws {
        for _ in 0..<4 {
            _ = try render()
            let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
            sampler.completeCaptures(with: DisplaySnapshot(image: try render(), displayFrame: frame))
            while sampler.hasPendingFilters { sampler.completeNextFilter() }
        }
    }

    // MARK: - What has handles

    func testOnlyASingleShapeHasCornerHandles() {
        placeRectangle()
        placeOval()
        view.lines = [Line(startPoint: start, endPoint: end, color: .red, lineWidth: 3)]
        view.arrows = [TestFactory.createArrow(start: start, end: end)]
        let stroke = TestFactory.createDrawingPath(points: [
            TestFactory.createTimedPoint(x: 200, y: 200), TestFactory.createTimedPoint(x: 400, y: 300, timestamp: 1),
        ])
        view.paths = [stroke]
        view.highlightPaths = [stroke]
        view.counterAnnotations = [CounterAnnotation(number: 1, position: start, color: .red)]
        view.textAnnotations = [TestFactory.createTextAnnotation(position: start)]

        for object in [SelectedObject.rectangle(index: 0), .circle(index: 0)] {
            view.selectedObjects = [object]
            XCTAssertEqual(view.resizeHandles(), ResizeHandle.corners, "\(object)")
        }
        let others: [SelectedObject] = [
            .line(index: 0), .arrow(index: 0), .path(index: 0), .highlight(index: 0), .counter(index: 0),
        ]
        for object in others {
            view.selectedObjects = [object]
            XCTAssertEqual(view.resizeHandles(), [], "\(object)")
        }
        view.selectedObjects = [.text(index: 0)]
        XCTAssertEqual(view.resizeHandles(), ResizeHandle.labelSides)
        view.selectedObjects = [.rectangle(index: 0), .circle(index: 0)]
        XCTAssertEqual(view.resizeHandles(), [])
    }

    func testCornerHandlesNeedTheSelectToolAndAnEditableOverlay() {
        placeRectangle()
        view.currentTool = .pen
        XCTAssertEqual(view.resizeHandles(), [])
        view.currentTool = .select
        view.isReadOnlyMode = true
        XCTAssertEqual(view.resizeHandles(), [])
        XCTAssertNil(view.handle(at: topRight))
        view.isReadOnlyMode = false
        XCTAssertEqual(view.handle(at: topRight), .corner(x: .max, y: .max))
    }

    func testACornerPressWithSeveralSelectedMovesThemAll() throws {
        placeRectangle()
        placeOval()
        view.selectedObjects = [.rectangle(index: 0), .circle(index: 0)]
        try window.sendMouseGesture(from: NSPoint(x: 403, y: 303), by: NSPoint(x: 10, y: 10))
        let moved = NSRect(x: 210, y: 210, width: 200, height: 100)
        XCTAssertEqual(view.rectangles[0].bounds, moved)
        XCTAssertEqual(view.circles[0].bounds, moved)
    }

    // MARK: - Moving and clicking

    func testACornerPressOnAnUnselectedShapeMovesIt() throws {
        placeRectangle(selected: false)
        try window.sendMouseGesture(from: end, by: NSPoint(x: 10, y: 10))
        XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 210, y: 210, width: 200, height: 100))
        XCTAssertEqual(view.selectedObjects, [.rectangle(index: 0)])
    }

    func testDraggingInsideASelectedOutlineStillMovesIt() throws {
        placeRectangle()
        try window.sendMouseGesture(from: NSPoint(x: 300, y: 250), by: NSPoint(x: 10, y: 10))
        XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 210, y: 210, width: 200, height: 100))
    }

    func testDraggingTheMiddleOfASmallShapeMovesIt() throws {
        view.rectangles = [TestFactory.createRectangle(start: start, end: NSPoint(x: 204, y: 204))]
        view.selectedObjects = [.rectangle(index: 0)]
        try window.sendMouseGesture(from: NSPoint(x: 202, y: 202), by: NSPoint(x: 30, y: 30))
        XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 230, y: 230, width: 4, height: 4))
    }

    // MARK: - Interruptions

    /// Drags the top right corner 50 pt right and 20 pt up without letting go.
    private func startResizing() throws {
        placeRectangle()
        window.mouseDown(with: try mouse(.leftMouseDown, topRight))
        window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 455, y: 325)))
        XCTAssertEqual(view.rectangles[0].bounds, resized)
    }

    private let resized = NSRect(x: 200, y: 200, width: 250, height: 120)

    /// The rest of the interrupted drag, which must not touch the shape again.
    private func finishDrag() throws {
        window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 500, y: 400)))
        window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 550, y: 450)))
        window.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 550, y: 450)))
    }

    func testAnInterruptedResizeSettlesAsOneStep() throws {
        let interruptions: [(name: String, run: () -> Void)] = [
            ("a tool change", { self.view.currentTool = .pen }),
            ("a quick picker", {
                self.window.beginQuickPicker(.color)
                self.window.cancelQuickPicker()
            }),
            ("Always-On", { self.window.prepareForAlwaysOnMode() }),
            ("hiding the overlay", { self.window.orderOut(nil) }),
            ("losing the keyboard", { self.window.resignKey() }),
        ]
        for (name, interrupt) in interruptions {
            view.currentTool = .select
            try startResizing()
            asOneStep(interrupt)
            XCTAssertNil(view.resizeHandle, name)
            try pressModifiers(.shift)
            try pressModifiers([])
            try finishDrag()
            XCTAssertEqual(view.rectangles[0].bounds, resized, name)

            view.undo()
            XCTAssertEqual(view.rectangles[0].bounds, NSRect(x: 200, y: 200, width: 200, height: 100), name)
            XCTAssertFalse(canUndo, name)
        }
    }

    func testAFreshPressSettlesAResizeWhoseMouseUpNeverArrived() throws {
        try startResizing()
        try asOneStep { window.mouseDown(with: try mouse(.leftMouseDown, NSPoint(x: 700, y: 500))) }
        XCTAssertNil(view.resizeHandle)
        XCTAssertEqual(view.rectangles[0].bounds, resized)
        XCTAssertTrue(canUndo)
    }

    func testUndoingADeleteMidResizeBringsBackTheOldSize() throws {
        try startResizing()
        asOneStep { view.deleteSelectedObjects() }
        try finishDrag()
        XCTAssertTrue(view.rectangles.isEmpty)
        view.undo()
        XCTAssertEqual(view.rectangles.map(\.bounds), [NSRect(x: 200, y: 200, width: 200, height: 100)])
        XCTAssertFalse(canUndo)
    }

    func testUndoMidResizeUndoesItAndIgnoresTheRestOfTheDrag() throws {
        try startResizing()
        window.undoManager?.groupsByEvent = true
        view.undo()
        window.undoManager?.groupsByEvent = false
        try finishDrag()
        XCTAssertEqual(view.rectangles.map(\.bounds), [NSRect(x: 200, y: 200, width: 200, height: 100)])
        XCTAssertFalse(canUndo)
    }

    func testAShapeThatFadesAwayMidResizeEndsTheGesture() throws {
        try startResizing()
        view.rectangles = []
        view.selectedObjects = []
        try finishDrag()
        XCTAssertNil(view.resizeHandle)
        XCTAssertFalse(canUndo)
    }

    func testAnInterruptedResizeRegistersNoLeftoverMove() throws {
        try startResizing()
        // A move that a picker cut off leaves its start behind.
        view.selectionOriginalData = [.rectangle(index: 0): (NSPoint.zero, NSPoint(x: 10, y: 10))]
        asOneStep { view.endResize() }
        try finishDrag()
        view.undo()
        XCTAssertFalse(canUndo, "Only the resize was a step")
    }

    func testInterruptingARedactionResizeEndsItsLivePreview() throws {
        placeRectangle(style: .pixelate)
        window.mouseDown(with: try mouse(.leftMouseDown, topRight))
        window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 455, y: 325)))
        asOneStep { view.currentTool = .pen }
        try sampleUntilSettled()
        XCTAssertNil(view.redactionSnapshot, "Nothing needs the picture of the screen anymore")
    }

    // MARK: - Pixels

    /// Renders the overlay into an image, one pixel per point.
    private func render() throws -> CGImage {
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(view.bounds.width),
                pixelsHigh: Int(view.bounds.height),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        view.draw(view.bounds)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.cgImage)
    }

    /// Whether the white fill of a handle shows at `point`.
    private func isWhite(at point: NSPoint, in image: CGImage) throws -> Bool {
        let row = image.height - 1 - Int(point.y)
        let color = try XCTUnwrap(
            NSBitmapImageRep(cgImage: image).colorAt(x: Int(point.x), y: row)?.usingColorSpace(.deviceRGB))
        return color.alphaComponent > 0.9
            && min(color.redComponent, color.greenComponent, color.blueComponent) > 0.9
    }

    func testCornerHandlesArePaintedOnASingleShapeOnly() throws {
        let corners = [bottomLeft, NSPoint(x: 405, y: 195), NSPoint(x: 195, y: 305), topRight]
        placeRectangle()
        let single = try render()
        for corner in corners {
            XCTAssertTrue(try isWhite(at: corner, in: single), "\(corner)")
        }

        placeOval()
        view.selectedObjects = [.rectangle(index: 0), .circle(index: 0)]
        let several = try render()
        for corner in corners {
            XCTAssertFalse(try isWhite(at: corner, in: several), "\(corner)")
        }

        view.selectedObjects = [.rectangle(index: 0)]
        view.isReadOnlyMode = true
        let readOnly = try render()
        for corner in corners {
            XCTAssertFalse(try isWhite(at: corner, in: readOnly), "\(corner)")
        }
    }
}
