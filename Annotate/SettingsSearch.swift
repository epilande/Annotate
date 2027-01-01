import AppKit
import SwiftUI

/// A place in Settings the search can go to.
enum SettingsDestination: Hashable, Sendable {
    case pane(SettingsPane)
    case section(SettingsSection)
    case item(SettingsItem)
    case shortcut(ShortcutKey)
    /// A fixed shortcut, by its keys.
    case builtInShortcut(String)

    var pane: SettingsPane {
        switch self {
        case .pane(let pane): pane
        case .section(let section): section.pane
        case .item(let item): item.pane
        case .shortcut, .builtInShortcut: .shortcuts
        }
    }
}

/// Filters Settings by what the user typed. Every word has to match, in any order, ignoring
/// case and accents.
@MainActor
enum SettingsSearch {
    struct Match: Equatable, Sendable {
        let destination: SettingsDestination
        let title: String
        /// The title of the section a setting is in. Nil for a section itself.
        let context: String?

        /// The line under the title: what to change first when the setting isn't showing, or else
        /// its section.
        func caption(cursorRows: CursorRows) -> String? {
            cursorRows.hidden(destination)?.hint ?? context
        }
    }

    struct Result: Equatable, Sendable {
        let pane: SettingsPane
        /// The pane's matching sections and settings, in the order the pane shows them.
        let matches: [Match]

        var destinations: [SettingsDestination] { [.pane(pane)] + matches.map(\.destination) }
    }

    /// What a blank query gives.
    nonisolated static let everyPane = SettingsPane.allCases.map { Result(pane: $0, matches: []) }

    /// The panes that match `query`. A blank query gives every pane, with no matches in them.
    static func results(for query: String) -> [Result] {
        guard !isBlank(query) else { return everyPane }
        let words = tokens(query)
        guard !words.isEmpty else { return [] }
        return index.compactMap { result(in: $0, for: words) }
    }

    static func isBlank(_ query: String) -> Bool { query.allSatisfy(\.isWhitespace) }

    private static func result(in pane: IndexedPane, for words: [String]) -> Result? {
        var matches: [Match] = []
        for group in pane.groups {
            let rows = group.rows.filter { Self.matches(words, own: $0.terms, inherited: pane.terms + group.names) }
            // Fade Mode is both a section and the setting in it. Listing it once is enough.
            if let section = group.section,
                Self.matches(words, own: group.names, inherited: pane.terms),
                !rows.contains(where: { $0.match.title == section.title }) {
                matches.append(section)
            }
            matches += rows.map(\.match)
        }

        // A section's subtitle sums up its rows, so it counts only when nothing closer matches.
        if matches.isEmpty && !Self.matches(words, own: pane.terms, inherited: []) {
            matches = pane.groups
                .filter { Self.matches(words, own: $0.names + $0.subtitle, inherited: pane.terms) }
                .compactMap(\.section)
            if matches.isEmpty { return nil }
        }
        return Result(pane: pane.pane, matches: matches)
    }

    // MARK: - Index

    private struct IndexedPane {
        let pane: SettingsPane
        let terms: [String]
        let groups: [IndexedGroup]
    }

    /// A section and its rows, or the rows of a pane that are in no section.
    private struct IndexedGroup {
        let section: Match?
        var names: [String] = []
        var subtitle: [String] = []
        let rows: [IndexedRow]
    }

    private struct IndexedRow {
        let match: Match
        let terms: [String]
    }

    /// The catalog split into words once, since none of it changes while the app runs.
    private static let index: [IndexedPane] = SettingsPane.allCases.map { pane in
        let groups = SettingsSection.allCases.filter { $0.pane == pane }.map { section in
            IndexedGroup(
                section: Match(destination: .section(section), title: section.title, context: nil),
                names: tokens([section.title] + section.keywords),
                subtitle: tokens(section.subtitle),
                rows: rows(in: section))
        }
        let untitled = IndexedGroup(section: nil, rows: rows(in: nil).filter { $0.match.destination.pane == pane })
        return IndexedPane(
            pane: pane,
            terms: tokens([pane.title, pane.subtitle] + pane.keywords),
            groups: groups + [untitled])
    }

    /// Every row a pane can show, for the tests.
    static var allRows: [Match] {
        index.flatMap(\.groups).flatMap(\.rows).map(\.match)
    }

    private static func rows(in section: SettingsSection?) -> [IndexedRow] {
        func row(_ destination: SettingsDestination, _ title: String, _ terms: [String]) -> IndexedRow {
            IndexedRow(
                match: Match(destination: destination, title: title, context: section?.title),
                terms: tokens([title] + terms))
        }
        var rows = SettingsItem.allCases.filter { $0.section == section }
            .map { row(.item($0), $0.title, [$0.detail ?? ""] + $0.keywords) }
        guard let section else { return rows }
        let shortcuts = ShortcutKey.allCases.filter { $0.settingsSection == section }
            .map { row(.shortcut($0), $0.displayName, [$0.settingsDetail] + $0.settingsKeywords) }
        // The Colors row is under Color Picker, the first shortcut in Utilities.
        rows.insert(contentsOf: shortcuts.prefix(1), at: 0)
        rows += shortcuts.dropFirst()
        if section == .builtInShortcuts {
            rows += ShortcutsSettingsView.builtInShortcuts.map {
                row(.builtInShortcut($0.id), $0.label, [$0.keys, $0.description])
            }
        }
        return rows
    }

