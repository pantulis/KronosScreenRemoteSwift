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
                .frame(minWidth: 800, minHeight: 640)
                .onAppear { app.startup() }
        }
        .windowStyle(.titleBar)
        .commands {
            AppCommands(app: app)
        }

        Settings {
            SettingsView(app: app)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
