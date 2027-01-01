import SwiftUI

// Every section and setting the Settings panes show. The views take their titles from here and
// the sidebar search reads the same cases, so a setting can't be shown under a name the search
// doesn't know. Keywords are other words people use for a setting; its title and description
// are searched already.

/// A titled group of settings in one pane, in the order the panes show them.
enum SettingsSection: CaseIterable {
    case keyboardShortcuts, application, fadeMode
    case colorPalette, textTool, counterTool, redactTool
    case board
    case activeCursor, cursorHighlight, hideEffectsIn
    case capture, notifications, screenRecording
    case drawingTools, shapes, advancedTools, utilities, builtInShortcuts

    private struct Info {
        let pane: SettingsPane
        let icon: String
        let color: Color
        let title: String
        let subtitle: String
        var keywords: [String] = []
    }

    var pane: SettingsPane { info.pane }
    var icon: String { info.icon }
    var color: Color { info.color }
    var title: String { info.title }
    var subtitle: String { info.subtitle }
    var keywords: [String] { info.keywords }

    private var info: Info {
        switch self {
        case .keyboardShortcuts:
            Info(
                pane: .general,
                icon: "keyboard",
                color: .gray,
                title: "Keyboard Shortcuts",
                subtitle: "Set keyboard shortcuts to activate Annotate and jump to specific modes",
                keywords: ["hotkey", "keybinding"])
        case .application:
            Info(
                pane: .general,
                icon: "macwindow",
                color: .blue,
                title: "Application",
                subtitle: "Configure app launch and display options")
        case .fadeMode:
            Info(
                pane: .general,
                icon: "timer",
                color: .purple,
                title: "Fade Mode",
                subtitle: "Whether annotations fade out, and how long they stay at full opacity first")
        case .colorPalette:
            Info(
                pane: .tools,
                icon: "paintpalette",
                color: .pink,
                title: "Color Palette",
                subtitle: "Click a color to edit it. The toolbar, color picker, and shortcuts follow.",
                keywords: ["colour", "swatch"] + PaletteSlot.allCases.map(\.factoryName))
        case .textTool:
            Info(
                pane: .tools,
                icon: "textformat.size",
                color: .orange,
                title: "Text Tool",
                subtitle: "Adjust the default font size for text annotations")
        case .counterTool:
            Info(
                pane: .tools,
                icon: "number.circle",
                color: .green,
                title: "Counter Tool",
                subtitle: "Adjust the default size and style for counter annotations")
        case .redactTool:
            Info(
                pane: .tools,
                icon: "eye.slash",
                color: .gray,
                title: "Redact Tool",
                subtitle: "Choose how redaction rectangles hide what is under them")
        case .board:
            Info(
                pane: .board,
                icon: "rectangle.inset.filled",
                color: .indigo,
                title: "Board Settings",
                subtitle: "Customize board appearance and visibility")
        case .activeCursor:
            Info(
                pane: .cursor,
                icon: "cursorarrow",
                color: .purple,
                title: "Active Cursor",
                subtitle: "Cursor appearance when overlay is active")
        case .cursorHighlight:
            Info(
                pane: .cursor,
                icon: "cursorarrow.motionlines",
                color: .pink,
                title: "Cursor Highlight",
                subtitle: "Spotlight, dimming, and click effects for presentations")
        case .hideEffectsIn:
            Info(
                pane: .cursor,
                icon: "cursorarrow.slash",
                color: .blue,
                title: "Hide Cursor Effects In",
                subtitle: "Suppress effects while one of these apps is focused",
                keywords: ["exclude", "excluded", "ignore", "applications", "virtual machine", "games", "remote desktop"])
        case .capture:
            Info(
                pane: .capture,
                icon: "camera.viewfinder",
                color: .teal,
                title: "Capture",
                subtitle: "Save the display or an area with its annotations",
                keywords: ["screenshot"])
        case .notifications:
            Info(
                pane: .capture,
                icon: "bell.badge",
                color: .orange,
                title: "Notifications",
                subtitle: "Hear about captures made with the overlay closed",
                keywords: ["alert", "permission"])
        case .screenRecording:
            Info(
                pane: .capture,
                icon: "record.circle",
                color: .red,
                title: "Screen Recording",
                subtitle: "Needed to read what is on screen",
                keywords: ["permission", "access", "privacy"])
        case .drawingTools:
            Info(
                pane: .shortcuts,
                icon: "pencil.tip",
                color: .blue,
                title: "Drawing Tools",
                subtitle: "Basic drawing and annotation shortcuts")
        case .shapes:
            Info(
                pane: .shortcuts,
                icon: "square.on.circle",
                color: .green,
                title: "Shapes",
                subtitle: "Geometric shape shortcuts")
        case .advancedTools:
            Info(
                pane: .shortcuts,
                icon: "wand.and.stars",
                color: .purple,
                title: "Advanced Tools",
                subtitle: "Additional annotation features")
        case .utilities:
            Info(
                pane: .shortcuts,
                icon: "slider.horizontal.3",
                color: .orange,
                title: "Utilities",
                subtitle: "Pickers, sizes, and overlay controls")
        case .builtInShortcuts:
            Info(
                pane: .shortcuts,
                icon: "lock",
                color: .gray,
                title: "Built-in Shortcuts",
                subtitle: "Fixed editing and dismissal keys")
        }
    }
}

