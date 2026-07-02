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
        updateWindowAspect(resize: true)
    }

    func setHideValueInput(_ hidden: Bool) {
        hideValueInput = hidden
        SettingsStore.shared.update { $0.hide_value_input = hidden }
        updateWindowAspect(resize: true)
    }

    func setLayoutPreset(_ preset: String) {
        layoutPreset = preset
        SettingsStore.shared.update { $0.layout_preset = preset }
        updateWindowAspect(resize: true)
    }

    func toggleFullscreen() { mainWindow?.toggleFullScreen(nil) }

    func setAlwaysOnTop(_ on: Bool) {
        alwaysOnTop = on
        mainWindow?.level = on ? .floating : .normal
        SettingsStore.shared.update { $0.always_on_top = on }
    }

    /// Lock the window's aspect ratio to the current content so resizing never produces
    /// letterbox bars, and (optionally) resize to fit the content exactly right now.
    /// Recomputed whenever the visible panel set changes (hide toggles, layout preset).
    func updateWindowAspect(resize: Bool) {
        guard let win = mainWindow, let content = win.contentView else { return }
        let full = layoutPreset == "Full"
        let showValue = full && !hideValueInput
        let showData = full && !hideDataInput
        let designW = (showValue ? 282.0 : 0) + 800.0 + (showData ? 800.0 : 0)
        // Exact fixed-status-bar geometry at the current width: the panels are 600 tall in
        // design units, so panel height = w * 600/designW, plus the non-scaling status bar
        // and the piano drawer when it is open.
        let w = content.frame.width
        let extras = Self.statusBarHeight + (pianoVisible ? Self.pianoDrawerHeight : 0)
        let h = w * 600.0 / designW + extras
        win.contentAspectRatio = NSSize(width: w, height: h)
        if resize { win.setContentSize(NSSize(width: w, height: h)) }
    }

    static let statusBarHeight: CGFloat = 24
    static let pianoDrawerHeight: CGFloat = 210

    func setPianoVisible(_ visible: Bool) {
        pianoVisible = visible
        updateWindowAspect(resize: true)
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
        let h = 600.0 * scale + Self.statusBarHeight
        win.contentAspectRatio = NSSize(width: w, height: h)
        win.setContentSize(NSSize(width: w, height: h))
        win.center()
    }
}
