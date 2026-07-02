import Foundation

/// Input injection — the command-sending half of main_window.py's `_ctrl_send` handlers.
extension AppState {
    // MARK: Core send

    func sendCtrl(_ cmd: String) {
        guard isConnected else { return }
        ControlClient.shared.send(host: currentHost, port: UInt16(settings.ctrl_port), cmd)
    }

    // MARK: Touch (frame coordinates → inverse-calibrated Kronos coords)

    func touchDown(frameX fx: Int, frameY fy: Int) {
        let (nx, ny) = cal.mesh.inverseApply(fx, fy, FrameNSView.frameW, FrameNSView.frameH)
        sendCtrl("TOUCH_DOWN \(nx) \(ny)")
    }
    func touchMove(frameX fx: Int, frameY fy: Int) {
        let (nx, ny) = cal.mesh.inverseApply(fx, fy, FrameNSView.frameW, FrameNSView.frameH)
        sendCtrl("TOUCH_MOVE \(nx) \(ny)")
    }
    func touchUp(frameX fx: Int, frameY fy: Int) {
        let (nx, ny) = cal.mesh.inverseApply(fx, fy, FrameNSView.frameW, FrameNSView.frameH)
        sendCtrl("TOUCH_UP \(nx) \(ny)")
    }

    // MARK: Control-surface / value-slider actions

    /// A control-surface button's daemon command (e.g. "BUTTON SETLIST"). Radio-group mode
    /// buttons also optimistically light via `pendingMode`.
    func controlButton(command: String, modeIndex: Int) {
        sendCtrl(command)
        if modeIndex != 0 && telemetry.modeIndex != modeIndex { telemetry.modeIndex = modeIndex }
    }

    func leftPanelButton(_ name: String) { sendCtrl("BUTTON \(name)") }   // INC / DEC

    func valueSlider(_ value: Int) { sendCtrl("VSLIDER \(max(0, min(127, value)))") }

    /// One `WHEEL CW`/`CCW` per detent step.
    func wheelStep(_ delta: Int) {
        guard delta != 0 else { return }
        let cmd = delta > 0 ? "WHEEL CW" : "WHEEL CCW"
        for _ in 0..<abs(delta) { sendCtrl(cmd) }
    }

    /// Plain scroll over the frame → data-wheel step; Ctrl+scroll adjusts the zoom loupe level.
    func handleFrameScroll(_ deltaY: CGFloat, ctrl: Bool) {
        if ctrl {
            zoomLevel = max(1.0, min(8.0, zoomLevel + (deltaY > 0 ? 0.25 : -0.25)))
            zoomOn = true
            return
        }
        guard isConnected else { return }
        if deltaY > 0 { wheelStep(1) } else if deltaY < 0 { wheelStep(-1) }
    }

    // MARK: Keyboard capture

    func activateKeyboardCapture() {
        guard isConnected else { return }
        setKeyboardCapture(true)
    }

    func setKeyboardCapture(_ on: Bool) {
        guard on != keyboardCapture else { return }
        keyboardCapture = on
        if on {
            keyCapture.start()
        } else {
            keyCapture.stop()
        }
    }
}
