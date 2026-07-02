import SwiftUI

/// Application entry point. Phase 2: live screen streaming + connection lifecycle.
/// Menus (Phase 4), control surface and value slider (Phase 3) are added later.
@main
struct KronosApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            MainView(app: app)
                .frame(minWidth: 640, minHeight: 220)
                .onAppear {
                    app.startup()
                    // Lock the window to the content aspect (no letterbox) once it exists.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        app.updateWindowAspect(resize: true)
                    }
                }
        }
        .windowStyle(.titleBar)
        .commands {
            AppCommands(app: app)
        }

        Settings {
            SettingsView(app: app)
        }

        Window("Kronos File Manager", id: "filemanager") {
            FileManagerView()
        }
        .defaultSize(width: 900, height: 520)

        Window("Kronos Performance", id: "perf") {
            PerfView()
        }
        .defaultSize(width: 440, height: 560)

        Window("MIDI Keyboard", id: "midi") {
            PianoView(midi: app.midi)
        }
        .defaultSize(width: 760, height: 260)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
