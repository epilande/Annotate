import AppKit
import XCTest

@testable import Annotate

/// #130: Debug builds name their branch, commit, and build date; Release builds (a nil
/// identity) keep today's status icon and menu.
@MainActor
final class BuildIdentityTests: XCTestCase {
    private let stamped: [String: Any] = [
        BuildIdentity.branchKey: "ep/dev-build-identity",
        BuildIdentity.commitKey: "0210809",
        BuildIdentity.dateKey: "2026-12-09T18:30:00Z",
    ]

    // MARK: - Reading Info.plist

    func testReadsTheStampedKeys() {
        let identity = BuildIdentity(infoDictionary: stamped)

        XCTAssertEqual(identity.branch, "ep/dev-build-identity")
        XCTAssertEqual(identity.commit, "0210809")
        XCTAssertEqual(identity.date, Date(timeIntervalSince1970: 1_796_841_000))
    }

    func testMissingEmptyOrMalformedKeysReadAsNil() {
        XCTAssertEqual(BuildIdentity(infoDictionary: nil), BuildIdentity())
        XCTAssertEqual(BuildIdentity(infoDictionary: [:]), BuildIdentity())
        XCTAssertEqual(
            BuildIdentity(infoDictionary: [
                BuildIdentity.branchKey: "",
                BuildIdentity.commitKey: 42,
                BuildIdentity.dateKey: "yesterday",
            ]),
            BuildIdentity())
    }

    func testTestsRunAsADevBuild() {
        #if DEBUG
        XCTAssertNotNil(BuildIdentity.current)
        #else
        XCTAssertNil(BuildIdentity.current)
        #endif
    }

    // MARK: - Text

    func testTitleNamesBranchAndCommit() {
        XCTAssertEqual(BuildIdentity(infoDictionary: stamped).title, "Dev build · ep/dev-build-identity @ 0210809")
    }

    func testTitleOnADetachedHeadShowsTheCommit() {
        XCTAssertEqual(BuildIdentity(commit: "0210809").title, "Dev build · 0210809")
    }

    func testTitleWithoutGitIsJustDevBuild() {
        XCTAssertEqual(BuildIdentity().title, "Dev build")
        XCTAssertNil(BuildIdentity().source)
    }

    func testBuiltTextNeedsADate() {
        let date = Date(timeIntervalSince1970: 1_796_841_000)
        XCTAssertEqual(
            BuildIdentity(date: date).builtText,
            "Built \(date.formatted(date: .abbreviated, time: .shortened))")
        XCTAssertNil(BuildIdentity(commit: "0210809").builtText)
    }

    func testLinesAreTheTitleThenTheBuildDate() {
        let identity = BuildIdentity(infoDictionary: stamped)
        XCTAssertEqual(identity.lines, [identity.title, try XCTUnwrap(identity.builtText)])
        XCTAssertEqual(BuildIdentity(commit: "0210809").lines, ["Dev build · 0210809"])
    }

    // MARK: - About panel

    func testReleaseAboutPanelGetsNoOptions() {
        XCTAssertTrue(BuildIdentity.aboutPanelOptions(for: nil).isEmpty)
    }

    func testDevBuildAboutPanelCreditsNameTheBuild() throws {
        let identity = BuildIdentity(infoDictionary: stamped)
        let options = BuildIdentity.aboutPanelOptions(for: identity)

        XCTAssertEqual(options.count, 1)
        let credits = try XCTUnwrap(options[.credits] as? NSAttributedString)
        XCTAssertEqual(credits.string, identity.lines.joined(separator: "\n"))
        let paragraph = try XCTUnwrap(
            credits.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(paragraph.alignment, .center)
    }

    // MARK: - Status menu header

    func testReleaseHasNoMenuHeader() {
        XCTAssertTrue(BuildIdentity.statusMenuHeader(for: nil).isEmpty)
    }

    func testDevBuildMenuHeaderIsADisabledTitleAndASeparator() throws {
        let identity = BuildIdentity(infoDictionary: stamped)
        let items = BuildIdentity.statusMenuHeader(for: identity)

        XCTAssertEqual(items.count, 2)
        let header = try XCTUnwrap(items.first)
        XCTAssertEqual(header.title, "Dev build · ep/dev-build-identity @ 0210809")
        XCTAssertEqual(header.identifier, .buildIdentityHeader)
        XCTAssertFalse(header.isEnabled)
        XCTAssertNil(header.action)
        XCTAssertEqual(header.toolTip, identity.builtText)
        XCTAssertTrue(items[1].isSeparatorItem)
    }

    // MARK: - Status icon badge

    func testReleaseKeepsTheStatusIconAsIs() throws {
        let icon = try XCTUnwrap(AppDelegate.statusIcon(color: .gray, showing: nil))
        XCTAssertTrue(BuildIdentity.statusIcon(icon, badgedFor: nil) === icon)
    }

    func testDevBuildBadgesTheStatusIcon() throws {
        let icon = try XCTUnwrap(AppDelegate.statusIcon(color: .gray, showing: nil))
        let badged = BuildIdentity.statusIcon(icon, badgedFor: BuildIdentity())
        let original = render(icon)
        let marked = render(badged)

        XCTAssertEqual(badged.size, icon.size)
        XCTAssertFalse(badged.isTemplate)
        XCTAssertEqual(badged.accessibilityDescription, "Annotate")

        // An orange dot in the bottom right corner, whatever the system appearance.
        let dot = pixel(marked, at: NSPoint(x: BuildIdentity.badgeRect.midX, y: BuildIdentity.badgeRect.midY))
        XCTAssertGreaterThan(dot.redComponent, 0.9)
        XCTAssertEqual(dot.greenComponent, 0.6, accuracy: 0.15)
        XCTAssertLessThan(dot.blueComponent, 0.2)
        XCTAssertEqual(dot.alphaComponent, 1, accuracy: 0.01)

        // The ring is cleared next to the dot, so the dot reads as a badge on any ring color.
        let besideDot = NSPoint(x: 16.76, y: 7.04)
        XCTAssertGreaterThan(pixel(original, at: besideDot).alphaComponent, 0.5, "The ring runs here")
        XCTAssertEqual(pixel(marked, at: besideDot).alphaComponent, 0, accuracy: 0.01)

        // The rest of the icon is untouched.
        let farSide = NSPoint(x: 3.34, y: 14.66)
        XCTAssertGreaterThan(pixel(original, at: farSide).alphaComponent, 0.5, "The ring runs here")
        XCTAssertEqual(pixel(marked, at: farSide), pixel(original, at: farSide))
    }

    func testTheBadgeAlsoMarksCaptureConfirmations() throws {
        let saved = try XCTUnwrap(AppDelegate.statusIcon(color: .gray, showing: .saved))
        let badged = BuildIdentity.statusIcon(saved, badgedFor: BuildIdentity())

        XCTAssertEqual(badged.accessibilityDescription, "Capture saved")
        XCTAssertNotEqual(badged.tiffRepresentation, saved.tiffRepresentation)
    }

    // MARK: - Helpers

    private let scale: CGFloat = 2

    private func render(_ image: NSImage) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(image.size.width * scale),
            pixelsHigh: Int(image.size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0)!
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private func pixel(_ rep: NSBitmapImageRep, at point: NSPoint) -> NSColor {
        let x = Int(point.x * scale)
        let row = rep.pixelsHigh - 1 - Int(point.y * scale)
        return rep.colorAt(x: x, y: row)?.usingColorSpace(.deviceRGB) ?? .clear
    }
}