    // MARK: - Matching

    /// True when every word starts a word in `own` or `inherited`, and at least one is in `own`.
    /// The names around a setting help find it ("cursor size"), but alone they would list every
    /// setting in the pane.
    private static func matches(_ words: [String], own: [String], inherited: [String]) -> Bool {
        var matchesOwn = false
        for word in words {
            if own.contains(where: { starts($0, with: word) }) {
                matchesOwn = true
            } else if !inherited.contains(where: { starts($0, with: word) }) {
                return false
            }
        }
        return matchesOwn
    }

    /// Matches the start of a word, so "pen" finds Pen and not "open". A plural finds its
    /// singular.
    private static func starts(_ term: String, with word: String) -> Bool {
        term.hasPrefix(word) || (word.count > 3 && word.hasSuffix("s") && term.hasPrefix(word.dropLast()))
    }

    private static func tokens(_ texts: [String]) -> [String] { texts.flatMap(tokens) }

    /// Splits on spaces and punctuation. Symbols stay, so "⌘Z" is a word.
    private static func tokens(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { $0.isWhitespace || $0.isPunctuation }
            .map(String.init)
    }
}

// MARK: - Rows in the panes

private struct SettingsHighlightsKey: EnvironmentKey {
    static let defaultValue: Set<SettingsDestination> = []
}

extension EnvironmentValues {
    /// The rows and section headers the chosen search result points at.
    var settingsHighlights: Set<SettingsDestination> {
        get { self[SettingsHighlightsKey.self] }
        set { self[SettingsHighlightsKey.self] = newValue }
    }
}

/// Lets a search result scroll to this row, and tints it while that result is chosen.
private struct SettingsTarget: ViewModifier {
    let destination: SettingsDestination
    @Environment(\.settingsHighlights) private var highlights

    func body(content: Content) -> some View {
        content
            .background {
                if highlights.contains(destination) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.22))
                        .padding(.horizontal, -7)
                        .padding(.vertical, -5)
                        // VoiceOver finds the row by this, since it can't see the tint.
                        .accessibilityElement()
                        .accessibilityLabel("Search match")
                        .accessibilityAddTraits(.isStaticText)
                }
            }
            .id(destination)
    }
}

extension View {
    func settingsTarget(_ destination: SettingsDestination) -> some View {
        modifier(SettingsTarget(destination: destination))
    }

    /// Marks the row that shows `item`.
    func settingsRow(_ item: SettingsItem) -> some View {
        settingsTarget(.item(item))
    }
}

/// A setting's title and secondary line, for a control's label.
struct SettingsLabel: View {
    let item: SettingsItem

    init(_ item: SettingsItem) {
        self.item = item
    }

    var body: some View {
        Text(item.title)
        if let detail = item.detail {
            Text(detail)
        }
    }
}

// MARK: - Search field

/// The sidebar's search field. Wraps `NSSearchField` for its clear button and its role in
/// VoiceOver, and because SwiftUI can't focus a search field before macOS 15.
struct SettingsSearchField: NSViewRepresentable {
    enum Command {
        case open, next, previous
    }

    let text: String
    /// Takes the keyboard each time this changes.
    let focusRequests: Int
    let onChange: (String) -> Void
    let onCommand: (Command) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSearchField {
        let field = Field()
        field.placeholderString = "Search"
        field.controlSize = .large
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searched(_:))
        field.setAccessibilityLabel("Search settings")
        field.setAccessibilityIdentifier("settings.search")
        context.coordinator.focusRequests = focusRequests
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.onCommand = onCommand
        if field.stringValue != text {
            field.stringValue = text
        }
        if context.coordinator.focusRequests != focusRequests {
            context.coordinator.focusRequests = focusRequests
            // The sidebar may only now be coming back, so the field can still be outside the window.
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
    }

    /// Opening Settings gives the keyboard to its first key view, which would be this field. It
    /// stays out of that loop until the window is up, so the sidebar keeps the arrow keys.
    private final class Field: NSSearchField {
        private var joinsKeyLoop = false

        override var canBecomeKeyView: Bool { joinsKeyLoop && super.canBecomeKeyView }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.joinsKeyLoop = true }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var focusRequests = 0
        var onChange: ((String) -> Void)?
        var onCommand: ((Command) -> Void)?

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            onChange?(field.stringValue)
        }

        /// The clear button sends only the action.
        @objc func searched(_ field: NSSearchField) {
            onChange?(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)):
                guard !control.stringValue.isEmpty else { return false }
                control.stringValue = ""
                onChange?("")
            case #selector(NSResponder.insertNewline(_:)): onCommand?(.open)
            case #selector(NSResponder.moveDown(_:)): onCommand?(.next)
            case #selector(NSResponder.moveUp(_:)): onCommand?(.previous)
            default: return false
            }
            return true
        }
    }
}
