import CoreGraphics

/// Pairs per-display windows with the screens AppKit reports after a display change.
enum ScreenWindows {
    /// Returns each window keyed by the current screen for its display, and the windows whose
    /// display is gone. Every kept key comes from `screens`, never from `windows`: AppKit can
    /// hand back a new `NSScreen` for a display with a new frame, and on macOS 27 that object is
    /// equal to the old one, so a key carried over from `windows` would keep the old frame. A
    /// window whose screen isn't equal to any listed one follows a screen with the same display
    /// ID, for systems where `NSScreen` equality is identity.
    static func reconcile<Screen: Hashable, Window>(
        _ windows: [Screen: Window],
        with screens: [Screen],
        displayID: (Screen) -> CGDirectDisplayID?
    ) -> (kept: [Screen: Window], removed: [Window]) {
        var unmatched = windows
        var kept: [Screen: Window] = [:]
        for screen in screens {
            if let window = unmatched.removeValue(forKey: screen) {
                kept[screen] = window
            }
        }
        var removed: [Window] = []
        for (oldScreen, window) in unmatched {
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