/// One setting, in the order the panes show them. The rows of the Shortcuts pane come from
/// `ShortcutKey` and `ShortcutsSettingsView.builtInShortcuts` instead.
enum SettingsItem: CaseIterable {
    case activationShortcut, alwaysOnMode
    case clearDrawingsOnToggle, hideToolFeedback, showToolbar, showShortcutsInToolbar, toolbarLayout
    case playSounds, soundTheme, showInDock, selectAfterPlacingText, defaultTool, allowURLCommands
    case fadeMode, fadeDelay
    case resetColors
    case defaultTextSize, labelBackground
    case defaultCounterSize, counterStyle
    case redactionStyle
    case enableBoard, boardOpacity
    case cursorStyle, cursorSize
    case cursorSpotlight, spotlightSize, dimBackground, dimmingAmount, clearAreaSize, dimAutomatically
    case dimmingShortcutShowsSpotlight, clickEffect, clickEffectSize, effectColor, onlyShowWhileAnnotating
    case afterCapture, captureFolder, saveAnnotationData
    case colorShortcuts, resetShortcuts

    private struct Info {
        /// Nil for a row in a section without a title.
        let section: SettingsSection?
        let title: String
        var detail: String?
        var keywords: [String] = []
    }

    var section: SettingsSection? { info.section }
    var title: String { info.title }
    /// The secondary line under the title.
    var detail: String? { info.detail }
    var keywords: [String] { info.keywords }

    /// Only the Shortcuts pane has a section without a title.
    var pane: SettingsPane { section?.pane ?? .shortcuts }

