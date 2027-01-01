import SwiftUI
import XCTest

@testable import Annotate

@MainActor
final class SettingsSearchTests: XCTestCase {
    private func panes(_ query: String) -> [SettingsPane] {
        SettingsSearch.results(for: query).map(\.pane)
    }

    private func found(_ query: String) -> [SettingsDestination] {
        SettingsSearch.results(for: query).flatMap { $0.matches.map(\.destination) }
    }

    // MARK: - Matching

    func testSingleWordFindsSettingsByTitle() {
        XCTAssertEqual(found("dock"), [.item(.showInDock)])
        XCTAssertEqual(found("opacity").filter { $0 == .item(.boardOpacity) }.count, 1)
        XCTAssertEqual(panes("notifications"), [.capture])
    }

    func testSynonymsFindSettings() {
        let expectations: [(String, [SettingsDestination])] = [
            ("hotkey", [.section(.keyboardShortcuts), .item(.activationShortcut), .item(.alwaysOnMode)]),
            ("hotkeys", [.item(.activationShortcut)]),
            ("keyboard", [.section(.keyboardShortcuts), .item(.activationShortcut), .item(.showShortcutsInToolbar)]),
            ("shortcut", [.item(.activationShortcut), .item(.dimmingShortcutShowsSpotlight)]),
            ("radius", [.item(.cursorSize), .item(.spotlightSize), .item(.clearAreaSize), .item(.clickEffectSize)]),
            ("size", [.item(.defaultTextSize), .item(.spotlightSize), .item(.clearAreaSize), .shortcut(.increaseSize)]),
            ("spotlight", [.item(.cursorSpotlight), .item(.spotlightSize), .item(.clearAreaSize)]),
            ("clear area", [.item(.spotlightSize), .item(.dimBackground), .item(.clearAreaSize)]),
            ("dim", [
                .item(.dimBackground), .item(.dimmingAmount), .item(.dimAutomatically),
                .item(.dimmingShortcutShowsSpotlight), .shortcut(.toggleBackgroundDimming),
            ]),
            ("color", [.section(.colorPalette), .item(.effectColor), .item(.colorShortcuts), .shortcut(.colorPicker)]),
            ("palette", [.section(.colorPalette), .item(.colorShortcuts)]),
            ("blackboard", [.item(.enableBoard), .shortcut(.toggleBoard)]),
            ("crosshair", [.item(.cursorStyle)]),
            ("pixelate", [.item(.redactionStyle), .shortcut(.redact)]),
            ("screenshot", [.section(.capture), .item(.captureFolder), .shortcut(.captureArea)]),
            ("undo", [.builtInShortcut("⌘Z")]),
            ("⌘Z", [.builtInShortcut("⌘Z")]),
        ]
        for (query, destinations) in expectations {
            let found = found(query)
            for destination in destinations {
                XCTAssertTrue(found.contains(destination), "\(query) must find \(destination), found \(found)")
            }
        }
    }

    func testAPaneMatchesItsOwnNameAndSynonyms() {
        XCTAssertTrue(panes("hotkey").contains(.shortcuts))
        for pane in SettingsPane.allCases {
            XCTAssertTrue(panes(pane.title).contains(pane), pane.title)
            XCTAssertTrue(panes(pane.subtitle).contains(pane), pane.subtitle)
        }
    }

    func testEveryWordMustMatchInAnyOrderIgnoringCase() {
        XCTAssertEqual(found("size cursor"), found("cursor size"))
        XCTAssertTrue(found("cursor size").contains(.item(.cursorSize)))
        XCTAssertEqual(found("  DIM   Background "), found("background dim"))
        XCTAssertTrue(found("DIM background").contains(.item(.dimBackground)))
        XCTAssertEqual(panes("dim zzzz"), [])
    }

    func testWordsMatchFromTheirStart() {
        XCTAssertTrue(found("pen").contains(.shortcut(.pen)))
        XCTAssertFalse(found("lay").contains(.item(.showToolbar)), "The middle of \"Display\" must not match")
    }

    func testASectionAndSettingWithOneTitleAreListedOnce() {
        XCTAssertEqual(
            SettingsSearch.results(for: "fade").first?.matches.filter { $0.title == "Fade Mode" }.map(\.destination),
            [.item(.fadeMode)])
    }

    func testColorsIsListedUnderColorPicker() {
        XCTAssertEqual(
            found("palette color").filter { $0.pane == .shortcuts },
            [.shortcut(.colorPicker), .item(.colorShortcuts)])
    }

