import AppKit

/// Menu / view-action handlers — the UI-command half of main_window.py's menu wiring.
extension AppState {
    private var mainWindow: NSWindow? {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible }
    }

    // MARK: Connection menu

    func showConnectDialog() {
        connectHostField = currentHost.isEmpty
            ? (settings.recent_hosts.first ?? settings.kronos_host)
            : currentHost
        showConnectSheet = true
    }

    func copyIPAddress() {
        let host = currentHost.isEmpty ? settings.kronos_host : currentHost
        guard !host.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(host, forType: .string)
    }

    func refreshDisplay() { sendCtrl("REFRESH") }

    // MARK: Mode / bank select

    private static let modeCommands = ["", "SETLIST", "COMBI", "PROGRAM", "SEQUENCE", "SAMPLING", "GLOBAL", "DISK"]

    func selectMode(_ index: Int) {
        guard (1...7).contains(index) else { return }
        controlButton(command: "BUTTON \(Self.modeCommands[index])", modeIndex: index)
    }

    /// Bank select: "I" or "U" bank, letter A…G. `chord` sends both simultaneously (U-AA…).
    func selectBank(_ command: String) { sendCtrl(command) }

    // MARK: View menu

    func setHideDataInput(_ hidden: Bool) {
        hideDataInput = hidden
        SettingsStore.shared.update { $0.hide_data_input = hidden }
    }

    func setHideValueInput(_ hidden: Bool) {
        hideValueInput = hidden
        SettingsStore.shared.update { $0.hide_value_input = hidden }
    }

    func setLayoutPreset(_ preset: String) {
        layoutPreset = preset
        SettingsStore.shared.update { $0.layout_preset = preset }
    }

    func toggleFullscreen() { mainWindow?.toggleFullScreen(nil) }

    func setAlwaysOnTop(_ on: Bool) {
        alwaysOnTop = on
        mainWindow?.level = on ? .floating : .normal
        SettingsStore.shared.update { $0.always_on_top = on }
    }

    func showAbout() {
        let alert = NSAlert()
        alert.messageText = "Kronos ScreenRemote"
        let daemon = currentHost.isEmpty ? nil
            : ControlClient.shared.query(host: currentHost, port: UInt16(settings.ctrl_port), "VERSION", timeoutMs: 1500)
        alert.informativeText = """
        Native macOS client for the Korg Kronos.
        Version 1.0.0
        Daemon: \(daemon ?? "—")
        """
        alert.alertStyle = .informational
        alert.runModal()
    }

    /// Resize the window content to a percentage of the design size (75–200%).
    func setWindowSize(_ scale: Double) {
        guard let win = mainWindow else { return }
        let showValue = !hideValueInput && layoutPreset == "Full"
        let showData = !hideDataInput && layoutPreset == "Full"
        let designW = (showValue ? 282.0 : 0) + 800.0 + (showData ? 800.0 : 0)
        let w = designW * scale
        let h = 600.0 * scale + 24     // + status bar
        win.setContentSize(NSSize(width: w, height: h))
        win.center()
    }
}
