import XCTest

@testable import Annotate

/// The resize and endpoint math and the handle layout, without a view.
final class ShapeResizeTests: XCTestCase {
    private typealias Sides = (x: BoxSide?, y: BoxSide?)
    private static let allCorners: [Sides] = [(.min, .min), (.max, .min), (.min, .max), (.max, .max)]

    /// Resizes a box spanning `box` and returns the new one with the handle held at the end.
    private func resize(
        _ box: NSRect, _ sides: Sides, by travel: NSPoint, keepsAspect: Bool = false, fromCenter: Bool = false
    ) -> (box: NSRect, handle: ResizeHandle) {
        let result = BoxResize(
            start: NSPoint(x: box.minX, y: box.minY),
            end: NSPoint(x: box.maxX, y: box.maxY),
            x: sides.x,
            y: sides.y
        ).applying(travel: travel, keepsAspect: keepsAspect, fromCenter: fromCenter)
        return (bounds(result), result.handle)
    }

    private func bounds(_ result: BoxResize.Result) -> NSRect {
        NSRect(
            x: min(result.start.x, result.end.x),
            y: min(result.start.y, result.end.y),
            width: abs(result.end.x - result.start.x),
            height: abs(result.end.y - result.start.y))
    }

    private func assertRect(
        _ actual: NSRect, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
        _ message: String = "", file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(actual.minX, x, accuracy: 0.001, "x \(message)", file: file, line: line)
        XCTAssertEqual(actual.minY, y, accuracy: 0.001, "y \(message)", file: file, line: line)
        XCTAssertEqual(actual.width, width, accuracy: 0.001, "width \(message)", file: file, line: line)
        XCTAssertEqual(actual.height, height, accuracy: 0.001, "height \(message)", file: file, line: line)
    }

    private let box = NSRect(x: 100, y: 100, width: 200, height: 100)

    // MARK: - Drags

    func testEachCornerMovesAndTheOppositeOneStaysPut() {
        let travel = NSPoint(x: 10, y: 20)
        assertRect(resize(box, (.min, .min), by: travel).box, 110, 120, 190, 80)
        assertRect(resize(box, (.max, .min), by: travel).box, 100, 120, 210, 80)
        assertRect(resize(box, (.min, .max), by: travel).box, 110, 100, 190, 120)
        assertRect(resize(box, (.max, .max), by: travel).box, 100, 100, 210, 120)
    }

    func testTheStoredPointOnTheGrabbedSideIsTheOneThatMoves() {
        let low = NSPoint(x: 100, y: 100), high = NSPoint(x: 300, y: 200)
        let orders: [(start: NSPoint, end: NSPoint)] = [
            (low, high), (high, low),
            (NSPoint(x: low.x, y: high.y), NSPoint(x: high.x, y: low.y)),
            (NSPoint(x: high.x, y: low.y), NSPoint(x: low.x, y: high.y)),
        ]
        for (start, end) in orders {
            let result = BoxResize(start: start, end: end, x: .max, y: .max)
                .applying(travel: NSPoint(x: 10, y: 20), keepsAspect: false, fromCenter: false)
            func moved(_ point: NSPoint) -> NSPoint {
                NSPoint(x: point.x == high.x ? 310 : 100, y: point.y == high.y ? 220 : 100)
            }
            XCTAssertEqual(result.start, moved(start))
            XCTAssertEqual(result.end, moved(end))
        }
    }

    func testNoTravelChangesNothingEvenBelowTheMinimumSize() {
        for keepsAspect in [false, true] {
            for fromCenter in [false, true] {
                let small = NSRect(x: 10, y: 10, width: 1, height: 0)
                let result = resize(
                    small, (.max, .max), by: .zero, keepsAspect: keepsAspect, fromCenter: fromCenter)
                XCTAssertEqual(result.box, small)
            }
        }
    }

    // MARK: - Modifiers

    func testKeepingTheRatioFollowsTheAxisThatGrewMost() {
        assertRect(resize(box, (.max, .max), by: NSPoint(x: 100, y: 0), keepsAspect: true).box, 100, 100, 300, 150)
        assertRect(resize(box, (.max, .max), by: NSPoint(x: 0, y: 100), keepsAspect: true).box, 100, 100, 400, 200)
        assertRect(resize(box, (.min, .min), by: NSPoint(x: 100, y: 50), keepsAspect: true).box, 200, 150, 100, 50)
    }

