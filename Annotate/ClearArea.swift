import AppKit

/// The sizes the Spotlight Size and Clear Area Size sliders offer. They are one setting.
let spotlightSizeRange: ClosedRange<CGFloat> = 30...100

/// Turns scrolling with Control, Option, and Command held into size changes for the spotlight
/// and the clear area dimming leaves around the cursor.
///
/// Command and scroll already sets the stroke width on the overlay, and Option and Control clicks
/// mean something in most apps. All three together are free, which matters because the cursor
/// window takes the mouse from the app below while they are held.
struct ClearAreaScroll {
    static let modifiers: NSEvent.ModifierFlags = [.control, .option, .command]
    static let modifierSymbols = "⌃⌥⌘"

    /// How much one notch of a scroll wheel changes the size.
    static let wheelStep: CGFloat = 2
    /// How many points of trackpad scrolling change the size by 1.
    static let pointsPerStep: CGFloat = 10

    private var remainder: CGFloat = 0

    /// Whether exactly the three modifiers are held. Caps Lock and the like don't count.
    static func matches(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection(ShortcutBinding.relevantModifiers) == modifiers
    }

    /// The size change for one scroll event. Scrolling up grows the area. Trackpad movement adds
    /// up across events until it makes a whole step.
    mutating func change(deltaY: CGFloat, isPrecise: Bool, startsGesture: Bool = false) -> CGFloat {
        if startsGesture { remainder = 0 }
        guard isPrecise else {
            if deltaY == 0 { return 0 }
            return deltaY > 0 ? Self.wheelStep : -Self.wheelStep
        }
        remainder += deltaY / Self.pointsPerStep
        let steps = remainder.rounded(.towardZero)
        remainder -= steps
        return steps
    }

    /// `size` changed by `change` within the slider's range. A stored size outside the range only
    /// moves toward it, so growing never shrinks an oversized area.
    static func resized(_ size: CGFloat, by change: CGFloat) -> CGFloat {
        if change == 0 { return size }
        let target = (size + change).clamped(to: spotlightSizeRange)
        return change > 0 ? max(size, target) : min(size, target)
    }
}

/// The short narrowing of the clear area, or the spotlight, right after it turns on.
struct ClearAreaEntrance {
    static let duration: TimeInterval = 0.25
    /// How many times its set size the circle starts at.
    static let startScale: CGFloat = 2

    private var isOn: Bool
    private var startTime: CFTimeInterval?

    /// An effect that is already on starts at its set size.
    init(isOn: Bool) {
        self.isOn = isOn
    }

    /// Starts narrowing when the effect goes from off to on, unless `animates` is false.
    mutating func update(isOn: Bool, animates: Bool, at time: CFTimeInterval) {
        guard isOn != self.isOn else { return }
        self.isOn = isOn
        startTime = isOn && animates ? time : nil
    }

    /// What to multiply the set size by at `time`. Exactly 1 once the narrowing is over.
    func scale(at time: CFTimeInterval) -> CGFloat {
        guard let startTime else { return 1 }
        let progress = max(0, (time - startTime) / Self.duration)
        guard progress < 1 else { return 1 }
        return 1 + (Self.startScale - 1) * CGFloat(pow(1 - progress, 3))
    }
}
