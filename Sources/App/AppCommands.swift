import SwiftUI

/// Menu bar — port of the QMenuBar in main_window.py (`_build_menu`). MVP subset:
/// Connection, View, Mode Select, Bank Select, Help. Tools/Settings arrive with later phases.
struct AppCommands: Commands {
    @ObservedObject var app: AppState
    @Environment(\.openWindow) private var openWindow

    private static let bankLetters = ["A", "B", "C", "D", "E", "F", "G"]

    var body: some Commands {
        // Drop SwiftUI's "Show Toolbar" item (we have no toolbar).
        CommandGroup(replacing: .toolbar) {}

        // Connection
        CommandMenu("Connection") {
            Button("Connect…") { app.showConnectDialog() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Menu("Recent Connections") {
                if app.settings.recent_hosts.isEmpty {
                    Text("No recent hosts").disabled(true)
                } else {
                    ForEach(app.settings.recent_hosts, id: \.self) { h in
                        Button(h) { app.connect(to: h) }
                    }
                }
            }
            Divider()
            Button("File Manager…") { openWindow(id: "filemanager") }
            Button("Copy IP Address") { app.copyIPAddress() }
            if app.isConnected {
                Button("Disconnect") { app.disconnect() }
            } else {
                Button("Reconnect") { app.reconnect() }
            }
        }

        // View — appended into the system View menu (which already carries "Enter Full Screen")
        // so there is a single View menu, matching the Python app.
        CommandGroup(after: .sidebar) {
            Toggle("Aspect Lock", isOn: bind(\.aspectLock) { app.setAspectLock($0) })
            Toggle("Zoom Window", isOn: bind(\.zoomOn) { app.zoomOn = $0 })
            Toggle("Hide Data Input", isOn: bind(\.hideDataInput) { app.setHideDataInput($0) })
            Toggle("Hide Value Input", isOn: bind(\.hideValueInput) { app.setHideValueInput($0) })
            Toggle("Always on Top", isOn: bind(\.alwaysOnTop) { app.setAlwaysOnTop($0) })
            Button("Refresh Display") { app.refreshDisplay() }
            Divider()
            Menu("Layout Preset") {
                Button(check("Full") + "Full") { app.setLayoutPreset("Full") }
                Button(check("Focused") + "Focused") { app.setLayoutPreset("Focused") }
            }
            Menu("Window Size") {
                Button("Small (75%)") { app.setWindowSize(0.75) }
                Button("Normal (100%)") { app.setWindowSize(1.0) }
                Button("Large (125%)") { app.setWindowSize(1.25) }
                Button("Extra Large (150%)") { app.setWindowSize(1.5) }
                Button("Huge (200%)") { app.setWindowSize(2.0) }
            }
        }

        // Tools
        CommandMenu("Tools") {
            Button("Save Screenshot…") { app.saveScreenshotAs() }
                .keyboardShortcut("s", modifiers: [.command])
            Button("Quick Save Screenshot") { app.quickSaveScreenshot() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Button("Copy Frame to Clipboard") { app.copyFrameToClipboard() }
            Button("Open Screenshots Folder") { app.openScreenshotsFolder() }
            Button("Save Window Screenshot") { app.captureWindowScreenshot() }
            Divider()
            Button("Performance Monitor…") { openWindow(id: "perf") }
            Toggle("Show MIDI Keyboard", isOn: bind(\.pianoVisible) { app.setPianoVisible($0) })
                .keyboardShortcut("k", modifiers: [.command, .option])
            Divider()
            Toggle("Calibration", isOn: bind(\.calMode) { _ in app.toggleCalMode() })
            Menu("Calibration Grid Size") {
                Button("3 × 3") { app.setCalGrid(3) }
                Button("4 × 4") { app.setCalGrid(4) }
                Button("5 × 5") { app.setCalGrid(5) }
            }
        }

        // Mode Select
        CommandMenu("Mode Select") {
            ForEach(1...7, id: \.self) { i in
                Button(AppState.modeNames[i]) { app.selectMode(i) }
            }
        }

        // Bank Select
        CommandMenu("Bank Select") {
            Menu("Bank I") {
                ForEach(Self.bankLetters, id: \.self) { l in
                    Button("I-\(l)") { app.selectBank("BUTTON BANK_I\(l)") }
                }
            }
            Menu("Bank U") {
                ForEach(Self.bankLetters, id: \.self) { l in
                    Button("U-\(l)") { app.selectBank("BUTTON BANK_U\(l)") }
                }
            }
            Menu("Bank U (upper)") {
                ForEach(Self.bankLetters, id: \.self) { l in
                    Button("U-\(l)\(l)") { app.selectBank("CHORD BANK_U\(l) BANK_I\(l)") }
                }
            }
        }

        // Help
        CommandGroup(replacing: .help) {
            Button("About Kronos ScreenRemote") { app.showAbout() }
        }
    }

    /// Two-way binding into an AppState value with a custom setter (so persistence/side-effects run).
    private func bind(_ keyPath: KeyPath<AppState, Bool>, set: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding(get: { app[keyPath: keyPath] }, set: set)
    }

    private func check(_ preset: String) -> String {
        app.layoutPreset == preset ? "✓ " : "  "
    }
}
