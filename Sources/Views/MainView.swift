import SwiftUI

/// Root window content. Phase 2: the frame view fills the window with a status bar below.
/// The control surface and value slider panels arrive in Phase 3.
struct MainView: View {
    @ObservedObject var app: AppState

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                FrameView(appState: app, aspectLock: app.aspectLock)
                if case .failed(let msg) = app.conn {
                    Text(msg)
                        .foregroundStyle(.red)
                        .padding(12)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                } else if app.conn == .disconnected {
                    Text("Disconnected")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            StatusBarView(app: app)
        }
        .background(Color.black)
        .sheet(isPresented: $app.showConnectSheet) {
            ConnectSheet(app: app)
        }
    }
}

/// Host-entry sheet — the SwiftUI replacement for the QInputDialog host prompt in main.py.
struct ConnectSheet: View {
    @ObservedObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect to Kronos")
                .font(.headline)
            Text("Enter the Kronos host or IP address.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            TextField("192.168.100.15", text: $app.connectHostField)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
                .onSubmit(connect)

            if !app.settings.recent_hosts.isEmpty {
                Picker("Recent", selection: $app.connectHostField) {
                    ForEach(app.settings.recent_hosts, id: \.self) { h in
                        Text(h).tag(h)
                    }
                }
                .frame(width: 260)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Connect", action: connect)
                    .keyboardShortcut(.defaultAction)
                    .disabled(app.connectHostField.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 320)
    }

    private func connect() {
        let host = app.connectHostField.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { return }
        dismiss()
        app.connect(to: host)
    }
}
