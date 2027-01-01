import KeyboardShortcuts
import SwiftUI

struct GeneralSettingsView: View {
    @AppStorage(.clearDrawingsOnStart)
    private var clearDrawingsOnStart: Bool
    @AppStorage(.hideDockIcon)
    private var hideDockIcon: Bool
    @AppStorage(.hideToolFeedback)
    private var hideToolFeedback: Bool
    @AppStorage(.toolbarVisible)
    private var toolbarVisible: Bool
    @AppStorage(.toolbarShowsShortcuts)
    private var toolbarShowsShortcuts: Bool
    @AppStorage(.toolbarLayout)
    private var toolbarLayout: ToolbarLayout
    @AppStorage(.soundsEnabled)
    private var soundsEnabled: Bool
    @AppStorage(.soundTheme)
    private var soundTheme: SoundTheme
    @AppStorage(.selectAfterPlacingText)
    private var selectAfterPlacingText: Bool
    @AppStorage(.defaultTool)
    private var defaultToolOption: DefaultToolOption
    @AppStorage(.fadeMode)
    private var fadeMode: Bool
    @AppStorage(.fadeDelay)
    private var fadeDelay: Double
    @AppStorage(.urlCommandsEnabled)
    private var urlCommandsEnabled: Bool

    /// Tools offered in the Default Tool picker, excluding Select and Eraser since neither
    /// is a sensible tool to land on when the overlay opens.
    private static let selectableDefaultTools = ToolType.allCases.filter {
        $0 != .select && $0 != .eraser
    }

