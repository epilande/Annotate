import Combine
import SwiftUI

/// The Tools pane's Color Palette section: a color well for each slot, a reset under each one,
/// and Reset All.
struct PaletteSettingsSection: View {
    @State private var showResetConfirmation = false

    private var palette: PaletteStore { .current }

    var body: some View {
        Section {
            HStack(spacing: 6) {
                ForEach(PaletteSlot.allCases, id: \.self) { slot in
                    PaletteSlotCell(slot: slot, palette: palette)
                        .frame(maxWidth: .infinity)
                }
            }
            HStack {
                Text("Annotations you've already drawn keep their colors.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    showResetConfirmation = true
                } label: {
                    Label("Reset All", systemImage: "arrow.counterclockwise")
                }
                .glassButtonStyle()
                .disabled(palette.editedColors.isEmpty)
                .accessibilityLabel("Reset all colors")
                .accessibilityIdentifier("palette.resetAll")
                .alert("Reset All Colors?", isPresented: $showResetConfirmation) {
                    Button("Cancel", role: .cancel) {}
                    Button("Reset", role: .destructive) { palette.resetAll() }
                } message: {
                    Text("This gives all nine colors their defaults back. This action cannot be undone.")
                }
            }
        } header: {
            SettingsHeader(
                icon: "paintpalette",
                color: .pink,
                title: "Color Palette",
                subtitle: "Click a color to change it everywhere you pick colors"
            )
        }
    }
}

private struct PaletteSlotCell: View {
    let slot: PaletteSlot
    let palette: PaletteStore

    @State private var isHoveringReset = false

    var body: some View {
        VStack(spacing: 4) {
            PaletteColorWell(
                color: palette.color(of: slot),
                label: palette.label(for: slot),
                identifier: "palette.slot\(slot.rawValue)"
            ) {
                palette.setColor($0, of: slot)
            }
            .frame(width: 36, height: 24)
            .help(palette.label(for: slot))

            Text("\(slot.rawValue)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Button {
                palette.reset(slot)
            } label: {
                Image(systemName: "arrow.counterclockwise.circle.fill")
                    .font(.body)
                    .foregroundStyle(isHoveringReset ? .secondary : .tertiary)
            }
            .buttonStyle(.plain)
            .help("Reset to \(slot.factoryName)")
            .accessibilityLabel("Reset \(palette.label(for: slot)) to \(slot.factoryName)")
            .accessibilityIdentifier("palette.slot\(slot.rawValue).reset")
            .disabled(!palette.isEdited(slot))
            .onHover { isHoveringReset = $0 }
        }
        .accessibilityElement(children: .contain)
    }
}

/// A color well that opens the system color picker. SwiftUI's `ColorPicker` hands every color
/// it is given back as if the user had picked it, which would turn an untouched slot into an
/// edited one, so this wraps `NSColorWell` and drops those.
struct PaletteColorWell: NSViewRepresentable {
    let color: NSColor
    let label: String
    let identifier: String
    let onPick: (NSColor) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSColorWell {
        let well = PanelClosingColorWell(frame: .zero)
        well.colorWellStyle = .default
        well.supportsAlpha = false
        well.isContinuous = true
        well.target = context.coordinator
        well.action = #selector(Coordinator.colorPicked(_:))
        well.setAccessibilityIdentifier(identifier)
        return well
    }

    func updateNSView(_ well: NSColorWell, context: Context) {
        // Read so a switch to Dark Mode, which changes the system colors, updates the well.
        _ = context.environment.colorScheme
        well.setAccessibilityLabel(label)
        context.coordinator.onPick = onPick
        well.effectiveAppearance.performAsCurrentDrawingAppearance {
            context.coordinator.show(color, in: well)
        }
    }

    static func dismantleNSView(_ well: NSColorWell, coordinator: Coordinator) {
        well.deactivate()
        PanelClosingColorWell.closePanel()
    }

    @MainActor
    final class Coordinator: NSObject {
        var onPick: ((NSColor) -> Void)?
        /// The color the well last showed, picked by the user or set by the app.
        private var shownColor: NSColor?

        /// Shows the palette's color. The well keeps a color the user is picking right now,
        /// since setting it again would move the color panel's controls under the pointer.
        func show(_ color: NSColor, in well: NSColorWell) {
            guard let color = color.opaqueSRGB, color != shownColor else { return }
            shownColor = color
            well.color = color
        }

        @objc func colorPicked(_ well: NSColorWell) {
            guard let color = well.color.opaqueSRGB, color != shownColor else { return }
            shownColor = color
            onPick?(color)
        }
    }
}

/// Closes the shared color panel along with the Settings pane or window its wells are in.
/// Left open, it would show a slot nobody can see. Create it with `init(frame:)`: `init(style:)`
/// returns a plain `NSColorWell`, even when called on a subclass.
final class PanelClosingColorWell: NSColorWell {
    /// A subscription rather than `addObserver(self, ...)`, which `NSColorWell` undoes when it
    /// deactivates.
    private var windowClose: AnyCancellable?

    /// Shift-click activates a well without deactivating the others, and one pick would then
    /// change every active slot.
    override func activate(_ exclusive: Bool) {
        super.activate(true)
    }

    override func mouseDown(with event: NSEvent) {
        closingPanelIfTurnedOff { super.mouseDown(with: event) }
    }

    /// What the keyboard and VoiceOver use in place of a click.
    override func performClick(_ sender: Any?) {
        closingPanelIfTurnedOff { super.performClick(sender) }
    }

    /// A click on the active well deactivates it but leaves the color panel open, where picks
    /// would change nothing.
    private func closingPanelIfTurnedOff(_ click: () -> Void) {
        let wasActive = isActive
        click()
        if wasActive && !isActive {
            Self.closePanel()
        }
    }

    /// Listens for any window's close, since a publisher keeps its `object` alive: naming this
    /// window there would leak it.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowClose = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            .sink { [weak self] notification in
                let closing = notification.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let closing, closing === self?.window else { return }
                    Self.closePanel()
                }
            }
    }

    /// Doesn't ask which well opened the panel: AppKit may have deactivated it by now, and no
    /// other part of the app opens the panel.
    static func closePanel() {
        guard NSColorPanel.sharedColorPanelExists else { return }
        NSColorPanel.shared.orderOut(nil)
    }
}