    private var info: Info {
        switch self {
        case .activationShortcut:
            Info(
                section: .keyboardShortcuts,
                title: "Activation Shortcut",
                detail: "Primary keyboard shortcut to activate Annotate",
                keywords: ["hotkey", "keybinding", "global", "toggle overlay"])
        case .alwaysOnMode:
            Info(
                section: .keyboardShortcuts,
                title: "Always-On Mode",
                detail: "Keep Annotate active without auto-hide",
                keywords: ["shortcut", "hotkey", "keyboard", "keybinding", "global"])
        case .clearDrawingsOnToggle:
            Info(
                section: .application,
                title: "Clear Drawings on Toggle",
                detail: "Clear all drawings when toggling overlay off",
                keywords: ["erase", "delete"])
        case .hideToolFeedback:
            Info(
                section: .application,
                title: "Hide Tool Feedback",
                detail: "Disable visual feedback when switching tools",
                keywords: ["HUD", "messages"])
        case .showToolbar:
            Info(
                section: .application,
                title: "Show toolbar",
                detail: "Display the floating shortcut toolbar on annotation overlays")
        case .showShortcutsInToolbar:
            Info(
                section: .application,
                title: "Show shortcuts in toolbar",
                detail: "Label each toolbar button with its keyboard shortcut",
                keywords: ["hotkey", "keycaps"])
        case .toolbarLayout:
            Info(
                section: .application,
                title: "Toolbar Layout",
                detail: "Run the toolbar along the bottom or down the left edge",
                keywords: ["position", "orientation"] + ToolbarLayout.allCases.map(\.displayName))
        case .playSounds:
            Info(
                section: .application,
                title: "Play sounds",
                detail: "Play feedback sounds for overlay and clear actions",
                keywords: ["audio", "mute", "volume"])
        case .soundTheme:
            Info(
                section: .application,
                title: "Sound Theme",
                detail: "Chalk, paper, marker, pencil, or typewriter cues",
                keywords: ["audio"] + SoundTheme.allCases.map(\.displayName))
        case .showInDock:
            Info(
                section: .application,
                title: "Show in Dock",
                detail: "Display Annotate icon in the Dock",
                keywords: ["hide"])
        case .selectAfterPlacingText:
            Info(
                section: .application,
                title: "Switch to Select after placing text",
                detail: "After committing a label, select it so you can move it right away")
        case .defaultTool:
            Info(
                section: .application,
                title: "Default Tool",
                detail: "Tool selected each time the overlay is activated",
                keywords: ["last used", "startup"])
        case .allowURLCommands:
            Info(
                section: .application,
                title: "Allow URL commands",
                detail: "Run \(AnnotateCommand.urlScheme):// links from other apps, scripts, and the browser",
                keywords: ["automation", "deep link"])
        case .fadeMode:
            Info(
                section: .fadeMode,
                title: "Fade Mode",
                detail: "Fade annotations out after the delay. Off keeps them on screen until cleared",
                keywords: ["persist", "disappear"])
        case .fadeDelay:
            Info(section: .fadeMode, title: "Fade Delay", keywords: ["duration", "time", "seconds", "speed", "disappear"])
        case .resetColors:
            Info(section: .colorPalette, title: "Reset All", keywords: ["color", "colour", "palette", "restore", "default"])
        case .defaultTextSize:
            Info(section: .textTool, title: "Default Text Size", keywords: ["font", "label"])
        case .labelBackground:
            Info(section: .textTool, title: "Label background", keywords: ["text", "pill", "contrast"])
        case .defaultCounterSize:
            Info(section: .counterTool, title: "Default Counter Size", keywords: ["number", "badge", "radius", "font"])
        case .counterStyle:
            Info(
                section: .counterTool,
                title: "Style",
                keywords: ["counter", "number", "badge"] + CounterStyle.allCases.map(\.displayName))
        case .redactionStyle:
            Info(
                section: .redactTool,
                title: "Style",
                keywords: ["redact", "redaction", "censor", "hide", "mosaic"]
                    + RectangleStyle.redactionStyles.map(\.displayName))
        case .enableBoard:
            Info(
                section: .board,
                title: "Enable Board",
                detail: "Show whiteboard or blackboard background",
                keywords: ["chalkboard"])
        case .boardOpacity:
            Info(section: .board, title: "Board Opacity", keywords: ["transparency", "whiteboard", "blackboard", "background"])
        case .cursorStyle:
            Info(
                section: .activeCursor,
                title: "Cursor Style",
                detail: "Choose how the cursor appears while annotating",
                keywords: ["pointer", "mouse"] + ActiveCursorStyle.allCases.map(\.displayName))
        case .cursorSize:
            Info(section: .activeCursor, title: "Cursor Size", keywords: ["radius", "pointer", "mouse", "circle", "crosshair"])
        case .cursorSpotlight:
            Info(
                section: .cursorHighlight,
                title: "Enable Cursor Spotlight",
                detail: "Show spotlight following cursor",
                keywords: ["highlight", "halo", "pointer", "mouse"])
        case .spotlightSize:
            Info(
                section: .cursorHighlight,
                title: "Spotlight Size",
                detail: Self.clearAreaScrollDetail,
                keywords: ["radius", "clear area", "cursor", "highlight", "halo"])
        case .dimBackground:
            Info(
                section: .cursorHighlight,
                title: "Dim Background",
                detail: "Darken the screen except around the cursor",
                keywords: ["dimming", "shade", "focus", "clear area", "spotlight"])
        case .dimmingAmount:
            Info(
                section: .cursorHighlight,
                title: "Dimming Amount",
                keywords: ["background", "opacity", "darkness", "strength", "transparency"])
        case .clearAreaSize:
            Info(
                section: .cursorHighlight,
                title: "Clear Area Size",
                detail: Self.clearAreaScrollDetail,
                keywords: ["radius", "spotlight", "dimming", "background", "cursor"])
        case .dimAutomatically:
            Info(
                section: .cursorHighlight,
                title: "Dim Automatically",
                detail: "Turn on background dimming whenever the spotlight is enabled",
                keywords: ["auto"])
        case .dimmingShortcutShowsSpotlight:
            Info(
                section: .cursorHighlight,
                title: "Dimming Shortcut Shows Spotlight",
                detail: "Turning dimming on with its shortcut also enables the spotlight",
                keywords: ["background", "hotkey", "keyboard"])
        case .clickEffect:
            Info(
                section: .cursorHighlight,
                title: "Enable Click Effect",
                detail: "Ripple on click + highlight while holding",
                keywords: ["mouse", "animation"])
        case .clickEffectSize:
            Info(section: .cursorHighlight, title: "Click Effect Size", keywords: ["radius", "ripple", "mouse"])
        case .effectColor:
            Info(
                section: .cursorHighlight,
                title: "Effect Color",
                keywords: ["colour", "spotlight", "click", "ripple", "highlight"])
        case .onlyShowWhileAnnotating:
            Info(
                section: .cursorHighlight,
                title: "Only Show While Annotating",
                detail: "Show these effects only while the overlay is active",
                keywords: ["spotlight", "dimming", "click"])
        case .afterCapture:
            Info(
                section: .capture,
                title: "After capture",
                keywords: ["screenshot", "save", "copy"] + AfterCapture.allCases.map(\.title))
        case .captureFolder:
            Info(
                section: .capture,
                title: "Folder",
                keywords: ["screenshot", "save", "location", "directory", "path", "Finder"])
        case .saveAnnotationData:
            Info(
                section: .capture,
                title: "Save annotation data next to screenshots",
                detail: "Write a JSON file beside each saved PNG with every annotation's position, color, and time",
                keywords: ["export", "metadata"])
        case .colorShortcuts:
            Info(
                section: .utilities,
                title: "Colors",
                detail: "Pick a palette color in one keystroke",
                keywords: ["colour", "number keys", "digits"] + PaletteSlot.allCases.map(\.factoryName))
        case .resetShortcuts:
            Info(section: nil, title: "Reset All to Default", keywords: ["restore"])
        }
    }

