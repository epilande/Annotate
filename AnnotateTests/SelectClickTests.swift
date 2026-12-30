import XCTest

@testable import Annotate

/// What a click and a marquee drag select with the Select tool, through real mouse events.
@MainActor
final class SelectClickTests: XCTestCase {
    var window: OverlayWindow!
    private var view: OverlayView { window.overlayView }

    // The shape under test spans (200, 200) to (400, 300).
    private let start = NSPoint(x: 200, y: 200)
    private let end = NSPoint(x: 400, y: 300)
    private let center = NSPoint(x: 300, y: 250)
    private let leftEdge = NSPoint(x: 200, y: 250)
    private let emptySpace = NSPoint(x: 600, y: 500)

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
        view.currentTool = .select
    }

    override func tearDown() {
        window.stopFadeLoop()
        window.close()
        window = nil
        assertNoLeakedWindows()
        super.tearDown()
    }

    private func placeRectangle(filled: Bool = false) {
        var rectangle = TestFactory.createRectangle(start: start, end: end)
        if filled { rectangle.style = .filled }
        view.rectangles = [rectangle]
    }

    private func placeOval(filled: Bool = false) {
        var oval = TestFactory.createCircle(start: start, end: end)
        oval.filled = filled
        view.circles = [oval]
    }

    /// A line well away from the shape, already selected.
    private func placeSelectedLine() {
        view.lines = [
            Line(startPoint: NSPoint(x: 500, y: 100), endPoint: NSPoint(x: 600, y: 100), color: .red, lineWidth: 3)
        ]
        view.selectedObjects = [.line(index: 0)]
    }

    // MARK: - Clicks

    func testClickingTheEmptyCenterOfAnOutlineRectangleSelectsNothing() throws {
        placeRectangle()
        try window.sendMouseGesture(from: center)
        XCTAssertEqual(view.selectedObjects, [])
        XCTAssertFalse(view.isDrawingSelectionRect, "The click ends the marquee it started")
        XCTAssertNil(view.selectionRectStart)
        XCTAssertNil(view.selectionRectEnd)
    }

    func testClickingTheEmptyCenterOfAnOutlineOvalSelectsNothing() throws {
        placeOval()
        try window.sendMouseGesture(from: center)
        XCTAssertEqual(view.selectedObjects, [])
    }

    func testAClickThatSlipsAPointInTheEmptyCenterSelectsNothing() throws {
        placeRectangle()
        placeOval()
        try window.sendMouseGesture(from: center, by: NSPoint(x: 2, y: -1))
        XCTAssertEqual(view.selectedObjects, [])
    }

    func testClickingTheEmptyCenterDeselectsOtherObjects() throws {
        placeRectangle()
        placeSelectedLine()
        try window.sendMouseGesture(from: center)
        XCTAssertEqual(view.selectedObjects, [])
    }

    func testShiftClickingTheEmptyCenterKeepsTheSelection() throws {
        placeRectangle()
        placeOval()
        placeSelectedLine()
        try window.sendMouseGesture(from: center, modifierFlags: .shift)
        XCTAssertEqual(view.selectedObjects, [.line(index: 0)])
    }

    func testClickingTheStrokeSelectsAnOutlineShape() throws {
        placeRectangle()
        try window.sendMouseGesture(from: leftEdge)
        XCTAssertEqual(view.selectedObjects, [.rectangle(index: 0)])

        view.rectangles = []
        view.selectedObjects = []
        placeOval()
        try window.sendMouseGesture(from: leftEdge)
        XCTAssertEqual(view.selectedObjects, [.circle(index: 0)])
    }

    func testShiftClickingTheStrokeAddsAnOutlineShape() throws {
        placeRectangle()
        placeSelectedLine()
        try window.sendMouseGesture(from: leftEdge, modifierFlags: .shift)
        XCTAssertEqual(view.selectedObjects, [.line(index: 0), .rectangle(index: 0)])
    }

    func testClickingInsideAFilledShapeSelectsIt() throws {
        placeRectangle(filled: true)
        try window.sendMouseGesture(from: center)
        XCTAssertEqual(view.selectedObjects, [.rectangle(index: 0)])

        view.rectangles = []
        view.selectedObjects = []
        placeOval(filled: true)
        try window.sendMouseGesture(from: center)
        XCTAssertEqual(view.selectedObjects, [.circle(index: 0)])
    }

    func testClickingEmptySpaceDeselectsUnlessShiftIsHeld() throws {
        placeSelectedLine()
        try window.sendMouseGesture(from: emptySpace, modifierFlags: .shift)
        XCTAssertEqual(view.selectedObjects, [.line(index: 0)])

        try window.sendMouseGesture(from: emptySpace)
        XCTAssertEqual(view.selectedObjects, [])
    }

    // MARK: - Marquee drags

    func testMarqueeSelectsTheOutlineShapesItCovers() throws {
        placeRectangle()
        placeOval()
        placeSelectedLine()
        try window.sendMouseGesture(from: NSPoint(x: 150, y: 150), by: NSPoint(x: 300, y: 200))
        XCTAssertEqual(view.selectedObjects, [.rectangle(index: 0), .circle(index: 0)])
        XCTAssertFalse(view.isDrawingSelectionRect)
    }

    func testShiftMarqueeAddsToTheSelection() throws {
        placeRectangle()
        placeSelectedLine()
        try window.sendMouseGesture(
            from: NSPoint(x: 150, y: 150), by: NSPoint(x: 300, y: 200), modifierFlags: .shift)
        XCTAssertEqual(view.selectedObjects, [.line(index: 0), .rectangle(index: 0)])
    }

    func testAStraightMarqueeStillSelectsWhatItCrosses() throws {
        placeRectangle()
        try window.sendMouseGesture(from: NSPoint(x: 150, y: 250), by: NSPoint(x: 300, y: 0))
        XCTAssertEqual(view.selectedObjects, [.rectangle(index: 0)], "Horizontal")

        view.selectedObjects = []
        try window.sendMouseGesture(from: NSPoint(x: 300, y: 150), by: NSPoint(x: 0, y: 200))
        XCTAssertEqual(view.selectedObjects, [.rectangle(index: 0)], "Vertical")
    }
}
