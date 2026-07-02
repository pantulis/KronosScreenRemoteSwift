import SwiftUI

/// Bottom status strip — port of the left/right status-bar groups in main_window.py:
/// connection dot + status text + FPS + connection-mode + current mode.
struct StatusBarView: View {
    @ObservedObject var app: AppState
    @ObservedObject var telemetry: Telemetry

    private var dotColor: Color {
        switch app.conn {
        case .connected: return .green
        case .connecting: return .yellow
        case .failed: return .red
        case .disconnected: return .gray
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(dotColor).frame(width: 9, height: 9)
            Text(telemetry.statusText)
                .lineLimit(1)
                .truncationMode(.middle)
            if app.keyboardCapture {
                Image(systemName: "keyboard.fill")
                    .foregroundStyle(.green)
                    .help("Keyboard capture active — keystrokes are sent to the Kronos")
            }
            Spacer()
            if app.isConnected {
                Label("\(telemetry.fps) fps", systemImage: "speedometer")
                    .labelStyle(.titleAndIcon)
                Divider().frame(height: 12)
                Text(app.connectionModeLabel)
                Divider().frame(height: 12)
                Text("Mode: \(telemetry.modeName)")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(.bar)
    }
}