    func testAPaneNameAloneDoesNotListEverySettingInIt() {
        XCTAssertFalse(found("cursor").contains(.item(.dimmingAmount)))
        XCTAssertTrue(found("cursor dimming amount").contains(.item(.dimmingAmount)))
    }

    func testASectionSubtitleMatchesWhenNothingCloserDoes() {
        XCTAssertEqual(found("presentations"), [.section(.cursorHighlight)])
    }

    func testUnknownQueryMatchesNothing() {
        XCTAssertEqual(SettingsSearch.results(for: "zzzz"), [])
        XCTAssertEqual(SettingsSearch.results(for: "?!"), [])
    }

    func testBlankQueryShowsEveryPaneWithoutMatches() {
        for query in ["", "   "] {
            XCTAssertEqual(panes(query), SettingsPane.allCases)
            XCTAssertEqual(found(query), [])
        }
    }

    // MARK: - Every setting is searchable

    func testEveryTitleFindsItsRow() {
        for row in SettingsSearch.allRows {
            XCTAssertTrue(found(row.title).contains(row.destination), row.title)
        }
        for section in SettingsSection.allCases {
            let sameTitle = SettingsItem.allCases.first { $0.section == section && $0.title == section.title }
            let destination = sameTitle.map(SettingsDestination.item) ?? .section(section)
            XCTAssertEqual(found(section.title).filter { $0 == destination }, [destination], section.title)
        }
    }

    func testEveryCatalogEntryIsARow() {
        let rows = Set(SettingsSearch.allRows.map(\.destination))
        for item in SettingsItem.allCases {
            XCTAssertTrue(rows.contains(.item(item)), item.title)
        }
        for key in ShortcutKey.allCases where key.paletteSlot == nil {
            XCTAssertTrue(rows.contains(.shortcut(key)), key.displayName)
        }
        for shortcut in ShortcutsSettingsView.builtInShortcuts {
            XCTAssertTrue(rows.contains(.builtInShortcut(shortcut.id)), shortcut.label)
        }
    }

    private static let paneFiles: [SettingsPane: [String]] = [
        .general: ["GeneralSettingsView"],
        .tools: ["ToolsSettingsView", "PaletteSettingsView"],
        .board: ["BoardSettingsView"],
        .cursor: ["CursorSettingsView"],
        .capture: ["CaptureSettingsView"],
        .shortcuts: ["ShortcutsSettingsView"],
    ]

    /// A pane's source files. Skips when it can't be read, as in Xcode's run inside the app's sandbox.
    /// CI's `swift test` job can read it.
    private func sources(of pane: SettingsPane) throws -> [String] {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Annotate")
        guard FileManager.default.isReadableFile(atPath: #filePath) else {
            throw XCTSkip("The sources aren't readable from this test run")
        }
        return try XCTUnwrap(Self.paneFiles[pane])
            .map { try String(contentsOf: folder.appendingPathComponent("\($0).swift"), encoding: .utf8) }
    }

