import XCTest

@testable import Annotate

/// Select tool gestures and the undo stack: only one that moves something adds a step.
@MainActor
final class SelectMoveUndoTests: XCTestCase {
    var window: OverlayWindow!
    private var view: OverlayView { window.overlayView }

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
    }

    override func tearDown() {
        window.stopFadeLoop()
        window.close()
        window = nil
        assertNoLeakedWindows()
        super.tearDown()
    }

    /// One of every kind a move handles, with a point that hits each.
    private func placeOneOfEachKind() -> [(object: SelectedObject, hit: NSPoint)] {
        func stroke(y: CGFloat) -> DrawingPath {
            TestFactory.createDrawingPath(points: [
                TestFactory.createTimedPoint(x: 300, y: y),
                TestFactory.createTimedPoint(x: 350, y: y, timestamp: 1),
            ])
        }
        view.arrows = [TestFactory.createArrow(start: NSPoint(x: 100, y: 100), end: NSPoint(x: 150, y: 100))]
        view.lines = [
            Line(startPoint: NSPoint(x: 100, y: 200), endPoint: NSPoint(x: 150, y: 200), color: .red, lineWidth: 3)
        ]
        view.rectangles = [
            TestFactory.createRectangle(start: NSPoint(x: 400, y: 100), end: NSPoint(x: 450, y: 150))
        ]
        view.circles = [TestFactory.createCircle(start: NSPoint(x: 500, y: 100), end: NSPoint(x: 550, y: 150))]
        view.paths = [stroke(y: 300)]
        view.highlightPaths = [stroke(y: 400)]
        view.textAnnotations = [
            TextAnnotation(text: "Label", position: NSPoint(x: 100, y: 450), color: .red, fontSize: 18)
        ]
        view.counterAnnotations = [CounterAnnotation(number: 1, position: NSPoint(x: 600, y: 450), color: .red)]
        view.currentTool = .select

        view.selectedObjects = [.text(index: 0)]
        let label = view.calculateSelectionBoundingBox()
        view.selectedObjects = []
        return [
            (.arrow(index: 0), NSPoint(x: 125, y: 100)),
            (.line(index: 0), NSPoint(x: 125, y: 200)),
            (.rectangle(index: 0), NSPoint(x: 400, y: 125)),
            (.circle(index: 0), NSPoint(x: 500, y: 125)),
            (.path(index: 0), NSPoint(x: 300, y: 300)),
            (.highlight(index: 0), NSPoint(x: 300, y: 400)),
            (.text(index: 0), NSPoint(x: label.midX, y: label.midY)),
            (.counter(index: 0), NSPoint(x: 600, y: 450)),
        ]
    }

    private func points(of object: SelectedObject) -> [NSPoint] {
        switch view.getObjectPosition(object) {
        case let point as NSPoint: return [point]
        case let ends as (NSPoint, NSPoint): return [ends.0, ends.1]
        case let points as [NSPoint]: return points
        default: return []
        }
    }

    private func assertPoints(
        of object: SelectedObject, equal expected: [NSPoint], _ message: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let actual = points(of: object)
        XCTAssertFalse(expected.isEmpty, message, file: file, line: line)
        XCTAssertEqual(actual.count, expected.count, message, file: file, line: line)
        for (actual, expected) in zip(actual, expected) {
            XCTAssertEqual(actual.x, expected.x, accuracy: 0.001, message, file: file, line: line)
            XCTAssertEqual(actual.y, expected.y, accuracy: 0.001, message, file: file, line: line)
        }
    }

    func testClickingWithSelectKeepsTheRedoStack() throws {
        view.lines = [
            Line(startPoint: NSPoint(x: 100, y: 200), endPoint: NSPoint(x: 150, y: 200), color: .red, lineWidth: 3)
        ]
        view.currentTool = .arrow
        try window.sendMouseGesture(from: NSPoint(x: 300, y: 300), by: NSPoint(x: 100, y: 50))
        let drawn = view.arrows
        XCTAssertEqual(drawn.count, 1)
        view.undo()
        XCTAssertTrue(view.arrows.isEmpty)

        view.currentTool = .select
        try window.sendMouseGesture(from: NSPoint(x: 125, y: 200))
        XCTAssertEqual(view.selectedObjects, [.line(index: 0)])

        view.redo()
        XCTAssertEqual(view.arrows.map(\.id), drawn.map(\.id), "The click must not drop the undone arrow")
    }

    func testClickingObjectsAddsNoUndoSteps() throws {
        let objects = placeOneOfEachKind()
        let manager = try XCTUnwrap(window.undoManager)

        for (object, hit) in objects {
            try window.sendMouseGesture(from: hit)
            XCTAssertEqual(view.selectedObjects, [object])
            XCTAssertFalse(manager.canUndo, "Clicking \(object) moved nothing")
        }
        view.selectAllObjects()
        try window.sendMouseGesture(from: NSPoint(x: 250, y: 250))
        XCTAssertEqual(view.selectedObjects.count, objects.count)
        XCTAssertFalse(manager.canUndo, "Clicking inside a multi-selection moved nothing")
    }

    func testUndoAfterClicksUndoesTheLastRealMove() throws {
        let objects = placeOneOfEachKind()
        let before = points(of: .arrow(index: 0))
        try window.sendMouseGesture(from: objects[0].hit, by: NSPoint(x: 40, y: -20))
        for (_, hit) in objects.dropFirst() {
            try window.sendMouseGesture(from: hit)
        }

        view.undo()

        assertPoints(of: .arrow(index: 0), equal: before, "One undo puts the arrow back")
    }

    func testDraggingAnObjectAddsOneStepThatPutsItBack() throws {
        let objects = placeOneOfEachKind()
        let manager = try XCTUnwrap(window.undoManager)

        for (object, hit) in objects {
            let before = points(of: object)
            try window.sendMouseGesture(from: hit, by: NSPoint(x: 12, y: -8))
            let moved = before.map { NSPoint(x: $0.x + 12, y: $0.y - 8) }
            assertPoints(of: object, equal: moved, "\(object) moved")

            view.undo()
            assertPoints(of: object, equal: before, "Undo puts \(object) back")
            XCTAssertFalse(manager.canUndo, "Dragging \(object) is one step")

            view.redo()
            assertPoints(of: object, equal: moved, "Redo moves \(object) again")
            view.undo()
        }
    }

    func testDraggingAMultiSelectionAddsOneStepThatPutsEverythingBack() throws {
        let objects = placeOneOfEachKind().map(\.object)
        let before = objects.map { points(of: $0) }
        view.selectAllObjects()

        try window.sendMouseGesture(from: NSPoint(x: 250, y: 250), by: NSPoint(x: 0, y: 15))
        for (object, before) in zip(objects, before) {
            assertPoints(of: object, equal: before.map { NSPoint(x: $0.x, y: $0.y + 15) }, "\(object) moved")
        }

        view.undo()
        for (object, before) in zip(objects, before) {
            assertPoints(of: object, equal: before, "Undo puts \(object) back")
        }
        XCTAssertEqual(window.undoManager?.canUndo, false, "The whole drag is one step")
    }

    func testDraggingBackToTheStartAddsNoStep() throws {
        // Thirds are inexact, so going out and back leaves rounding behind.
        view.arrows = [
            TestFactory.createArrow(start: NSPoint(x: 100.0 / 3, y: 100), end: NSPoint(x: 1000.0 / 3, y: 100))
        ]
        let before = view.arrows[0].startPoint.x
        view.arrows[0].startPoint.x = before + 700.1 - 700.1
        XCTAssertNotEqual(view.arrows[0].startPoint.x, before, "The case under test needs a rounding difference")

        view.registerMoveUndo(
            object: .arrow(index: 0),
            from: (NSPoint(x: before, y: 100), view.arrows[0].endPoint),
            to: (view.arrows[0].startPoint, view.arrows[0].endPoint))

        XCTAssertEqual(window.undoManager?.canUndo, false)
    }
}
