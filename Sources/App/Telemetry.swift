import Foundation

/// Live status-bar telemetry (FPS, connection status text, detected mode). Kept in its own
/// observable so its ~1 Hz updates are observed only by the status bar / control surface and
/// never re-evaluate the menu `Commands` tree (which would collapse an open submenu).
@MainActor
final class Telemetry: ObservableObject {
    @Published var fps = 0
    @Published var statusText = "Disconnected"
    @Published var modeIndex = 0            // 0 = unknown, 1…7

    var modeName: String {
        (1...7).contains(modeIndex) ? AppState.modeNames[modeIndex] : "—"
    }
}