    func testResizingFromTheCenterMirrorsTheOppositeCorner() {
        for (corner, travel) in [
            ((BoxSide.max, BoxSide.max), NSPoint(x: 10, y: 20)), ((.min, .min), NSPoint(x: -10, y: -20)),
        ] {
            assertRect(resize(box, corner, by: travel, fromCenter: true).box, 90, 80, 220, 140)
        }
    }

    func testBothModifiersKeepTheRatioAndTheCenter() {
        let result = resize(box, (.max, .max), by: NSPoint(x: 100, y: 0), keepsAspect: true, fromCenter: true)
        assertRect(result.box, 0, 50, 400, 200)
    }

    // MARK: - Flips and the minimum side

    func testDraggingPastTheOppositeCornerFlips() {
        let acrossX = resize(box, (.max, .max), by: NSPoint(x: -250, y: 0))
        assertRect(acrossX.box, 50, 100, 50, 100)
        XCTAssertEqual(acrossX.handle, .corner(x: .min, y: .max))

        let acrossY = resize(box, (.max, .max), by: NSPoint(x: 0, y: -150))
        assertRect(acrossY.box, 100, 50, 200, 50)
        XCTAssertEqual(acrossY.handle, .corner(x: .max, y: .min))

        let both = resize(box, (.min, .min), by: NSPoint(x: 250, y: 150))
        assertRect(both.box, 300, 200, 50, 50)
        XCTAssertEqual(both.handle, .corner(x: .max, y: .max))
    }

    func testAFlipKeepsTheRatioAndTheCenter() {
        assertRect(
            resize(box, (.max, .max), by: NSPoint(x: -300, y: -150), keepsAspect: true).box, 0, 50, 100, 50)
        assertRect(
            resize(box, (.max, .max), by: NSPoint(x: -220, y: 0), fromCenter: true).box, 80, 100, 240, 100)
    }

    func testNoSideGoesBelowTheMinimum() {
        for corner in Self.allCorners {
            for keepsAspect in [false, true] {
                for fromCenter in [false, true] {
                    for dx in stride(from: CGFloat(-220), through: 220, by: 5) {
                        for dy in stride(from: CGFloat(-120), through: 120, by: 5) {
                            let result = resize(
                                box,
                                corner,
                                by: NSPoint(x: dx, y: dy),
                                keepsAspect: keepsAspect,
                                fromCenter: fromCenter)
                            XCTAssertGreaterThanOrEqual(result.box.width, 3.999)
                            XCTAssertGreaterThanOrEqual(result.box.height, 3.999)
                        }
                    }
                }
            }
        }
    }

    func testTheRatioSetsTheLongSideWhenTheShortOneIsAtTheMinimum() {
        let result = resize(box, (.max, .max), by: NSPoint(x: -200, y: -100), keepsAspect: true)
        assertRect(result.box, 100, 100, 8, 4)
    }

    func testAShapeWithNoSizeKeepsASquareRatio() {
        let point = NSRect(x: 100, y: 100, width: 0, height: 0)
        assertRect(resize(point, (.max, .max), by: NSPoint(x: 30, y: 10), keepsAspect: true).box, 100, 100, 30, 30)
        assertRect(resize(point, (.min, .min), by: NSPoint(x: -30, y: -10), keepsAspect: true).box, 70, 70, 30, 30)
    }

    // MARK: - Edges

    func testEachEdgeMovesAloneAndTheOtherAxisStaysPut() {
        let travel = NSPoint(x: 10, y: 20)
        assertRect(resize(box, (.min, nil), by: travel).box, 110, 100, 190, 100)
        assertRect(resize(box, (.max, nil), by: travel).box, 100, 100, 210, 100)
        assertRect(resize(box, (nil, .min), by: travel).box, 100, 120, 200, 80)
        assertRect(resize(box, (nil, .max), by: travel).box, 100, 100, 200, 120)
    }