    private static let clearAreaScrollDetail = "Or hold \(ClearAreaScroll.modifierSymbols) and scroll while it shows"
}

extension ShortcutKey {
    /// The Shortcuts pane section this action's row is in, or nil for the per-color actions,
    /// which share the Colors row.
    var settingsSection: SettingsSection? {
        switch self {
        case .pen, .arrow, .line, .highlighter: .drawingTools
        case .rectangle, .circle, .filledRectangle, .filledCircle, .redact: .shapes
        case .counter, .text, .select, .eraser: .advancedTools
        case .colorPicker, .lineWidthPicker, .toggleBoard, .toggleClickEffects, .toggleBackgroundDimming,
            .toggleFade, .toggleToolbar, .decreaseSize, .increaseSize, .clearAll, .captureScreen, .captureArea:
            .utilities
        case .color1, .color2, .color3, .color4, .color5, .color6, .color7, .color8, .color9, .color10: nil
        }
    }

    /// The secondary line under the action's name in the Shortcuts pane.
    var settingsDetail: String {
        switch self {
        case .pen: "Draw freeform pen strokes"
        case .arrow: "Draw directional arrows"
        case .line: "Draw straight lines"
        case .highlighter: "Highlight with transparency"
        case .rectangle: "Draw rectangular shapes"
        case .circle: "Draw oval shapes"
        case .filledRectangle: "Draw a filled rectangle in the current color, over everything drawn before it"
        case .filledCircle: "Draw a filled oval in the current color, over everything drawn before it"
        case .redact: "Hide on-screen content behind a rectangle"
        case .counter: "Add numbered counters"
        case .text: "Add text annotations"
        case .select: "Select and edit annotations"
        case .eraser: "Remove annotations by dragging"
        case .colorPicker: "Choose annotation color"
        case .lineWidthPicker: "Adjust stroke width"
        case .toggleBoard: "Show or hide board background"
        case .toggleClickEffects: "Enable or disable cursor visual feedback"
        case .toggleBackgroundDimming: "Toggle dimming while annotating"
        case .toggleFade: "Switch between fade and persist"
        case .toggleToolbar: "Show or hide the floating toolbar"
        case .decreaseSize: "Step stroke width, text size, or counter size down"
        case .increaseSize: "Step stroke width, text size, or counter size up"
        case .clearAll: "Remove every annotation"
        case .captureScreen: "Save the display with its annotations and copy it"
        case .captureArea: "Drag out part of the display to save and copy"
        case .color1, .color2, .color3, .color4, .color5, .color6, .color7, .color8, .color9, .color10:
            SettingsItem.colorShortcuts.detail ?? ""
        }
    }

