import XCTest

@testable import Annotate

/// A click with a shape tool draws nothing, through real mouse events.
@MainActor
final class SmallShapeTests: XCTestCase {
    var window: OverlayWindow!
    private var view: OverlayView { window.overlayView }

    private let tools: [ToolType] = [
        .arrow, .line, .rectangle, .filledRectangle, .redact, .circle, .filledCircle,
    ]
    private let press = NSPoint(x: 200, y: 200)

    override func setUp() {
        super.setUp()
        TestWindows.recordOpenWindows()
        AppDelegate.shared = nil
        window = OverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: .borderless,
            backing: .buffered,
            defer: false)
        window.undoManager?.groupsByEvent = false
        view.fadeMode = false
        view.redactionSampler = StubRedactionSampler()
        view.pickerUserDefaultsOverride = TestUserDefaults.create()
    }

    override func tearDown() {
        view.pickerUserDefaultsOverride = nil
        window.stopFadeLoop()
        window.close()
        window = nil
        TestUserDefaults.removeSuite()
        assertNoLeakedWindows()
        super.tearDown()
    }

    private var shapeCount: Int {
        view.arrows.count + view.lines.count + view.rectangles.count + view.circles.count
    }
    private var hasPreview: Bool {
        view.currentArrow != nil || view.currentLine != nil || view.currentRectangle != nil || view.currentCircle != nil
    }
    private var canUndo: Bool { window.undoManager?.canUndo == true }

    func testAClickDrawsNothingAndAddsNoUndoStep() throws {
        for tool in tools {
            view.currentTool = tool
            try window.sendMouseGesture(from: press)
            XCTAssertEqual(shapeCount, 0, "\(tool)")
            XCTAssertFalse(hasPreview, "\(tool)")
            XCTAssertFalse(canUndo, "\(tool)")
        }
    }

    func testADragUnderTheThresholdDrawsNothing() throws {
        for tool in tools {
            view.currentTool = tool
            window.mouseDown(with: try mouse(.leftMouseDown, press))
            window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 202, y: 202)))
            window.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 202, y: 202)))
            XCTAssertEqual(shapeCount, 0, "\(tool)")
            XCTAssertFalse(hasPreview, "\(tool)")
            XCTAssertFalse(canUndo, "\(tool)")
        }
    }

    func testADragAtTheThresholdDraws() throws {
        for (index, tool) in tools.enumerated() {
            view.currentTool = tool
            try window.sendMouseGesture(from: press, by: NSPoint(x: OverlayWindow.shapeDragThreshold, y: 1))
            XCTAssertEqual(shapeCount, index + 1, "\(tool)")
        }
    }

    func testAFlatDragKeepsOutlinesButNotAnInvisibleRedaction() throws {
        view.currentTool = .rectangle
        try window.sendMouseGesture(from: press, by: NSPoint(x: 100, y: 0))
        XCTAssertEqual(view.rectangles.count, 1)

        view.currentTool = .redact
        window.mouseDown(with: try mouse(.leftMouseDown, press))
        window.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 300, y: 200)))
        window.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: 300, y: 200)))
        XCTAssertEqual(view.rectangles.count, 1)
    }

    func testAClickKeepsRedo() throws {
        view.currentTool = .rectangle
        try window.sendMouseGesture(from: press, by: NSPoint(x: 100, y: 80))
        view.undo()
        try window.sendMouseGesture(from: press)
        XCTAssertEqual(window.undoManager?.canRedo, true)
        view.redo()
        XCTAssertEqual(view.rectangles.count, 1)
    }

    private func mouse(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
        try XCTUnwrap(TestEvents.createMouseEvent(type: type, location: point))
    }
}
