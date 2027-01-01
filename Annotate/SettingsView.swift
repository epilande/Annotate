import SwiftUI

/// The six settings panes shown in the sidebar.
///
/// Drives the sidebar list, the colored icon tiles, and each pane's header.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General"
    case tools = "Tools"
    case board = "Board"
    case cursor = "Cursor"
    case capture = "Capture"
    case shortcuts = "Shortcuts"

    var id: String { rawValue }

    /// Pane name shown in the sidebar, window title, and pane header.
    var title: String { rawValue }

    /// SF Symbol shown in the sidebar icon tile.
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .tools: "pencil.and.outline"
        case .board: "rectangle.on.rectangle"
        case .cursor: "cursorarrow.rays"
        case .capture: "camera.viewfinder"
        case .shortcuts: "keyboard"
        }
    }

    /// System color for the sidebar icon tile.
    var color: Color {
        switch self {
        case .general: .gray
        case .tools: .orange
        case .board: .indigo
        case .cursor: .purple
        case .capture: .teal
        case .shortcuts: .blue
        }
    }

    /// Secondary line under the pane title in `PaneHeaderSection`.
    var subtitle: String {
        switch self {
        case .general: "Activation shortcuts and application behavior"
        case .tools: "Color palette and defaults for annotation tools"
        case .board: "Board background appearance and visibility"
        case .cursor: "Cursor style, spotlight, dimming, and click effects"
        case .capture: "Where screenshots go and Screen Recording access"
        case .shortcuts: "Keyboard shortcuts for tools and utilities"
        }
    }
}

extension SettingsPane {
    /// Other words the sidebar search finds the pane by.
    var keywords: [String] {
        switch self {
        case .general: ["preferences"]
        case .tools: []
        case .board: ["whiteboard", "blackboard"]
        case .cursor: ["pointer", "mouse"]
        case .capture: ["screenshot"]
        case .shortcuts: ["hotkey", "keybinding"]
        }
    }
}

/// Bold title and secondary subtitle shown at the top of each settings pane. It's the header of
/// an empty section, so it scrolls with the pane without the filled card a row gets.
struct PaneHeaderSection: View {
    let pane: SettingsPane

    var body: some View {
        Section {
        } header: {
            VStack(alignment: .leading, spacing: 3) {
                Text(pane.title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.primary)
                Text(pane.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 22)
        }
    }
}

/// Which pane the settings window shows. `SettingsWindowManager` owns one, so the app can
/// open the window to a pane. Used on the main thread only; not actor-isolated so views can
/// make one as a default argument.
@Observable
final class SettingsNavigation {
    var selection: SettingsPane? = .general
    /// Set when a capture found Screen Recording off. The Capture pane asks for access as it
    /// shows, then clears it.
    var requestsScreenRecording = false

    private(set) var searchText = ""
    /// What `searchText` matches.
    private(set) var results = SettingsSearch.everyPane
    /// The search result the user chose, whose rows are tinted.
    private(set) var match: SettingsDestination?
    /// The searched row that turning a setting on last brought back, until a result is chosen again.
    private var revealed: SettingsDestination?
    /// Counts the times to scroll to `scrollTarget`, so choosing a result again scrolls back to it.
    private(set) var jumps = 0

    /// Speaks to VoiceOver, which stays on the search field while the results change below it.
    /// Tests replace it.
    @ObservationIgnored var announce: @MainActor (String) -> Void = {
        AppDelegate.shared?.announceForAccessibility($0)
    }
    /// How long typing has to pause before the number of results is announced. Tests shorten it.
    @ObservationIgnored var resultCountDelay: Duration = .milliseconds(700)
    @ObservationIgnored private var resultCountAnnouncement: Task<Void, Never>?

    /// Shows `pane` and ends any search, which could leave it out of the sidebar.
    @MainActor
    func show(_ pane: SettingsPane) {
        search(for: "")
        selection = pane
    }

    /// Filters the sidebar. The open pane stays until the user picks a result.
    @MainActor
    func search(for text: String) {
        // The field reports each keystroke twice: as an edit and as its action.
        guard text != searchText else { return }
        searchText = text
        results = SettingsSearch.results(for: text)
        if let match, SettingsSearch.isBlank(text) || !destinations.contains(match) {
            self.match = nil
        }
        announceResultCount()
    }

    /// Announces how many rows the sidebar lists, once typing pauses. A cleared search says nothing.
    @MainActor
    private func announceResultCount() {
        resultCountAnnouncement?.cancel()
        guard !SettingsSearch.isBlank(searchText) else { return }
        resultCountAnnouncement = Task { @MainActor [weak self, resultCountDelay] in
            try? await Task.sleep(for: resultCountDelay)
            guard !Task.isCancelled, let self else { return }
            switch destinations.count {
            case 0: announce("No results")
            case 1: announce("1 result")
            case let count: announce("\(count) results")
            }
        }
    }

