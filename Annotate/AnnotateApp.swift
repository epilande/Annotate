import KeyboardShortcuts
import SwiftUI

@main
struct AnnotateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        KeyboardShortcuts.onKeyDown(for: .toggleOverlay) {
            AppDelegate.shared?.toggleOverlay()
        }
        
        KeyboardShortcuts.onKeyDown(for: .toggleAlwaysOnMode) {
            AppDelegate.shared?.toggleAlwaysOnMode()
        }
    }

    var body: some Scene {
        Settings {
            SettingsView()
        }
        .commands {
            #if DEBUG
            // Debug builds name their branch, commit, and build date in the standard About
            // panel too (#130). It shows once SwiftUI rebuilds the app menu and drops the item
            // `setupApplicationMenu` points at AboutView.
            CommandGroup(replacing: .appInfo) {
                Button("About Annotate") {
                    NSApp.orderFrontStandardAboutPanel(
                        options: BuildIdentity.aboutPanelOptions(for: BuildIdentity.current))
                }
            }
            #endif
            // Route Cmd+, and the app menu's Settings… item to the managed
            // settings window so the scene's own window never appears.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    AppDelegate.shared?.showSettings()
                }
                .keyboardShortcut(",")
            }
        }
    }
}