    /// Other words people search for this action by.
    var settingsKeywords: [String] {
        switch self {
        case .pen: ["draw", "freehand", "pencil"]
        case .circle, .filledCircle: ["circle", "ellipse"]
        case .rectangle, .filledRectangle: ["box", "square"]
        case .redact: ["censor", "blur", "pixelate"]
        case .counter: ["number", "badge"]
        case .text: ["label", "type"]
        case .select: ["move", "resize"]
        case .eraser: ["erase", "delete"]
        case .colorPicker: ["colour", "palette"]
        case .lineWidthPicker: ["thickness", "size"]
        case .toggleBoard: ["whiteboard", "blackboard"]
        case .toggleClickEffects: ["spotlight", "click effect"]
        case .toggleBackgroundDimming: ["darken"]
        case .clearAll: ["erase", "delete"]
        case .captureScreen, .captureArea: ["screenshot"]
        default: []
        }
    }
}

/// Which of the Cursor pane's conditional rows show. The pane decides with this, and the search
/// uses it to point a hidden row's result at the row that brings it back.
struct CursorRows: Equatable {
    var style: ActiveCursorStyle
    var spotlight: Bool
    var dimming: Bool
    var clickEffect: Bool
    var hasDimmingShortcut: Bool

    @MainActor
    static var current: CursorRows {
        let manager = CursorHighlightManager.shared
        return CursorRows(
            style: manager.activeCursorStyle,
            spotlight: manager.cursorHighlightEnabled,
            dimming: manager.backgroundDimmingEnabled,
            clickEffect: manager.clickEffectsEnabled,
            hasDimmingShortcut: !ShortcutManager.shared.getShortcut(for: .toggleBackgroundDimming).isEmpty)
    }

    /// Whether a switch was turned on, a shortcut assigned, or another cursor style picked.
    func turnsOnSetting(since old: CursorRows) -> Bool {
        (spotlight && !old.spotlight) || (dimming && !old.dimming) || (clickEffect && !old.clickEffect)
            || (hasDimmingShortcut && !old.hasDimmingShortcut) || style != old.style
    }

    /// Why a row is hidden: the row to go to instead, which brings it back, and what to tell the
    /// user.
    struct Hidden: Equatable {
        let substitute: SettingsDestination
        let hint: String
    }

    func shows(_ item: SettingsItem) -> Bool { hidden(.item(item)) == nil }
    func shows(_ section: SettingsSection) -> Bool { hidden(.section(section)) == nil }

    func hidden(_ destination: SettingsDestination) -> Hidden? {
        switch destination {
        case .item(.cursorSize) where style != .circle && style != .crosshair:
            Hidden(substitute: .item(.cursorStyle), hint: "Pick Circle or Crosshair first")
        case .item(.spotlightSize) where !spotlight, .item(.dimAutomatically) where !spotlight:
            Hidden(substitute: .item(.cursorSpotlight), hint: "Turn on the spotlight first")
        case .item(.clearAreaSize) where spotlight:
            Hidden(substitute: .item(.spotlightSize), hint: "Set by \(SettingsItem.spotlightSize.title)")
        case .item(.clearAreaSize) where !dimming, .item(.dimmingAmount) where !dimming:
            Hidden(substitute: .item(.dimBackground), hint: "Turn on Dim Background first")
        case .item(.dimmingShortcutShowsSpotlight) where !hasDimmingShortcut:
            Hidden(substitute: .shortcut(.toggleBackgroundDimming), hint: "Assign its shortcut first")
        case .item(.clickEffectSize) where !clickEffect:
            Hidden(substitute: .item(.clickEffect), hint: "Turn on the click effect first")
        case .item(.effectColor) where !clickEffect && !spotlight:
            Hidden(substitute: .item(.cursorSpotlight), hint: "Turn on the spotlight first")
        case .item(.onlyShowWhileAnnotating) where !clickEffect && !spotlight && !dimming:
            Hidden(substitute: .item(.cursorSpotlight), hint: "Turn on the spotlight first")
        case .section(.hideEffectsIn) where !clickEffect && !spotlight && !dimming && style == .none:
            Hidden(substitute: .item(.cursorSpotlight), hint: "Turn on the spotlight first")
        default:
            nil
        }
    }
}