    /// A control titled with its own text would show a setting the search can't find. Reads each
    /// control up to its `.settingsRow(`, so a later row's title can't stand in for its own.
    func testEveryControlInThePanesTakesItsTitleFromTheCatalog() throws {
        let control = try Regex(#"\b(Toggle|Picker|LabeledContent|SettingsSliderRow|Stepper|TextField|ColorPicker|DatePicker)\s*[({]"#)
        let marks = ["SettingsLabel(", ".settingsTarget(", "item: .", "item: item,", "SettingsItem."]
        for source in try SettingsPane.allCases.flatMap(sources(of:)) {
            let starts = source.ranges(of: control).map(\.lowerBound)
            for (start, end) in zip(starts, starts.dropFirst() + [source.endIndex]) {
                let rest = source[start..<end]
                let text = rest[..<(rest.firstRange(of: ".settingsRow(")?.lowerBound ?? end)]
                XCTAssertTrue(
                    marks.contains { text.contains($0) },
                    "Name this control with a SettingsItem so the search finds it: \(text.prefix(80))")
            }
        }
    }

    func testEveryCatalogEntryIsShownInItsPane() throws {
        for pane in SettingsPane.allCases {
            let source = try sources(of: pane).joined(separator: "\n")
            for item in SettingsItem.allCases where item.pane == pane {
                XCTAssertTrue(
                    ["settingsRow(.\(item))", "item: .\(item),", "Row(.\(item))"].contains { source.contains($0) },
                    "\(item) is in the catalog but \(pane.title) has no row to scroll to")
            }
            for section in SettingsSection.allCases where section.pane == pane {
                XCTAssertTrue(source.contains("SettingsHeader(.\(section))"), "\(section) has no header in \(pane.title)")
            }
        }
    }

    // MARK: - Hidden rows

    func testHiddenCursorRowsPointAtARowThatShows() {
        var hiddenCount = 0
        for style in ActiveCursorStyle.allCases {
            for bits in 0..<16 {
                let rows = CursorRows(
                    style: style,
                    spotlight: bits & 1 != 0,
                    dimming: bits & 2 != 0,
                    clickEffect: bits & 4 != 0,
                    hasDimmingShortcut: bits & 8 != 0)
                let destinations = SettingsItem.allCases.map(SettingsDestination.item)
                    + SettingsSection.allCases.map(SettingsDestination.section)
                for destination in destinations {
                    guard let hidden = rows.hidden(destination) else { continue }
                    hiddenCount += 1
                    XCTAssertNil(rows.hidden(hidden.substitute), "\(destination) points at a hidden row in \(rows)")
                }
            }
        }
        XCTAssertGreaterThan(hiddenCount, 0)
    }

    func testCursorRowsThatHideWithEverythingOff() {
        let off = CursorRows(
            style: .none, spotlight: false, dimming: false, clickEffect: false, hasDimmingShortcut: false)
        XCTAssertEqual(
            SettingsItem.allCases.filter { !off.shows($0) },
            [
                .cursorSize, .spotlightSize, .dimmingAmount, .clearAreaSize, .dimAutomatically,
                .dimmingShortcutShowsSpotlight, .clickEffectSize, .effectColor, .onlyShowWhileAnnotating,
            ])
        XCTAssertEqual(SettingsSection.allCases.filter { !off.shows($0) }, [.hideEffectsIn])
        XCTAssertEqual(SettingsItem.allCases.filter { !allRows.shows($0) }, [.clearAreaSize])
    }

    func testOnlyOneSizeRowShowsForTheClearArea() {
        var rows = CursorRows(
            style: .none, spotlight: false, dimming: true, clickEffect: false, hasDimmingShortcut: false)
        XCTAssertTrue(rows.shows(.clearAreaSize))
        XCTAssertFalse(rows.shows(.spotlightSize))
        rows.spotlight = true
        XCTAssertFalse(rows.shows(.clearAreaSize))
        XCTAssertTrue(rows.shows(.spotlightSize))
        XCTAssertEqual(rows.hidden(.item(.clearAreaSize))?.substitute, .item(.spotlightSize))
    }

    // MARK: - Navigation

    private let allRows = CursorRows(
        style: .circle, spotlight: true, dimming: true, clickEffect: true, hasDimmingShortcut: true)

    func testChoosingAResultOpensItsPaneAndTintsItsRow() {
        let navigation = SettingsNavigation()
        navigation.search(for: "radius")
        XCTAssertEqual(navigation.selection, .general, "Typing must not switch panes")
        XCTAssertEqual(navigation.highlights(cursorRows: allRows), [])

        navigation.open(.item(.spotlightSize), cursorRows: allRows)
        XCTAssertEqual(navigation.selection, .cursor)
        XCTAssertEqual(navigation.highlights(cursorRows: allRows), [.item(.spotlightSize)])

        var rows = allRows
        rows.spotlight = false
        XCTAssertEqual(navigation.highlights(cursorRows: rows), [.item(.cursorSpotlight)])
    }

    func testChoosingAPaneTintsEveryMatchInIt() {
        let navigation = SettingsNavigation()
        navigation.search(for: "radius")
        navigation.open(.pane(.cursor), cursorRows: allRows)
        XCTAssertEqual(navigation.selection, .cursor)
        XCTAssertEqual(
            navigation.highlights(cursorRows: allRows),
            [.item(.cursorSize), .item(.spotlightSize), .item(.spotlightSize), .item(.clickEffectSize)],
            "Clear Area Size points at Spotlight Size while the spotlight is on")
    }

    func testRevealingTheChosenSettingScrollsToIt() {
        var hidden = allRows
        hidden.spotlight = false
        hidden.dimming = false
        var shown = hidden
        shown.dimming = true
        let navigation = SettingsNavigation()
        navigation.search(for: "clear area size")
        navigation.open(.item(.clearAreaSize), cursorRows: hidden)
        XCTAssertEqual(navigation.scrollTarget(cursorRows: hidden), .item(.dimBackground))
        let jumps = navigation.jumps

        navigation.cursorRowsChanged(from: hidden, to: shown)
        XCTAssertEqual(navigation.jumps, jumps + 1)
        XCTAssertEqual(navigation.scrollTarget(cursorRows: shown), .item(.clearAreaSize))

        // A change that leaves the tint where it is must not move the pane.
        var unrelated = shown
        unrelated.clickEffect.toggle()
        navigation.cursorRowsChanged(from: shown, to: unrelated)
        XCTAssertEqual(navigation.jumps, jumps + 1)

        navigation.search(for: "")
        navigation.cursorRowsChanged(from: shown, to: hidden)
        XCTAssertEqual(navigation.jumps, jumps + 1, "Without a chosen result, nothing scrolls")
    }

    func testTurningASettingOffMovesTheTintWithoutScrolling() {
        var dimming = allRows
        dimming.spotlight = false
        var off = dimming
        off.dimming = false
        let navigation = SettingsNavigation()
        navigation.search(for: "clear area size")
        navigation.open(.item(.clearAreaSize), cursorRows: dimming)
        let jumps = navigation.jumps

        navigation.cursorRowsChanged(from: dimming, to: off)
        XCTAssertEqual(navigation.highlights(cursorRows: off), [.item(.dimBackground)])
        XCTAssertEqual(navigation.jumps, jumps)

        // Turning the spotlight off brings Clear Area Size back in place of Spotlight Size.
        navigation.cursorRowsChanged(from: allRows, to: dimming)
        XCTAssertEqual(navigation.highlights(cursorRows: dimming), [.item(.clearAreaSize)])
        XCTAssertEqual(navigation.jumps, jumps)
    }

    func testPickingACursorStyleScrollsToTheSizeItReveals() {
        var hidden = allRows
        hidden.style = .outline
        let navigation = SettingsNavigation()
        navigation.search(for: "cursor size")
        navigation.open(.item(.cursorSize), cursorRows: hidden)
        let jumps = navigation.jumps
        navigation.cursorRowsChanged(from: hidden, to: allRows)
        XCTAssertEqual(navigation.jumps, jumps + 1)
        XCTAssertEqual(navigation.scrollTarget(cursorRows: allRows), .item(.cursorSize))
    }

    func testRevealingOneOfAPanesMatchesScrollsToThatOne() {
        var hidden = allRows
        hidden.clickEffect = false
        let navigation = SettingsNavigation()
        navigation.search(for: "radius")
        navigation.open(.pane(.cursor), cursorRows: hidden)
        XCTAssertEqual(navigation.scrollTarget(cursorRows: hidden), .item(.cursorSize))

        navigation.cursorRowsChanged(from: hidden, to: allRows)
        XCTAssertEqual(navigation.scrollTarget(cursorRows: allRows), .item(.clickEffectSize))

        navigation.openMatch(cursorRows: allRows)
        XCTAssertEqual(navigation.scrollTarget(cursorRows: allRows), .item(.cursorSize), "Return starts from the first")
    }

    func testASettingThatNeedsAShortcutOpensTheShortcutsPane() {
        var rows = allRows
        rows.hasDimmingShortcut = false
        let navigation = SettingsNavigation()
        navigation.search(for: "dimming shortcut")
        navigation.open(.item(.dimmingShortcutShowsSpotlight), cursorRows: rows)
        XCTAssertEqual(navigation.selection, .shortcuts)
        XCTAssertEqual(navigation.highlights(cursorRows: rows), [.shortcut(.toggleBackgroundDimming)])

        XCTAssertEqual(navigation.chosenResult(cursorRows: rows), .item(.dimmingShortcutShowsSpotlight))

        // Assigning the shortcut moves the row back to Cursor, one more click away.
        XCTAssertNil(navigation.chosenResult(cursorRows: allRows))
        let jumps = navigation.jumps
        navigation.cursorRowsChanged(from: rows, to: allRows)
        XCTAssertEqual(navigation.jumps, jumps, "The Shortcuts pane stays put")
        navigation.open(.item(.dimmingShortcutShowsSpotlight), cursorRows: allRows)
        XCTAssertEqual(navigation.selection, .cursor)
        XCTAssertEqual(navigation.highlights(cursorRows: allRows), [.item(.dimmingShortcutShowsSpotlight)])

        navigation.open(.pane(.cursor), cursorRows: rows)
        XCTAssertEqual(navigation.selection, .cursor)
        XCTAssertFalse(navigation.highlights(cursorRows: rows).contains { $0.pane != .cursor })
    }

    func testReturnSkipsAPaneWhoseOnlyMatchIsInAnotherPane() {
        var rows = allRows
        rows.hasDimmingShortcut = false
        let navigation = SettingsNavigation()
        navigation.search(for: "dimming shortcut")
        navigation.openMatch(cursorRows: rows)
        XCTAssertEqual(navigation.match, .item(.dimmingShortcutShowsSpotlight))
        XCTAssertEqual(navigation.selection, .shortcuts)
    }

    func testClearingTheSearchKeepsThePaneAndDropsTheTint() {
        let navigation = SettingsNavigation()
        navigation.search(for: "radius")
        navigation.open(.item(.spotlightSize), cursorRows: allRows)
        navigation.search(for: "")
        XCTAssertEqual(navigation.selection, .cursor)
        XCTAssertNil(navigation.match)
        XCTAssertEqual(navigation.highlights(cursorRows: allRows), [])
    }

    func testAResultTypedAwayIsNoLongerChosen() {
        let navigation = SettingsNavigation()
        navigation.search(for: "spotlight")
        navigation.open(.item(.spotlightSize), cursorRows: allRows)
        navigation.search(for: "spotlight size")
        XCTAssertEqual(navigation.match, .item(.spotlightSize))
        navigation.search(for: "dock")
        XCTAssertNil(navigation.match)
    }

    func testArrowKeysStopAtTheEndsOfTheResults() {
        let navigation = SettingsNavigation()
        navigation.search(for: "dock")
        navigation.moveMatch(by: 1)
        XCTAssertEqual(navigation.match, .pane(.general))
        navigation.moveMatch(by: 1)
        navigation.moveMatch(by: 1)
        XCTAssertEqual(navigation.match, .item(.showInDock))
        navigation.moveMatch(by: -1)
        navigation.moveMatch(by: -1)
        XCTAssertEqual(navigation.match, .pane(.general))

        navigation.search(for: "json")
        navigation.moveMatch(by: -1)
        XCTAssertEqual(navigation.match, .item(.saveAnnotationData), "Up starts from the last result")
    }

    func testReturnAndArrowsDoNothingWithoutASearch() {
        let navigation = SettingsNavigation()
        navigation.openMatch()
        navigation.moveMatch(by: 1)
        XCTAssertNil(navigation.match)
        XCTAssertEqual(navigation.selection, .general)
    }

    func testShowingAPaneEndsTheSearch() {
        let navigation = SettingsNavigation()
        navigation.search(for: "dock")
        navigation.openMatch()
        navigation.show(.capture)
        XCTAssertEqual(navigation.searchText, "")
        XCTAssertNil(navigation.match)
        XCTAssertEqual(navigation.selection, .capture)
    }

    // MARK: - VoiceOver

    private let plainRows = CursorRows(
        style: .none, spotlight: false, dimming: false, clickEffect: false, hasDimmingShortcut: false)

    func testTypingAnnouncesTheNumberOfResultsOnceItPauses() {
        let navigation = SettingsNavigation()
        var spoken: [String] = []
        navigation.announce = { spoken.append($0) }
        navigation.resultCountDelay = .milliseconds(20)
        func settle(_ count: Int) {
            let deadline = Date().addingTimeInterval(5)
            while spoken.count < count && Date() < deadline { wait(for: 0.01) }
            wait(for: 0.05)
        }

        for text in ["d", "di", "dim"] { navigation.search(for: text) }
        settle(1)
        let rows = navigation.results.flatMap(\.destinations).count
        XCTAssertEqual(spoken, ["\(rows) results"])

        navigation.search(for: "zzzz")
        settle(2)
        XCTAssertEqual(spoken.last, "No results")

        navigation.search(for: "zzz")
        navigation.search(for: "")
        wait(for: 0.1)
        XCTAssertEqual(spoken.count, 2, "Clearing the search says nothing")
    }

    func testChoosingAResultOrClosingSettingsDropsTheCount() {
        var spoken: [String] = []
        let navigation = SettingsNavigation()
        navigation.announce = { spoken.append($0) }
        navigation.resultCountDelay = .milliseconds(20)
        navigation.search(for: "dim")
        navigation.open(.item(.dimBackground), cursorRows: plainRows)
        wait(for: 0.1)
        XCTAssertEqual(spoken, [], "The sidebar reads a clicked row itself")

        SettingsWindowManager.shared.show()
        let open = SettingsWindowManager.shared.navigation
        open.announce = { spoken.append($0) }
        open.resultCountDelay = .milliseconds(20)
        open.search(for: "dim")
        SettingsWindowManager.shared.settingsWindow?.close()
        wait(for: 0.1)
        XCTAssertEqual(spoken, [])
    }

    func testTheFieldsKeysAnnounceTheChosenResultInsteadOfTheCount() throws {
        let navigation = SettingsNavigation()
        var spoken: [String] = []
        navigation.announce = { spoken.append($0) }
        navigation.resultCountDelay = .milliseconds(20)
        navigation.search(for: "background dim")
        XCTAssertEqual(navigation.results.first?.pane, .cursor)

        navigation.moveMatch(by: 1, cursorRows: plainRows)
        XCTAssertEqual(spoken, ["Cursor"])
        navigation.moveMatch(by: 1, cursorRows: plainRows)
        XCTAssertEqual(spoken.last, "Dim Background, Cursor Highlight")
        navigation.openMatch(cursorRows: plainRows)
        XCTAssertEqual(spoken.count, 3, "Return says it again")
        XCTAssertEqual(spoken.last, "Dim Background, Cursor Highlight")

        navigation.search(for: "clear area size")
        navigation.moveMatch(by: -1, cursorRows: plainRows)
        XCTAssertEqual(spoken.last, "Clear Area Size, Turn on Dim Background first")
        navigation.moveMatch(by: 1, cursorRows: plainRows)
        XCTAssertEqual(spoken.count, 4, "Nothing is past the last result")
        wait(for: 0.1)
        XCTAssertEqual(spoken.count, 4)
    }

    // MARK: - Search field

    func testEscapeClearsTheFieldAndOtherKeysDriveTheResults() {
        let coordinator = SettingsSearchField.Coordinator()
        let field = NSSearchField()
        var text: String?
        var commands: [SettingsSearchField.Command] = []
        coordinator.onChange = { text = $0 }
        coordinator.onCommand = { commands.append($0) }

        let editor = NSTextView()
        func press(_ selector: Selector) -> Bool {
            coordinator.control(field, textView: editor, doCommandBy: selector)
        }
        XCTAssertFalse(press(#selector(NSResponder.cancelOperation(_:))), "An empty field leaves Escape alone")
        field.stringValue = "dim"
        XCTAssertTrue(press(#selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(field.stringValue, "")
        XCTAssertEqual(text, "")

        XCTAssertTrue(press(#selector(NSResponder.insertNewline(_:))))
        XCTAssertTrue(press(#selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(press(#selector(NSResponder.moveUp(_:))))
        XCTAssertEqual(commands, [.open, .next, .previous])
    }

    func testCommandFFocusesTheLabeledSearchField() throws {
        SettingsWindowManager.shared.show()
        let window = try XCTUnwrap(SettingsWindowManager.shared.settingsWindow)
        defer { window.close() }
        var deadline = Date().addingTimeInterval(5)
        while Self.searchField(in: window.contentView) == nil && Date() < deadline { wait(for: 0.05) }
        wait(for: 0.1)

        let field = try XCTUnwrap(Self.searchField(in: window.contentView))
        XCTAssertEqual(field.accessibilityLabel(), "Search settings")
        XCTAssertNil(field.currentEditor(), "Opening Settings must not take the keyboard")

        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: .command,
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                characters: "f",
                charactersIgnoringModifiers: "f",
                isARepeat: false,
                keyCode: 3))
        XCTAssertTrue(window.performKeyEquivalent(with: event))
        deadline = Date().addingTimeInterval(5)
        while field.currentEditor() == nil && Date() < deadline { wait(for: 0.05) }
        XCTAssertNotNil(field.currentEditor())
    }

    private static func searchField(in view: NSView?) -> NSSearchField? {
        guard let view else { return nil }
        if let field = view as? NSSearchField, field.accessibilityIdentifier() == "settings.search" { return field }
        return view.subviews.lazy.compactMap { searchField(in: $0) }.first
    }
}
