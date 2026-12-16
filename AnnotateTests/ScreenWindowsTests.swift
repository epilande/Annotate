import CoreGraphics
import XCTest

@testable import Annotate

final class ScreenWindowsTests: XCTestCase {
    /// Stands in for `NSScreen`: two values with different names are different objects, and the
    /// display ID says which display each one shows.
    private struct Screen: Hashable {
        let name: String
        let displayID: CGDirectDisplayID?
    }

    private func reconcile(_ windows: [Screen: String], with screens: [Screen])
        -> (kept: [Screen: String], removed: [String])
    {
        ScreenWindows.reconcile(windows, with: screens, displayID: \.displayID)
    }

    func testKeepsWindowsWhoseScreenIsStillListed() {
        let main = Screen(name: "main", displayID: 1)
        let side = Screen(name: "side", displayID: 2)

        let result = reconcile([main: "a", side: "b"], with: [main, side])

        XCTAssertEqual(result.kept, [main: "a", side: "b"])
        XCTAssertEqual(result.removed, [])
    }

    func testRemovesWindowsWhoseDisplayIsGone() {
        let main = Screen(name: "main", displayID: 1)
        let side = Screen(name: "side", displayID: 2)

        let result = reconcile([main: "a", side: "b"], with: [main])

        XCTAssertEqual(result.kept, [main: "a"])
        XCTAssertEqual(result.removed, ["b"])
    }

    func testWindowFollowsItsDisplayToANewScreenObject() {
        let before = Screen(name: "before", displayID: 1)
        let after = Screen(name: "after", displayID: 1)

        let result = reconcile([before: "a"], with: [after])

        XCTAssertEqual(result.kept, [after: "a"])
        XCTAssertEqual(result.removed, [])
    }

    func testAddedScreenGetsNoWindowHere() {
        let main = Screen(name: "main", displayID: 1)
        let added = Screen(name: "added", displayID: 2)

        let result = reconcile([main: "a"], with: [main, added])

        XCTAssertEqual(result.kept, [main: "a"])
        XCTAssertNil(result.kept[added])
    }

    func testScreenWithoutDisplayIDIsMatchedOnlyByIdentity() {
        let before = Screen(name: "before", displayID: nil)
        let after = Screen(name: "after", displayID: nil)

        let result = reconcile([before: "a"], with: [after])

        XCTAssertEqual(result.kept, [:])
        XCTAssertEqual(result.removed, ["a"])
    }

    func testAListedScreenKeepsItsOwnWindowOverAStaleOneForTheSameDisplay() {
        let current = Screen(name: "current", displayID: 1)
        let stale = Screen(name: "stale", displayID: 1)

        let result = reconcile([current: "a", stale: "b"], with: [current])

        XCTAssertEqual(result.kept, [current: "a"])
        XCTAssertEqual(result.removed, ["b"])
    }
}
