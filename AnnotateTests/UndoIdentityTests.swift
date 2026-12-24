import XCTest

@testable import Annotate

/// Undo and redo find the annotation they recorded by its id, not by where it sits in its
/// array. Deleting something and undoing that appends it, so an index taken before then can
/// point at a different annotation.
@MainActor
final class UndoIdentityTests: XCTestCase {
    var overlayView: OverlayView!
    var window: TestWindow!
    var undoManager: UndoManager!

    override nonisolated func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            overlayView = OverlayView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            overlayView.fadeMode = false
            window = TestWindow(
                contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false)
            window.contentView = overlayView
            undoManager = window.undoManager!
            undoManager.groupsByEvent = false
        }
    }

    override nonisolated func tearDown() {
        MainActor.assumeIsolated {
            overlayView.activeTextField?.removeFromSuperview()
            overlayView = nil
            window = nil
            undoManager = nil
        }
        super.tearDown()
    }

    private func asOneStep(_ body: () -> Void) {
        undoManager.beginUndoGrouping()
        body()
        undoManager.endUndoGrouping()
    }

    private func label(_ text: String, y: CGFloat) -> TextAnnotation {
        TextAnnotation(text: text, position: NSPoint(x: 100, y: y), color: .red, fontSize: 24, creationTime: 1)
    }

    /// Opens the editor on the label at `index`, as a double-click does, and commits `text`.
    private func editLabel(at index: Int, to text: String) {
        let existing = overlayView.textAnnotations[index]
        overlayView.editingTextAnnotationIndex = index
        overlayView.currentTextAnnotation = existing
        overlayView.createTextField(at: existing.position, withText: existing.text)
        guard let field = overlayView.activeTextField else {
            return XCTFail("Editing should open a text field")
        }
        field.stringValue = text
        overlayView.finalizeTextAnnotation(field)
    }

    private func stroke(x: CGFloat) -> DrawingPath {
        DrawingPath(
            points: [
                TimedPoint(point: NSPoint(x: x, y: 300), timestamp: 0),
                TimedPoint(point: NSPoint(x: x + 40, y: 320), timestamp: 1),
            ],
            color: .red,
            lineWidth: 2,
            creationTime: 1)
    }

    // MARK: - Label edits

    func testUndoingAnEditOfAnOlderLabelRestoresThatLabel() {
        let original = [label("Alpha", y: 400), label("Bravo", y: 300), label("Charlie", y: 200)]
        overlayView.textAnnotations = original

        asOneStep { editLabel(at: 0, to: "Alpha edited") }
        XCTAssertEqual(overlayView.textAnnotations.map(\.text), ["Alpha edited", "Bravo", "Charlie"])
        let edited = overlayView.textAnnotations

        undoManager.undo()
        XCTAssertEqual(
            overlayView.textAnnotations.map(\.text),
            ["Alpha", "Bravo", "Charlie"],
            "Undo restores the edited label and leaves the newest one alone")
        XCTAssertEqual(overlayView.textAnnotations, original)
        XCTAssertEqual(overlayView.textAnnotations.map(\.id), original.map(\.id))

        undoManager.redo()
        XCTAssertEqual(overlayView.textAnnotations, edited)
        XCTAssertEqual(overlayView.textAnnotations.map(\.id), original.map(\.id))
    }

    func testUndoingALabelEditFindsItsLabelAfterTheListIsReordered() {
        overlayView.textAnnotations = [label("Alpha", y: 400), label("Bravo", y: 300), label("Charlie", y: 200)]
        let bravo = overlayView.textAnnotations[1]

        asOneStep { editLabel(at: 1, to: "Bravo edited") }
        asOneStep {
            overlayView.selectedObjects = [.text(index: 0)]
            overlayView.deleteSelectedObjects()
        }
        undoManager.undo()
        XCTAssertEqual(overlayView.textAnnotations.map(\.text), ["Bravo edited", "Charlie", "Alpha"])

        undoManager.undo()
        XCTAssertEqual(overlayView.textAnnotations.map(\.text), ["Bravo", "Charlie", "Alpha"])
        XCTAssertEqual(overlayView.textAnnotations[0], bravo)
    }

    // MARK: - Adds

    /// Adds a second annotation of each kind as one step, then deletes the first ones and
    /// undoes that, which moves them after the second ones.
    private func addSecondsThenReorder() -> (firsts: [UUID], seconds: [UUID]) {
        let arrow1 = Arrow(startPoint: NSPoint(x: 10, y: 10), endPoint: NSPoint(x: 50, y: 50), color: .red, lineWidth: 2)
        let arrow2 = Arrow(startPoint: NSPoint(x: 60, y: 10), endPoint: NSPoint(x: 90, y: 50), color: .red, lineWidth: 2)
        let line1 = Line(startPoint: NSPoint(x: 10, y: 100), endPoint: NSPoint(x: 50, y: 100), color: .red, lineWidth: 2)
        let line2 = Line(startPoint: NSPoint(x: 60, y: 100), endPoint: NSPoint(x: 90, y: 100), color: .red, lineWidth: 2)
        let rect1 = Rectangle(startPoint: NSPoint(x: 10, y: 150), endPoint: NSPoint(x: 50, y: 190), color: .red, lineWidth: 2)
        let rect2 = Rectangle(startPoint: NSPoint(x: 60, y: 150), endPoint: NSPoint(x: 90, y: 190), color: .red, lineWidth: 2)
        let path1 = stroke(x: 100), path2 = stroke(x: 200)
        let highlight1 = stroke(x: 300), highlight2 = stroke(x: 400)
        let text1 = label("One", y: 500), text2 = label("Two", y: 450)
        let counter1 = CounterAnnotation(number: 1, position: NSPoint(x: 600, y: 100), color: .red)
        let counter2 = CounterAnnotation(number: 2, position: NSPoint(x: 650, y: 100), color: .red)

        overlayView.arrows = [arrow1]
        overlayView.lines = [line1]
        overlayView.rectangles = [rect1]
        overlayView.paths = [path1]
        overlayView.highlightPaths = [highlight1]
        overlayView.textAnnotations = [text1]
        overlayView.counterAnnotations = [counter1]
        overlayView.nextCounterNumber = 2

        asOneStep {
            overlayView.registerUndo(action: .addArrow(arrow2))
            overlayView.arrows.append(arrow2)
            overlayView.registerUndo(action: .addLine(line2))
            overlayView.lines.append(line2)
            overlayView.registerUndo(action: .addRectangle(rect2))
            overlayView.rectangles.append(rect2)
            overlayView.registerUndo(action: .addPath(path2))
            overlayView.paths.append(path2)
            overlayView.registerUndo(action: .addHighlight(highlight2))
            overlayView.highlightPaths.append(highlight2)
            overlayView.registerUndo(action: .addText(text2))
            overlayView.textAnnotations.append(text2)
            overlayView.registerUndo(action: .addCounter(counter2))
            overlayView.counterAnnotations.append(counter2)
            overlayView.nextCounterNumber = 3
        }
        asOneStep {
            overlayView.selectedObjects = [
                .arrow(index: 0), .line(index: 0), .rectangle(index: 0), .path(index: 0),
                .highlight(index: 0), .text(index: 0), .counter(index: 0),
            ]
            overlayView.deleteSelectedObjects()
        }
        undoManager.undo()

        return (
            [arrow1.id, line1.id, rect1.id, path1.id, highlight1.id, text1.id, counter1.id],
            [arrow2.id, line2.id, rect2.id, path2.id, highlight2.id, text2.id, counter2.id]
        )
    }

    private var idsByKind: [[UUID]] {
        [
            overlayView.arrows.map(\.id), overlayView.lines.map(\.id), overlayView.rectangles.map(\.id),
            overlayView.paths.map(\.id), overlayView.highlightPaths.map(\.id),
            overlayView.textAnnotations.map(\.id), overlayView.counterAnnotations.map(\.id),
        ]
    }

    func testUndoingAnAddRemovesThatAnnotationAfterTheListIsReordered() {
        let (firsts, seconds) = addSecondsThenReorder()
        XCTAssertEqual(idsByKind, zip(seconds, firsts).map { [$0, $1] }, "Undoing the delete appends the firsts")

        undoManager.undo()
        XCTAssertEqual(idsByKind, firsts.map { [$0] }, "Undoing the add removes the added annotation, not the last one")

        undoManager.redo()
        XCTAssertEqual(Set(idsByKind.flatMap { $0 }), Set(firsts + seconds))
    }

    func testUndoingAnAddAfterAnEraseIsUndoneRemovesThatAnnotation() {
        let first = label("One", y: 500), second = label("Two", y: 300)
        overlayView.textAnnotations = [first]
        asOneStep {
            overlayView.registerUndo(action: .addText(second))
            overlayView.textAnnotations.append(second)
        }
        asOneStep {
            overlayView.textAnnotations.removeAll { $0.id == first.id }
            overlayView.registerUndo(action: .eraseAnnotations([], [], [], [], [], [], [first], []))
        }
        undoManager.undo()
        XCTAssertEqual(overlayView.textAnnotations.map(\.id), [second.id, first.id])

        undoManager.undo()
        XCTAssertEqual(overlayView.textAnnotations.map(\.id), [first.id])
    }

    // MARK: - Moves

    func testUndoingAMoveMovesThatAnnotationAfterTheListIsReordered() {
        let arrows = [
            Arrow(startPoint: NSPoint(x: 10, y: 10), endPoint: NSPoint(x: 50, y: 50), color: .red, lineWidth: 2),
            Arrow(startPoint: NSPoint(x: 60, y: 10), endPoint: NSPoint(x: 90, y: 50), color: .red, lineWidth: 2),
        ]
        let lines = [
            Line(startPoint: NSPoint(x: 10, y: 100), endPoint: NSPoint(x: 50, y: 100), color: .red, lineWidth: 2),
            Line(startPoint: NSPoint(x: 60, y: 100), endPoint: NSPoint(x: 90, y: 100), color: .red, lineWidth: 2),
        ]
        let rectangles = [
            Rectangle(startPoint: NSPoint(x: 10, y: 150), endPoint: NSPoint(x: 50, y: 190), color: .red, lineWidth: 2),
            Rectangle(startPoint: NSPoint(x: 60, y: 150), endPoint: NSPoint(x: 90, y: 190), color: .red, lineWidth: 2),
        ]
        let paths = [stroke(x: 100), stroke(x: 200)]
        let highlights = [stroke(x: 300), stroke(x: 400)]
        let texts = [label("One", y: 500), label("Two", y: 450)]
        let counters = [
            CounterAnnotation(number: 1, position: NSPoint(x: 600, y: 100), color: .red),
            CounterAnnotation(number: 2, position: NSPoint(x: 650, y: 100), color: .red),
        ]
        overlayView.arrows = arrows
        overlayView.lines = lines
        overlayView.rectangles = rectangles
        overlayView.paths = paths
        overlayView.highlightPaths = highlights
        overlayView.textAnnotations = texts
        overlayView.counterAnnotations = counters
        overlayView.nextCounterNumber = 3

        // Move the second of each kind, recording each move the way a selection drag does.
        let moved: [SelectedObject] = [
            .arrow(index: 1), .line(index: 1), .rectangle(index: 1), .path(index: 1),
            .highlight(index: 1), .text(index: 1), .counter(index: 1),
        ]
        let before = moved.map { overlayView.getObjectPosition($0) }
        overlayView.selectedObjects = Set(moved)
        overlayView.moveSelectedObjects(by: NSPoint(x: 30, y: -20))
        asOneStep {
            for (object, from) in zip(moved, before) {
                overlayView.registerMoveUndo(
                    object: object, from: from!, to: overlayView.getObjectPosition(object)!)
            }
        }
        let afterMove = (
            overlayView.arrows[1], overlayView.lines[1], overlayView.rectangles[1], overlayView.paths[1],
            overlayView.highlightPaths[1], overlayView.textAnnotations[1], overlayView.counterAnnotations[1]
        )

        asOneStep {
            overlayView.selectedObjects = [
                .arrow(index: 0), .line(index: 0), .rectangle(index: 0), .path(index: 0),
                .highlight(index: 0), .text(index: 0), .counter(index: 0),
            ]
            overlayView.deleteSelectedObjects()
        }
        undoManager.undo()
        // [moved, first] for every kind.
        XCTAssertEqual(overlayView.arrows, [afterMove.0, arrows[0]])

        undoManager.undo()
        XCTAssertEqual(overlayView.arrows, [arrows[1], arrows[0]])
        XCTAssertEqual(overlayView.lines, [lines[1], lines[0]])
        XCTAssertEqual(overlayView.rectangles, [rectangles[1], rectangles[0]])
        XCTAssertEqual(overlayView.paths.map { $0.points.map(\.point) }, [paths[1], paths[0]].map { $0.points.map(\.point) })
        XCTAssertEqual(
            overlayView.highlightPaths.map { $0.points.map(\.point) },
            [highlights[1], highlights[0]].map { $0.points.map(\.point) })
        XCTAssertEqual(overlayView.textAnnotations, [texts[1], texts[0]])
        XCTAssertEqual(overlayView.counterAnnotations, [counters[1], counters[0]])

        undoManager.redo()
        XCTAssertEqual(overlayView.arrows, [afterMove.0, arrows[0]])
        XCTAssertEqual(overlayView.lines, [afterMove.1, lines[0]])
        XCTAssertEqual(overlayView.rectangles, [afterMove.2, rectangles[0]])
        XCTAssertEqual(overlayView.paths[0].points.map(\.point), afterMove.3.points.map(\.point))
        XCTAssertEqual(overlayView.highlightPaths[0].points.map(\.point), afterMove.4.points.map(\.point))
        XCTAssertEqual(overlayView.textAnnotations, [afterMove.5, texts[0]])
        XCTAssertEqual(overlayView.counterAnnotations, [afterMove.6, counters[0]])
    }
}
