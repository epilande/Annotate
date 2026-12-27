import Cocoa

/// An action other apps can trigger, from Shortcuts actions or `annotate://` links (except
/// the ones `runsFromLinks` leaves out). Each command runs the same `AppDelegate` code the menu
/// and shortcuts do, then shows the on-screen HUD on any open overlay.
enum AnnotateCommand: Hashable, Sendable {
    case toggle
    case show
    case hide
    /// Selects the tool and opens the overlay.
    case tool(ToolType)
    /// Sets the annotation color without opening the overlay.
    case color(PaletteSlot)
    case clear
    /// Shows or hides the overlay toolbar without opening the overlay.
    case toolbar(CommandSwitch)
    case fade(CommandSwitch)
    case board(CommandSwitch)
    /// Takes an image of the display, or of an area the user drags out, with its annotations,
    /// and saves it, copies it, or both, as After Capture says. Never runs from a link. The
    /// Shortcuts actions don't go through `run`, which returns before the capture finishes:
    /// they await `AppDelegate.captureForShortcuts` for the image.
    case capture(CaptureScope)

    /// Whether running a command changed anything.
    enum Outcome: Equatable, Sendable {
        case ran
        /// The app was already in the requested state, or there was nothing to act on.
        case noOp
    }

    /// Whether an `annotate://` link may run the command. Any web page or app can open a link,
    /// so links never run a capture, which reads the screen and writes the clipboard. Shortcuts,
    /// the menu, and the keyboard still capture.
    var runsFromLinks: Bool {
        if case .capture = self { return false }
        return true
    }

    // MARK: - Path form

    /// The command's stable string form, `/<command>[/<value>]`, such as `/show`, `/tool/arrow`,
    /// or `/toolbar/off`. Values are the raw values of `ToolType`, `CommandSwitch`, and
    /// `CaptureScope`. A color is its palette slot, such as `/color/4`.
    var path: String {
        switch self {
        case .toggle: return "/toggle"
        case .show: return "/show"
        case .hide: return "/hide"
        case .tool(let tool): return "/tool/\(tool.rawValue)"
        case .color(let slot): return "/color/\(slot.rawValue)"
        case .clear: return "/clear"
        case .toolbar(let target): return "/toolbar/\(target.rawValue)"
        case .fade(let target): return "/fade/\(target.rawValue)"
        case .board(let target): return "/board/\(target.rawValue)"
        case .capture(let scope): return "/capture/\(scope.rawValue)"
        }
    }

    /// Extra tool names `init?(path:)` accepts, keyed in lowercase. The Oval tools are
    /// `circle` and `filledCircle` in settings and in `path`, but users see "Oval", so links
    /// take both names. `path` always writes the raw value.
    private static let toolLinkAliases: [String: ToolType] = [
        "oval": .circle,
        "filledoval": .filledCircle,
    ]

    /// Parses `path`'s form. The leading slash is optional, a trailing slash is ignored, and
    /// matching ignores case. Returns nil for an unknown command, a missing or unknown value,
    /// a value on a command that takes none, or extra components. Tool values also take the
    /// names in `toolLinkAliases`.
    init?(path: String) {
        var trimmed = Substring(path.lowercased())
        if trimmed.hasPrefix("/") { trimmed = trimmed.dropFirst() }
        if trimmed.hasSuffix("/") { trimmed = trimmed.dropLast() }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let name = components.first, components.count <= 2 else { return nil }
        let value = components.count == 2 ? components[1] : nil

        switch (name, value) {
        case ("toggle", nil): self = .toggle
        case ("show", nil): self = .show
        case ("hide", nil): self = .hide
        case ("clear", nil): self = .clear
        case ("tool", let value?):
            if let tool = Self.toolLinkAliases[value] {
                self = .tool(tool)
                return
            }
            // The path is lowercased, and some tool names, like filledRectangle, are not.
            guard let tool = ToolType.allCases.first(where: { $0.rawValue.lowercased() == value }) else { return nil }
            self = .tool(tool)
        case ("color", let value?):
            // `Int` also takes "+1" and "01", which aren't how a slot is written.
            guard let number = Int(value), String(number) == value, let slot = PaletteSlot(rawValue: number) else {
                return nil
            }
            self = .color(slot)
        case ("toolbar", let value?):
            guard let target = CommandSwitch(rawValue: value) else { return nil }
            self = .toolbar(target)
        case ("fade", let value?):
            guard let target = CommandSwitch(rawValue: value) else { return nil }
            self = .fade(target)
        case ("board", let value?):
            guard let target = CommandSwitch(rawValue: value) else { return nil }
            self = .board(target)
        case ("capture", let value?):
            guard let scope = CaptureScope(rawValue: value) else { return nil }
            self = .capture(scope)
        default:
            return nil
        }
    }

