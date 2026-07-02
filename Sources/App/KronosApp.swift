import SwiftUI

/// Application entry point. Phase 0: a bare black window titled "Kronos ScreenRemote".
/// Later phases fill in the frame view, control surface, value slider, menus, and status bar.
@main
struct KronosApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 640, minHeight: 480)
                .background(Color.black)
        }
        .windowStyle(.titleBar)
        .commands {
            // Menus are populated in Phase 4.
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct ContentView: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Text("Kronos ScreenRemote")
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }
}