    /// Announces the result the search field's keys just chose, in the words of its sidebar row.
    @MainActor
    private func announceMatch(cursorRows: CursorRows) {
        guard let match else { return }
        if case .pane(let pane) = match {
            announce(pane.title)
        } else if let row = results.flatMap(\.matches).first(where: { $0.destination == match }) {
            announce([row.title, row.caption(cursorRows: cursorRows)].compactMap(\.self).joined(separator: ", "))
        }
    }

    /// Goes to a search result, or to the row that brings a hidden one back. That row can be in
    /// another pane: Dimming Shortcut Shows Spotlight needs a shortcut from the Shortcuts pane.
    @MainActor
    func open(_ destination: SettingsDestination, cursorRows: CursorRows? = nil) {
        // Clicking a result right after typing must not be talked over.
        resultCountAnnouncement?.cancel()
        let cursorRows = cursorRows ?? .current
        selection = (cursorRows.hidden(destination)?.substitute ?? destination).pane
        match = destination
        revealed = nil
        jumps += 1
    }

    /// Scrolls to a searched row when turning a setting on brings it back, as Dim Background does
    /// for Clear Area Size. Turning one off never scrolls, so the control just clicked stays put.
    @MainActor
    func cursorRowsChanged(from old: CursorRows, to new: CursorRows) {
        guard new.turnsOnSetting(since: old),
            let row = targets.first(where: {
                $0.pane == selection && old.hidden($0) != nil && new.hidden($0) == nil
            })
        else { return }
        revealed = row
        jumps += 1
    }

    /// Return in the search field: the chosen result again, or the first one. That is a pane,
    /// unless everything it matched is brought back from another pane.
    @MainActor
    func openMatch(cursorRows: CursorRows? = nil) {
        guard !SettingsSearch.isBlank(searchText), let destination = match ?? destinations.first else { return }
        let cursorRows = cursorRows ?? .current
        open(destination, cursorRows: cursorRows)
        if case .pane = destination, let row = results.first(where: { $0.pane == destination.pane })?.matches.first,
            highlights(cursorRows: cursorRows).isEmpty {
            open(row.destination, cursorRows: cursorRows)
        }
        announceMatch(cursorRows: cursorRows)
    }

    /// The arrow keys in the search field. Stops at either end of the results.
    @MainActor
    func moveMatch(by offset: Int, cursorRows: CursorRows? = nil) {
        guard !SettingsSearch.isBlank(searchText) else { return }
        let destinations = destinations
        let next: SettingsDestination?
        if let match, let index = destinations.firstIndex(of: match) {
            next = destinations.indices.contains(index + offset) ? destinations[index + offset] : nil
        } else {
            next = offset > 0 ? destinations.first : destinations.last
        }
        guard let next else { return }
        let cursorRows = cursorRows ?? .current
        open(next, cursorRows: cursorRows)
        announceMatch(cursorRows: cursorRows)
    }

    /// The result the sidebar shows as chosen. Nil once its row has moved to a pane that isn't
    /// open, as when the shortcut it needed gets assigned, so clicking it again goes there.
    @MainActor
    func chosenResult(cursorRows: CursorRows) -> SettingsDestination? {
        match.flatMap { (cursorRows.hidden($0)?.substitute ?? $0).pane == selection ? $0 : nil }
    }

    /// The rows to tint. Choosing a pane tints everything that matched in it, and a row that
    /// isn't showing passes its tint to the row that brings it back. Only rows in the open pane
    /// count.
    @MainActor
    func highlights(cursorRows: CursorRows) -> [SettingsDestination] {
        targets
            .map { cursorRows.hidden($0)?.substitute ?? $0 }
            .filter { $0.pane == selection }
    }

    /// The rows the chosen result stands for, showing or not: itself, or a pane's matches.
    private var targets: [SettingsDestination] {
        guard let match else { return [] }
        guard case .pane(let pane) = match else { return [match] }
        return results.first { $0.pane == pane }?.matches.map(\.destination) ?? []
    }

    /// The tinted row to scroll to: the one just brought back, or else the first.
    @MainActor
    func scrollTarget(cursorRows: CursorRows) -> SettingsDestination? {
        let highlights = highlights(cursorRows: cursorRows)
        return highlights.first { $0 == revealed } ?? highlights.first
    }

    private var destinations: [SettingsDestination] { results.flatMap(\.destinations) }
}

/// Debug builds name their branch, commit, and build date at the bottom of the sidebar, where
/// the lines can wrap without pushing the header under the traffic lights (#130). Release
/// builds have no identity and leave the sidebar as it was.
private struct BuildIdentityFooter: ViewModifier {
    let identity: BuildIdentity?

    func body(content: Content) -> some View {
        if let identity {
            content.safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(identity.lines, id: \.self) { Text($0) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }
        } else {
            content
        }
    }
}

/// Main settings window: a `NavigationSplitView` sidebar of the six panes
/// with a grouped `Form` detail, mirroring the System Settings layout.
struct SettingsView: View {
    @Bindable var navigation: SettingsNavigation
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var searchFocusRequests = 0
    @State private var cursorRows = CursorRows.current
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
    }

