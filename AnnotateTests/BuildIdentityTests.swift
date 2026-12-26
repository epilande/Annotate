import AppKit
import XCTest

@testable import Annotate

/// #130: Debug builds name their branch, commit, and build date; Release builds (a nil
/// identity) keep today's menu and About panel.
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
}
