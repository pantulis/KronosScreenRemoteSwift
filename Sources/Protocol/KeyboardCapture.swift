import AppKit

/// Forwards host keystrokes to the Kronos while capture is active — port of `_forward_key`
/// / `keyPressEvent` / `keyReleaseEvent` in main_window.py.
///
/// Uses an `NSEvent` local monitor (the AppKit analogue of the Qt app-level eventFilter)
/// so captured keys are swallowed before menu shortcuts fire. Events carrying Command are
/// passed through so app shortcuts (⌘Q, ⌘,) still work.
@MainActor
final class KeyboardCapture {
    private let send: (String) -> Void
    private var monitor: Any?
    private var lastFlags: NSEvent.ModifierFlags = []

    // Physical numeric-keypad virtual keycodes → Kronos button (mirrors _NUMPAD_MAP; only the
    // real keypad routes to BUTTON, matching the KeypadModifier check in _numpad_btn).
    private static let keypad: [UInt16: String] = [
        82: "NUM0", 83: "NUM1", 84: "NUM2", 85: "NUM3", 86: "NUM4",
        87: "NUM5", 88: "NUM6", 89: "NUM7", 91: "NUM8", 92: "NUM9",
        65: "NUM_DOT",    // KeypadDecimal
        78: "NUM_DASH",   // KeypadMinus
        76: "ENTER",      // KeypadEnter
    ]

    // Modifier masks we forward, with their Linux keycodes.
    private static let modifierCodes: [(NSEvent.ModifierFlags, Int)] = [
        (.shift, 42), (.control, 29), (.option, 56), (.capsLock, 58),
    ]

    init(send: @escaping (String) -> Void) {
        self.send = send
    }

    func start() {
        guard monitor == nil else { return }
        lastFlags = []
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) {
            [weak self] event in
            guard let self else { return event }
            // Let Command-based shortcuts through untouched.
            if event.modifierFlags.contains(.command) { return event }
            self.handle(event)
            return nil   // swallow
        }
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        lastFlags = []
    }

    // MARK: Event handling

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .keyDown: forwardKey(event, pressed: true)
        case .keyUp:   forwardKey(event, pressed: false)
        case .flagsChanged: forwardFlags(event)
        default: break
        }
    }

    private func forwardKey(_ event: NSEvent, pressed: Bool) {
        let vk = event.keyCode

        // 1. Physical numpad → BUTTON (press only; no double-entry on auto-repeat).
        if let btn = Self.keypad[vk] {
            if pressed && !event.isARepeat { send("BUTTON \(btn)") }
            return
        }

        let base = event.charactersIgnoringModifiers?.first
        let val = pressed ? 1 : 0

        // 2. Shifted overrides (Shift+8→*, Shift+=→+, Shift+/→?), press only.
        if pressed, event.modifierFlags.contains(.shift), let ch = base,
           let ov = KeyMap.shifted(forChar: ch) {
            if !ov.keepShift { send("KEY \(KeyMap.linuxLeftShift) 0") }  // release shift
            send("KEY \(ov.code) 1")
            send("KEY \(ov.code) 0")
            if !ov.keepShift { send("KEY \(KeyMap.linuxLeftShift) 1") }  // re-press shift
            return
        }

        // 3. Printable character.
        if let ch = base, let lc = KeyMap.linux(forChar: ch) {
            send("KEY \(lc) \(val)")
            return
        }

        // 4. Non-printable key by virtual keycode (arrows, F-keys, Return, editing keys).
        if let lc = KeyMap.linux(forVirtualKey: vk) {
            send("KEY \(lc) \(val)")
        }
    }

    /// Emit press/release for modifier keys as their flags toggle.
    private func forwardFlags(_ event: NSEvent) {
        let now = event.modifierFlags
        for (mask, code) in Self.modifierCodes {
            let was = lastFlags.contains(mask)
            let is_ = now.contains(mask)
            if is_ && !was { send("KEY \(code) 1") }
            else if !is_ && was { send("KEY \(code) 0") }
        }
        lastFlags = now
    }
}
