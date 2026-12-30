import XCTest

@testable import Annotate

/// The corner resize math and the handle layout, without a view.
final class ShapeResizeTests: XCTestCase {
    private typealias Corner = (x: BoxSide, y: BoxSide)
    private static let allCorners: [Corner] = [(.min, .min), (.max, .min), (.min, .max), (.max, .max)]

    /// Resizes a box spanning `box` and returns the new one with the corner held at the end.
    private func resize(
        _ box: NSRect, _ corner: Corner, by travel: NSPoint, keepsAspect: Bool = false, fromCenter: Bool = false
    ) -> (box: NSRect, handle: ResizeHandle) {
        let result = BoxResize(
            start: NSPoint(x: box.minX, y: box.minY),
            end: NSPoint(x: box.maxX, y: box.maxY),
            x: corner.x,
            y: corner.y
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

    // MARK: - Handles

    func testCornerHandlesSitOnTheBoxCornersWithA17PointHitArea() {
        let corners = [NSPoint(x: 100, y: 100), NSPoint(x: 300, y: 100), NSPoint(x: 100, y: 200), NSPoint(x: 300, y: 200)]
        for (handle, corner) in zip(ResizeHandle.corners, corners) {
            assertRect(handle.rect(in: box), corner.x - 3.5, corner.y - 3.5, 7, 7)
            assertRect(handle.hitRect(in: box), corner.x - 8.5, corner.y - 8.5, 17, 17)
        }
    }

    func testSideHandlesKeepTheirFullHitArea() {
        let small = NSRect(x: 0, y: 0, width: 12, height: 12)
        assertRect(ResizeHandle.left.hitRect(in: small), -8.5, -2.5, 17, 17)
        assertRect(ResizeHandle.right.hitRect(in: small), 3.5, -2.5, 17, 17)
    }

    func testCornerHitAreasLeaveTheMiddleOfASmallBoxFree() {
        let small = NSRect(x: 0, y: 0, width: 12, height: 15)
        let areas = ResizeHandle.corners.map { $0.hitRect(in: small) }
        assertRect(areas[0], -8.5, -8.5, 12.5, 13.5)
        assertRect(areas[3], 8, 10, 12.5, 13.5)
        for (index, area) in areas.enumerated() {
            XCTAssertFalse(area.contains(NSPoint(x: small.midX, y: small.midY)))
            for other in areas[(index + 1)...] {
                XCTAssertFalse(area.intersects(other))
            }
        }
    }
}