    func testAnEdgeIgnoresTheRatioAndMirrorsAroundTheCenter() {
        let travel = NSPoint(x: 10, y: 20)
        assertRect(resize(box, (.max, nil), by: travel, keepsAspect: true).box, 100, 100, 210, 100)
        assertRect(resize(box, (.max, nil), by: travel, fromCenter: true).box, 90, 100, 220, 100)
        assertRect(resize(box, (nil, .min), by: travel, keepsAspect: true, fromCenter: true).box, 100, 120, 200, 60)
    }

    func testAnEdgeFlipsAndKeepsTheMinimumSide() {
        let flipped = resize(box, (.max, nil), by: NSPoint(x: -250, y: 0))
        assertRect(flipped.box, 50, 100, 50, 100)
        XCTAssertEqual(flipped.handle, .box(x: .min, y: nil))
        assertRect(resize(box, (nil, .max), by: NSPoint(x: 0, y: -99)).box, 100, 100, 200, 4)
    }

    func testAnEdgeLeavesASideBelowTheMinimumAlone() {
        let thin = NSRect(x: 100, y: 100, width: 200, height: 1)
        assertRect(resize(thin, (.max, nil), by: NSPoint(x: 10, y: 30)).box, 100, 100, 210, 1)
        assertRect(resize(thin, (nil, .max), by: NSPoint(x: 30, y: 0)).box, 100, 100, 200, 1, "No travel that counts")
    }

    // MARK: - Line ends

    private let lineStart = NSPoint(x: 100, y: 100)
    private let lineEnd = NSPoint(x: 200, y: 100)

