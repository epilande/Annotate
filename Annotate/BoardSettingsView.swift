import Combine
import SwiftUI

struct BoardSettingsView: View {
    @AppStorage(.enableBoard)
    private var enableBoard: Bool
    @State private var boardOpacity: Double = BoardManager.shared.opacity

    var body: some View {
        Form {
            PaneHeaderSection(pane: .board)

            Section {
                Toggle(isOn: $enableBoard) {
                    SettingsLabel(.enableBoard)
                }
                .onChange(of: enableBoard) { _, _ in
                    BoardManager.shared.isEnabled = enableBoard
                }
                .settingsRow(.enableBoard)

                SettingsSliderRow(
                    item: .boardOpacity,
                    value: $boardOpacity,
                    range: 0.1...1.0,
                    boundsText: { "\(Int($0 * 100))%" }
                )
                .onChange(of: boardOpacity) { _, newValue in
                    BoardManager.shared.opacity = newValue
                }
            } header: {
                SettingsHeader(.board)
            }
        }
        .settingsForm()
        .onAppear {
            syncState()
        }
        .onReceive(NotificationCenter.default.publisher(for: .boardStateChanged)) { _ in
            syncState()
        }
    }

    private func syncState() {
        enableBoard = BoardManager.shared.isEnabled
        boardOpacity = BoardManager.shared.opacity
    }
}
