import AppKit

/// Calibration-mode control — the menu/keyboard half of the FrameWidget cal handlers.
/// The mesh/dots/undo live in `cal` (CalEditor); FrameNSView does the pointer editing.
extension AppState {
    func toggleCalMode() {
        calMode.toggle()
        if calMode {
            installCalKeyMonitor()
        } else {
            if cal.dirty { cal.save() }
            cal.dragging = nil
            cal.hover = nil
            removeCalKeyMonitor()
        }
        frameSink?.redraw()
    }

    func setCalGrid(_ n: Int) {
        cal.setGrid(n)
        frameSink?.redraw()
    }

    func calSave() { cal.save(); frameSink?.redraw() }
    func calUndo() { cal.undo(); frameSink?.redraw() }
    func calRedo() { cal.redo(); frameSink?.redraw() }
    func calClearDots() { cal.clearDots(); frameSink?.redraw() }
    func calResetMesh() { cal.resetMesh(); frameSink?.redraw() }

    // MARK: Cal-mode key handling (Esc / ⌘Z / ⌘Y / S / X / R), swallowed while active.

    private func installCalKeyMonitor() {
        guard calKeyMonitor == nil else { return }
        calKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            let cmd = event.modifierFlags.contains(.command)
            switch event.keyCode {
            case KeyMap.VK.escape:
                self.toggleCalMode()                    // exits (saves if dirty)
                return nil
            default: break
            }
            let ch = event.charactersIgnoringModifiers?.lowercased().first
            if cmd {
                if ch == "z" { self.calUndo(); return nil }
                if ch == "y" { self.calRedo(); return nil }
                return event
            }
            switch ch {
            case "s": self.calSave(); return nil
            case "x": self.calClearDots(); return nil
            case "r": self.calResetMesh(); return nil
            default: return nil     // swallow other keys so shortcuts don't fire in cal mode
            }
        }
    }

    private func removeCalKeyMonitor() {
        if let m = calKeyMonitor { NSEvent.removeMonitor(m) }
        calKeyMonitor = nil
    }
}