    var body: some View {
        Form {
            Section {
                PaneHeader(pane: .general)
            }

            Section {
                LabeledContent {
                    GlobalShortcutRecorder(name: .toggleOverlay)
                } label: {
                    SettingsLabel(.activationShortcut)
                    Text("Requires modifier keys (⌘, ⌥, ⌃, or ⇧)")
                }
                .settingsRow(.activationShortcut)

                LabeledContent {
                    GlobalShortcutRecorder(name: .toggleAlwaysOnMode)
                } label: {
                    SettingsLabel(.alwaysOnMode)
                    Text("Requires modifier keys (⌘, ⌥, ⌃, or ⇧)")
                }
                .settingsRow(.alwaysOnMode)
            } header: {
                SettingsHeader(.keyboardShortcuts)
            }

            Section {
                Toggle(isOn: $clearDrawingsOnStart) {
                    SettingsLabel(.clearDrawingsOnToggle)
                }
                .settingsRow(.clearDrawingsOnToggle)

                Toggle(isOn: $hideToolFeedback) {
                    SettingsLabel(.hideToolFeedback)
                }
                .settingsRow(.hideToolFeedback)

                Toggle(isOn: $toolbarVisible) {
                    SettingsLabel(.showToolbar)
                }
                .onChange(of: toolbarVisible) { _, visible in
                    AppDelegate.shared?.setToolbarVisible(visible)
                }
                .settingsRow(.showToolbar)

                Toggle(isOn: $toolbarShowsShortcuts) {
                    SettingsLabel(.showShortcutsInToolbar)
                }
                .disabled(!toolbarVisible)
                .onChange(of: toolbarShowsShortcuts) { _, _ in
                    AppDelegate.shared?.applyToolbarAppearance()
                }
                .settingsRow(.showShortcutsInToolbar)

                Picker(selection: $toolbarLayout) {
                    ForEach(ToolbarLayout.allCases, id: \.self) { layout in
                        Text(layout.displayName).tag(layout)
                    }
                } label: {
                    SettingsLabel(.toolbarLayout)
                }
                .disabled(!toolbarVisible)
                .onChange(of: toolbarLayout) { _, _ in
                    AppDelegate.shared?.applyToolbarAppearance()
                }
                .settingsRow(.toolbarLayout)

                Toggle(isOn: $soundsEnabled) {
                    SettingsLabel(.playSounds)
                }
                .settingsRow(.playSounds)

                Picker(selection: $soundTheme) {
                    ForEach(SoundTheme.allCases) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                } label: {
                    SettingsLabel(.soundTheme)
                }
                .disabled(!soundsEnabled)
                .onChange(of: soundTheme) { _, _ in
                    SoundPlayer.shared.playOverlayOn()
                }
                .settingsRow(.soundTheme)

                Toggle(
                    isOn: Binding(
                        get: { !hideDockIcon },
                        set: { hideDockIcon = !$0 }
                    )
                ) {
                    SettingsLabel(.showInDock)
                }
                .onChange(of: hideDockIcon) { _, _ in
                    AppDelegate.shared?.updateDockIconVisibility()
                }
                .settingsRow(.showInDock)

                Toggle(isOn: $selectAfterPlacingText) {
                    SettingsLabel(.selectAfterPlacingText)
                }
                .settingsRow(.selectAfterPlacingText)

                Picker(selection: $defaultToolOption) {
                    Text("Last Used").tag(DefaultToolOption.lastUsed)
                    ForEach(Self.selectableDefaultTools, id: \.self) { tool in
                        Text(tool.displayName).tag(DefaultToolOption.tool(tool))
                    }
                } label: {
                    SettingsLabel(.defaultTool)
                }
                .settingsRow(.defaultTool)

                Toggle(isOn: $urlCommandsEnabled) {
                    SettingsLabel(.allowURLCommands)
                }
                .settingsRow(.allowURLCommands)
            } header: {
                SettingsHeader(.application)
            }

            Section {
                // Sets through AppDelegate rather than `.onChange`, which would also fire, and
                // show the HUD a second time, when the overlay or a link toggles fade.
                Toggle(
                    isOn: Binding(
                        get: { fadeMode },
                        set: { enabled in
                            if let appDelegate = AppDelegate.shared {
                                appDelegate.setFadeMode(enabled)
                            } else {
                                fadeMode = enabled
                            }
                        }
                    )
                ) {
                    SettingsLabel(.fadeMode)
                }
                .settingsRow(.fadeMode)

                SettingsSliderRow(
                    item: .fadeDelay,
                    value: $fadeDelay,
                    range: fadeDelayRange,
                    step: 0.125,
                    valueText: fadeDelayLabel,
                    boundsText: fadeDelayLabel
                )
                .disabled(!fadeMode)
                .onChange(of: fadeDelay) { _, _ in
                    AppDelegate.shared?.applyFadeDelay()
                }
            } header: {
                SettingsHeader(.fadeMode)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .settingsScrollEdgeEffect()
    }
}

enum GlobalShortcutRecordingHandler {
    @MainActor
    static func handle(_ shortcut: KeyboardShortcuts.Shortcut?, for name: KeyboardShortcuts.Name,
                       previousShortcut: KeyboardShortcuts.Shortcut?, manager: ShortcutManager? = nil) -> String? {
        guard let shortcut,
            let conflict = (manager ?? .shared).conflictForGlobalShortcut(shortcut, excluding: name)
        else { return nil }
        // Recorder saves before invoking its callback. Restore the accepted binding on conflict.
        KeyboardShortcuts.setShortcut(previousShortcut, for: name)
        return "This shortcut is already assigned to \(conflict). Change or clear it first."
    }
}

private struct GlobalShortcutRecorder: View {
    let name: KeyboardShortcuts.Name
    @State private var previousShortcut: KeyboardShortcuts.Shortcut?
    @State private var conflictMessage: String?

    var body: some View {
        KeyboardShortcuts.Recorder("", name: name) { shortcut in
            conflictMessage = GlobalShortcutRecordingHandler.handle(
                shortcut, for: name, previousShortcut: previousShortcut)
            if conflictMessage == nil { previousShortcut = shortcut }
        }
        .onAppear { previousShortcut = KeyboardShortcuts.getShortcut(for: name) }
        .alert("Shortcut Unavailable", isPresented: Binding(
            get: { conflictMessage != nil },
            set: { if !$0 { conflictMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(conflictMessage ?? "")
        }
    }
}