    private func assertPoint(
        _ actual: NSPoint, _ x: CGFloat, _ y: CGFloat, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(actual.x, x, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(actual.y, y, accuracy: 0.001, file: file, line: line)
    }

    func testMovingOneEndKeepsTheOther() {
        let travel = NSPoint(x: 10, y: 20)
        let movedStart = EndpointMove(start: lineStart, end: lineEnd, movesStart: true).applying(travel: travel, snaps: false)
        assertPoint(movedStart.start, 110, 120)
        XCTAssertEqual(movedStart.end, lineEnd)
        let movedEnd = EndpointMove(start: lineStart, end: lineEnd, movesStart: false).applying(travel: travel, snaps: false)
        XCTAssertEqual(movedEnd.start, lineStart)
        assertPoint(movedEnd.end, 210, 120)
    }

    func testSnappingTurnsTheLineAroundTheOtherEnd() {
        let move = EndpointMove(start: lineStart, end: lineEnd, movesStart: false)
        // To (200, 110), closest to horizontal, and to (190, 200), closest to 45 degrees.
        assertPoint(move.applying(travel: NSPoint(x: 0, y: 10), snaps: true).end, 100 + hypot(100, 10), 100)
        let diagonal = hypot(90, 100) / 2.0.squareRoot()
        assertPoint(move.applying(travel: NSPoint(x: -10, y: 100), snaps: true).end, 100 + diagonal, 100 + diagonal)

        let fromStart = EndpointMove(start: lineStart, end: lineEnd, movesStart: true)
            .applying(travel: NSPoint(x: 95, y: 50), snaps: true)
        assertPoint(fromStart.start, 200, 100 + hypot(5, 50))
        XCTAssertEqual(fromStart.end, lineEnd)
    }

    func testSnappingChangesNothingBeforeTheEndMoves() {
        let end = NSPoint(x: 200, y: 130)
        let result = EndpointMove(start: lineStart, end: end, movesStart: false).applying(travel: .zero, snaps: true)
        XCTAssertEqual(result.end, end)
    }

    func testAnEndDroppedOnTheOtherOneStaysFinite() {
        let result = EndpointMove(start: lineStart, end: lineEnd, movesStart: false)
            .applying(travel: NSPoint(x: -100, y: 0), snaps: true)
        XCTAssertEqual(result.end, lineStart)
    }

    // MARK: - Handles

    func testShapeHandlesSitOnTheCornersAndEdgesWithA17PointHitArea() {
        let spots = HandleSpot.onShape(box)
        let expected: [(ResizeHandle, NSPoint)] = [
            (.corner(x: .min, y: .min), NSPoint(x: 100, y: 100)), (.corner(x: .max, y: .min), NSPoint(x: 300, y: 100)),
            (.corner(x: .min, y: .max), NSPoint(x: 100, y: 200)), (.corner(x: .max, y: .max), NSPoint(x: 300, y: 200)),
            (.box(x: nil, y: .min), NSPoint(x: 200, y: 100)), (.box(x: nil, y: .max), NSPoint(x: 200, y: 200)),
            (.box(x: .min, y: nil), NSPoint(x: 100, y: 150)), (.box(x: .max, y: nil), NSPoint(x: 300, y: 150)),
        ]
        XCTAssertEqual(spots.map(\.handle), expected.map(\.0))
        for (spot, (_, center)) in zip(spots, expected) {
            assertRect(spot.rect, center.x - 3.5, center.y - 3.5, 7, 7)
            assertRect(spot.hitRect, center.x - 8.5, center.y - 8.5, 17, 17)
        }
    }

    func testLabelHandlesKeepTheirFullHitArea() {
        let spots = HandleSpot.onLabel(NSRect(x: 0, y: 0, width: 12, height: 12))
        XCTAssertEqual(spots.map(\.handle), [.left, .right])
        assertRect(spots[0].hitRect, -8.5, -2.5, 17, 17)
        assertRect(spots[1].hitRect, 3.5, -2.5, 17, 17)
    }

    func testAnEdgeTooShortForItsHandleHasNone() {
        func edges(_ width: CGFloat, _ height: CGFloat) -> Set<ResizeHandle> {
            let handles = HandleSpot.onShape(NSRect(x: 0, y: 0, width: width, height: height)).map(\.handle)
            return Set(handles).subtracting(Self.allCorners.map { .box(x: $0.x, y: $0.y) })
        }
        XCTAssertEqual(edges(20, 20), [])
        XCTAssertEqual(edges(21, 20), [.box(x: nil, y: .min), .box(x: nil, y: .max)])
        XCTAssertEqual(edges(20, 21), [.box(x: .min, y: nil), .box(x: .max, y: nil)])
        XCTAssertEqual(edges(21, 21).count, 4)
    }

    func testShapeHitAreasNeverOverlapAndLeaveTheMiddleFree() {
        for size in [NSSize(width: 12, height: 15), NSSize(width: 21, height: 21), NSSize(width: 30, height: 14)] {
            let small = NSRect(origin: .zero, size: size)
            assertDisjoint(HandleSpot.onShape(small), leaving: NSPoint(x: small.midX, y: small.midY))
        }
        let corner = HandleSpot.onShape(NSRect(x: 0, y: 0, width: 12, height: 15))[0]
        assertRect(corner.hitRect, -8.5, -8.5, 12.5, 13.5)
    }

    func testLineHandlesSitOnBothEnds() {
        let spots = HandleSpot.onLine(from: lineEnd, to: lineStart, padding: 5)
        XCTAssertEqual(spots.map(\.handle), [.start, .end])
        XCTAssertEqual(spots.map(\.center), [lineEnd, lineStart])
        assertRect(spots[0].hitRect, 191.5, 91.5, 17, 17)
        assertRect(spots[1].hitRect, 91.5, 91.5, 17, 17)
    }

    func testAShortLineCanBeGrabbedInTheMiddleInEveryDirection() {
        for delta in [(10, 0), (-10, 0), (0, 10), (0, -10), (8, 8), (-8, 6), (3, -9), (0, 0)] {
            let end = NSPoint(x: 100 + delta.0, y: 100 + delta.1)
            assertDisjoint(
                HandleSpot.onLine(from: lineStart, to: end, padding: 5),
                leaving: NSPoint(x: (100 + end.x) / 2, y: (100 + end.y) / 2))
        }
    }

    private func assertDisjoint(
        _ spots: [HandleSpot], leaving middle: NSPoint, file: StaticString = #filePath, line: UInt = #line
    ) {
        for (index, spot) in spots.enumerated() {
            XCTAssertFalse(spot.hitRect.contains(middle), "\(spot)", file: file, line: line)
            for other in spots[(index + 1)...] {
                // Neighbors share a border, which rounding can turn into a hair of overlap.
                let overlap = spot.hitRect.intersection(other.hitRect)
                XCTAssertLessThan(min(overlap.width, overlap.height), 0.001, "\(spot) \(other)", file: file, line: line)
            }
        }
    }
}