    // MARK: - Running

    @MainActor
    @discardableResult
    func run(on appDelegate: AppDelegate) -> Outcome {
        switch self {
        case .toggle, .show, .hide:
            let before = OverlayState(appDelegate)
            switch self {
            case .toggle: appDelegate.toggleOverlay()
            case .show: appDelegate.showInteractiveOverlay()
            default: appDelegate.hideAllOverlays()
            }
            return OverlayState(appDelegate) == before ? .noOp : .ran
        case .tool(let tool):
            let before = OverlayState(appDelegate)
            let toolAlreadySet = appDelegate.overlayWindows.values.allSatisfy {
                $0.overlayView.currentTool == tool
            }
            // Shows the tool HUD itself. Also opens the overlay under the pointer, which may be
            // hidden while another display's overlay is open.
            appDelegate.switchTool(to: tool)
            return toolAlreadySet && OverlayState(appDelegate) == before ? .noOp : .ran
        case .color(let slot):
            let alreadySet = appDelegate.palette.selectedSlot == slot
            appDelegate.palette.select(slot)
            for window in appDelegate.overlayWindows.values where window.isVisible {
                window.showColorFeedback(slot)
            }
            return alreadySet ? .noOp : .ran
        case .clear:
            guard appDelegate.clearVisibleOverlays() else { return .noOp }
            appDelegate.showToggleFeedback("Cleared", icon: "🗑️")
            return .ran
        // A switch already in the requested state still shows its HUD, which reports the state.
        case .toolbar(let target):
            let current = appDelegate.toolbarVisible
            let visible = target.resolve(current: current)
            appDelegate.setToolbarVisible(visible)
            appDelegate.showToggleFeedback(visible ? "Toolbar On" : "Toolbar Off", icon: "🧰")
            return visible == current ? .noOp : .ran
        case .fade(let target):
            let current = appDelegate.fadeModeEnabled
            let enabled = target.resolve(current: current)
            // Shows the fade HUD itself.
            appDelegate.setFadeMode(enabled)
            return enabled == current ? .noOp : .ran
        case .board(let target):
            let board = BoardManager.shared
            let current = board.isEnabled
            let enabled = target.resolve(current: current)
            appDelegate.setBoardEnabled(enabled)
            appDelegate.showToggleFeedback(
                "\(board.displayName) \(enabled ? "On" : "Off")",
                icon: board.currentBoardType == .blackboard ? "⬛" : "⬜")
            return enabled == current ? .noOp : .ran
        case .capture(let scope):
            // The capture finishes later and reports itself on the overlay. Capture Area
            // first waits for the user to drag out the area.
            appDelegate.capture(scope)
            return .ran
        }
    }

    /// What show, hide, toggle, and tool can change: the mode and which overlays are on screen.
    @MainActor
    private struct OverlayState: Equatable {
        let alwaysOn: Bool
        let visible: Set<ObjectIdentifier>

        init(_ appDelegate: AppDelegate) {
            alwaysOn = appDelegate.alwaysOnMode
            visible = Set(appDelegate.overlayWindows.values.filter(\.isVisible).map(ObjectIdentifier.init))
        }
    }
}

/// The target state for an on/off setting. The raw value names the state in Shortcuts
/// actions and command paths, so renaming a case breaks saved shortcuts and links.
///
/// Top level rather than nested in `AnnotateCommand`: Xcode 26's App Intents metadata
/// extraction can't read the static display representations of a nested `AppEnum`.
enum CommandSwitch: String, CaseIterable, Sendable {
    case on, off, toggle

    func resolve(current: Bool) -> Bool {
        switch self {
        case .on: return true
        case .off: return false
        case .toggle: return !current
        }
    }
}
