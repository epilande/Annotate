import CoreGraphics

/// Pairs per-display windows with the screens AppKit reports after a display change.
enum ScreenWindows {
    /// Returns each window keyed by the current screen for its display, and the windows whose
    /// display is gone. A window whose `NSScreen` is no longer listed follows a screen with the
    /// same display ID, so a display AppKit hands back as a new object keeps its window and
    /// drawings.
    static func reconcile<Screen: Hashable, Window>(
        _ windows: [Screen: Window],
        with screens: [Screen],
        displayID: (Screen) -> CGDirectDisplayID?
    ) -> (kept: [Screen: Window], removed: [Window]) {
        var kept = windows.filter { screens.contains($0.key) }
        var removed: [Window] = []
        for (oldScreen, window) in windows where kept[oldScreen] == nil {
            let id = displayID(oldScreen)
            if let id, let screen = screens.first(where: { kept[$0] == nil && displayID($0) == id }) {
                kept[screen] = window
            } else {
                removed.append(window)
            }
        }
        return (kept, removed)
    }
}
