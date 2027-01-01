import SwiftUI

/// A labeled slider row for the settings panes: the setting's title
/// and secondary line with an optional live value line, and secondary labels for the range bounds.
/// A slider with a `step` moves in steps.
struct SettingsSliderRow: View {
    let item: SettingsItem
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var valueText: ((Double) -> String)? = nil
    let boundsText: (Double) -> String

    var body: some View {
        LabeledContent {
            if let step {
                // A `Slider` with a `step` draws a tick per stop, which run together here. Without
                // them, its keys and VoiceOver actions move by a share of the range instead.
                slider(snappedValue(to: step))
                    .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow]) { press in
                        nudge(by: press.key == .rightArrow || press.key == .upArrow ? step : -step)
                        return .handled
                    }
                    .accessibilityAdjustableAction { direction in
                        nudge(by: direction == .increment ? step : -step)
                    }
            } else {
                slider($value)
            }
        } label: {
            SettingsLabel(item)
            if let valueText {
                Text(valueText(value))
                    .monospacedDigit()
            }
        }
        .settingsRow(item)
    }

    /// `value` at the nearest stop, counting from the start of `range`.
    static func snapped(_ value: Double, to step: Double, in range: ClosedRange<Double>) -> Double {
        let stops = ((value - range.lowerBound) / step).rounded()
        return min(max(range.lowerBound + stops * step, range.lowerBound), range.upperBound)
    }

    /// `value`, set to the nearest stop. A drag within one stop sets nothing.
    private func snappedValue(to step: Double) -> Binding<Double> {
        Binding(
            get: { value },
            set: { newValue in
                let snapped = Self.snapped(newValue, to: step, in: range)
                if snapped != value { value = snapped }
            }
        )
    }

    /// Moves `value` one stop, by `step` or `-step`.
    private func nudge(by step: Double) {
        snappedValue(to: abs(step)).wrappedValue = value + step
    }

    private func slider(_ value: Binding<Double>) -> some View {
        Slider(value: value, in: range) {
        } minimumValueLabel: {
            boundsLabel(range.lowerBound)
        } maximumValueLabel: {
            boundsLabel(range.upperBound)
        }
    }

    private func boundsLabel(_ bound: Double) -> some View {
        Text(boundsText(bound))
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }
}
