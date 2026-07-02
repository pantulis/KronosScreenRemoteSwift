import SwiftUI

/// Settings view model — binds to `AppSettings` and persists every change immediately.
@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var s: AppSettings {
        didSet {
            let snapshot = s
            SettingsStore.shared.update { $0 = snapshot }
        }
    }
    init() { s = SettingsStore.shared.settings }
}

/// Preferences window — MVP tabs (General, Connection, Streaming, View), mapping to the
/// same `AppSettings` fields as settings_window.py. Key Bindings / Macros / Debug come later.
struct SettingsView: View {
    @ObservedObject var app: AppState
    @StateObject private var vm = SettingsViewModel()

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            connection.tabItem { Label("Connection", systemImage: "network") }
            streaming.tabItem { Label("Streaming", systemImage: "play.rectangle") }
            view.tabItem { Label("View", systemImage: "rectangle.on.rectangle") }
        }
        .frame(width: 460, height: 340)
        .padding()
    }

    // MARK: General
    private var general: some View {
        Form {
            Toggle("Prompt before quitting", isOn: $vm.s.prompt_before_quitting)
            Toggle("Hide data input panel on startup", isOn: $vm.s.hide_data_input)
            Toggle("Hide value input panel on startup", isOn: $vm.s.hide_value_input)
            Section("VGA output") {
                Toggle("Enable VGA mirror on connect", isOn: $vm.s.vga_mirror_enabled)
                Stepper("Screensaver timeout: \(vm.s.screensaver_timeout)s",
                        value: $vm.s.screensaver_timeout, in: 0...3600, step: 30)
            }
        }
    }

    // MARK: Connection
    private var connection: some View {
        Form {
            TextField("Kronos IP address", text: $vm.s.kronos_host)
            intField("Stream port", $vm.s.stream_port)
            intField("Control port", $vm.s.ctrl_port)
            Section("FTP credentials") {
                TextField("FTP username", text: $vm.s.ftp_username)
                SecureField("FTP password", text: $vm.s.ftp_password)
                intField("FTP port", $vm.s.ftp_port)
            }
            Text("Connection changes take effect on the next connect.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Streaming
    private var streaming: some View {
        Form {
            Picker("Stream mode", selection: $vm.s.pull_mode) {
                Text("Change-driven").tag(false)
                Text("Pull").tag(true)
            }
            .pickerStyle(.radioGroup)
            Stepper("Max frame rate: \(vm.s.max_fps) fps", value: $vm.s.max_fps, in: 1...15)
            Section("Boot screen") {
                Toggle("Disable boot screen graphics", isOn: $vm.s.disable_boot_screen)
                Stepper("Detection threshold: \(vm.s.boot_screen_threshold)%",
                        value: $vm.s.boot_screen_threshold, in: 5...95, step: 5)
            }
            Button("Apply & Reconnect") { app.applyStreamingSettingsChange() }
                .disabled(!app.isConnected)
        }
    }

    // MARK: View
    private var view: some View {
        Form {
            VStack(alignment: .leading) {
                Text("Default zoom level: \(vm.s.zoom_default_level, specifier: "%.1f")×")
                Slider(value: $vm.s.zoom_default_level, in: 2.5...5.0, step: 0.1)
            }
            VStack(alignment: .leading) {
                Text("Zoom tool size: \(vm.s.zoom_window_size, specifier: "%.1f")×")
                Slider(value: $vm.s.zoom_window_size, in: 1.0...3.5, step: 0.1)
            }
        }
    }

    private func intField(_ title: String, _ binding: Binding<Int>) -> some View {
        TextField(title, value: binding, format: .number.grouping(.never))
    }
}
