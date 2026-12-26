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

    /// Stands in for `NSScreen` on macOS 27, whose equality and hash compare only the display ID.
    /// AppKit can hand back a new object for a display with a new frame, and that object is equal
    /// to the old one.
    private struct DisplayEqualScreen: Hashable {
        let displayID: CGDirectDisplayID?
        let frame: CGRect

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.displayID == rhs.displayID }
        func hash(into hasher: inout Hasher) { hasher.combine(displayID) }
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

    /// The kept key has to be the screen AppKit lists now, since its frame is the one a window is
    /// fitted to.
    func testKeptWindowIsKeyedByTheListedScreenWhenScreensCompareByDisplayID() throws {
        let before = DisplayEqualScreen(displayID: 1, frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let after = DisplayEqualScreen(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))

        let result = ScreenWindows.reconcile([before: "a"], with: [after], displayID: \.displayID)

        let (screen, window) = try XCTUnwrap(result.kept.first)
        XCTAssertEqual(result.kept.count, 1)
        XCTAssertEqual(window, "a")
        XCTAssertEqual(screen.frame, after.frame)
        XCTAssertEqual(result.removed, [])
    }

    func testRemovesWindowsWhoseDisplayIsGoneWhenScreensCompareByDisplayID() {
        let main = DisplayEqualScreen(displayID: 1, frame: .zero)
        let side = DisplayEqualScreen(displayID: 2, frame: .zero)

        let result = ScreenWindows.reconcile([main: "a", side: "b"], with: [main], displayID: \.displayID)

        XCTAssertEqual(result.kept, [main: "a"])
        XCTAssertEqual(result.removed, ["b"])
    }
}