    init(navigation: SettingsNavigation = SettingsNavigation()) {
        self.navigation = navigation
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SettingsSidebarList(navigation: navigation, cursorRows: cursorRows)
                .settingsScrollEdgeEffect()
                .navigationSplitViewColumnWidth(min: 220, ideal: 240)
                .modifier(BuildIdentityFooter(identity: BuildIdentity.current))
                .safeAreaInset(edge: .top) {
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Image(nsImage: NSApp.applicationIconImage)
                                .resizable()
                                .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Annotate")
                                    .font(.headline)
                                Text("Version \(appVersion)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        // Lines the icon up with the sidebar's icon tiles.
                        .padding(.horizontal, 4)
                        SettingsSearchField(
                            text: navigation.searchText,
                            focusRequests: searchFocusRequests,
                            onChange: { navigation.search(for: $0) },
                            onCommand: { command in
                                switch command {
                                case .open: navigation.openMatch()
                                case .next: navigation.moveMatch(by: 1)
                                case .previous: navigation.moveMatch(by: -1)
                                }
                            }
                        )
                    }
                    // The width of the sidebar's selected row, so the search field matches it.
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                }
        } detail: {
            ScrollViewReader { proxy in
                detail
                    .task(id: navigation.jumps) { await scrollToMatch(proxy) }
            }
            .environment(\.settingsHighlights, Set(navigation.highlights(cursorRows: cursorRows)))
            .frame(minWidth: 480)
            // The window's transparent unified toolbar reserves a tall top
            // safe area that the detail column leaves empty. Collapse it so
            // each pane's header starts near the top of the window, except
            // when the sidebar is hidden and the detail column would slide
            // under the traffic lights and sidebar toggle.
            .ignoresSafeArea(.container, edges: columnVisibility == .detailOnly ? [] : .top)
        }
        .frame(minWidth: 780, minHeight: 580)
        .background { findShortcut }
        .onReceive(NotificationCenter.default.publisher(for: .cursorHighlightStateChanged)) { _ in
            updateCursorRows()
        }
        .onReceive(NotificationCenter.default.publisher(for: .shortcutsDidChange)) { _ in
            updateCursorRows()
        }
    }

    @ViewBuilder private var detail: some View {
        switch navigation.selection ?? .general {
        case .general: GeneralSettingsView()
        case .tools: ToolsSettingsView { navigation.show(.capture) }
        case .board: BoardSettingsView()
        case .cursor: CursorSettingsView()
        case .capture: CaptureSettingsView(navigation: navigation)
        case .shortcuts: ShortcutsSettingsView()
        }
    }

    /// Command+F. The field is in the sidebar, so a hidden sidebar comes back first.
    private var findShortcut: some View {
        Button("Search Settings") {
            columnVisibility = .all
            searchFocusRequests += 1
        }
        .keyboardShortcut("f")
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func updateCursorRows() {
        let rows = CursorRows.current
        navigation.cursorRowsChanged(from: cursorRows, to: rows)
        cursorRows = rows
    }

    private func scrollToMatch(_ proxy: ScrollViewProxy) async {
        guard navigation.match != nil else { return }
        // A pane or a row that is only now showing can't be scrolled to until it lays out.
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled, let target = navigation.scrollTarget(cursorRows: cursorRows) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            proxy.scrollTo(target, anchor: .center)
        }
    }
}

/// The sidebar's panes, or while searching, each matching pane with its matches under it.
private struct SettingsSidebarList: View {
    let navigation: SettingsNavigation
    let cursorRows: CursorRows

    private var isSearching: Bool { !SettingsSearch.isBlank(navigation.searchText) }

    /// The pane, or while searching, the chosen result. A filtered-out row clears the list's
    /// selection, which must not change the open pane.
    private var selection: Binding<SettingsDestination?> {
        Binding {
            isSearching ? navigation.chosenResult(cursorRows: cursorRows) : .pane(navigation.selection ?? .general)
        } set: { destination in
            guard let destination else { return }
            if isSearching {
                navigation.open(destination)
            } else {
                navigation.selection = destination.pane
            }
        }
    }

    var body: some View {
        List(selection: selection) {
            ForEach(navigation.results, id: \.pane) { result in
                Label {
                    Text(result.pane.title)
                } icon: {
                    IconTile(symbol: result.pane.symbol, color: result.pane.color)
                }
                .tag(SettingsDestination.pane(result.pane))

                ForEach(result.matches, id: \.destination) { match in
                    SettingsMatchRow(title: match.title, caption: match.caption(cursorRows: cursorRows))
                        .tag(match.destination)
                }
            }
        }
        .overlay {
            if navigation.results.isEmpty {
                ContentUnavailableView.search(text: navigation.searchText)
            }
        }
        .onExitCommand { navigation.search(for: "") }
    }
}

/// One matching section or setting, lined up with the pane's title above it.
private struct SettingsMatchRow: View {
    let title: String
    let caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .lineLimit(2)
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 30)
        .accessibilityElement(children: .combine)
    }
}
