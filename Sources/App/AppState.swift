import SwiftUI
import Combine

/// Central app state: connection lifecycle, frame pipeline, FPS, and mode polling.
/// Consolidates the connection-management responsibilities of main_window.py.
@MainActor
final class AppState: ObservableObject {
    enum ConnState: Equatable {
        case disconnected, connecting, connected
        case failed(String)
    }

    static let modeNames = ["", "Setlist", "Combi", "Program", "Sequence", "Sampling", "Global", "Disk"]

    // Published UI state
    @Published var conn: ConnState = .disconnected
    @Published var aspectLock = true
    @Published var zoomOn = false
    @Published var zoomLevel: Double = 2.5
    @Published var calMode = false
    @Published var pianoVisible = false
    @Published var interpolation: FrameInterpolation = .high {
        didSet { UserDefaults.standard.set(interpolation.rawValue, forKey: "frameInterpolation") }
    }

    /// Most-recent decoded frame image, for screenshots (not published).
    private(set) var latestImage: CGImage?
    @Published var showConnectSheet = false
    @Published var connectHostField = ""
    @Published var keyboardCapture = false
    @Published var hideDataInput = false
    @Published var hideValueInput = false
    @Published var alwaysOnTop = false
    @Published var layoutPreset = "Full"    // "Full" | "Focused"

    /// High-frequency, status-bar-only state kept OFF `AppState` so its per-second updates
    /// (FPS, mode poll) don't re-evaluate the menu `Commands` and collapse open submenus.
    let telemetry = Telemetry()

    /// Touch calibration editor (mesh + bias dots + undo). Touch flows through `cal.mesh`.
    let cal = CalEditor()

    /// Audio VU metering (independent of the Kronos connection).
    let audioMeter = AudioMeter()

    /// MIDI output to the Kronos (CoreMIDI, independent of the KSCR daemon).
    let midi = MIDIManager()
    lazy var keyCapture = KeyboardCapture(send: { [weak self] cmd in self?.sendCtrl(cmd) })

    // Connection internals
    weak var frameSink: FrameSink?
    var calKeyMonitor: Any?
    private var stream: StreamClient?
    private(set) var currentHost = ""
    private var userDisconnected = false
    private var reconnectItem: DispatchWorkItem?

    private var frameCounter = 0
    private var fpsTimer: Timer?
    private var modeTimer: Timer?

    var settings: AppSettings { SettingsStore.shared.settings }

    var connectionModeLabel: String { settings.pull_mode ? "Pull" : "Change" }
    var isConnected: Bool { conn == .connected }

    // MARK: Sink attachment

    func attachFrameSink(_ sink: FrameSink) {
        frameSink = sink
        sink.setConnected(isConnected)
        sink.setAspectLock(aspectLock)
    }

    // MARK: Launch

    /// Auto-connect to the saved host, or prompt for one.
    func startup() {
        hideDataInput = settings.hide_data_input
        hideValueInput = settings.hide_value_input
        layoutPreset = settings.layout_preset == "Focused" ? "Focused" : "Full"
        aspectLock = true
        zoomLevel = min(8.0, max(1.0, settings.zoom_default_level))
        if let raw = UserDefaults.standard.object(forKey: "frameInterpolation") as? Int,
           let mode = FrameInterpolation(rawValue: raw) { interpolation = mode }
        let saved = settings.kronos_host.trimmingCharacters(in: .whitespaces)
        if !saved.isEmpty {
            connect(to: saved)
        } else {
            connectHostField = settings.recent_hosts.first ?? "192.168.100.15"
            showConnectSheet = true
        }
    }

    // MARK: Connect / disconnect

    func connect(to host: String) {
        let host = host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { return }
        cancelReconnect()
        userDisconnected = false
        currentHost = host
        conn = .connecting
        telemetry.statusText = "Connecting to \(host)…"
        telemetry.modeIndex = 0

        let s = settings
        let port = UInt16(s.stream_port)
        ControlClient.shared.reset()

        let client = StreamClient(host: host, port: port,
                                  pullMode: s.pull_mode, fps: s.clampedFps,
                                  username: s.ftp_username, password: s.ftp_password)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try client.connectAndHandshake()
            } catch {
                DispatchQueue.main.async { self?.handleFailure(error) }
                return
            }
            let renderer = FrameRenderer(width: client.width, height: client.height,
                                         palette: client.palette)
            client.onFrame = { [weak self] frame in
                guard let img = renderer.makeImage(from: frame) else { return }
                DispatchQueue.main.async {
                    self?.latestImage = img
                    self?.frameSink?.present(img)
                    self?.frameCounter += 1
                }
            }
            client.onDisconnected = { [weak self] in
                DispatchQueue.main.async { self?.handleDisconnected() }
            }
            client.start()

            DispatchQueue.main.async {
                guard let self else { return }
                self.stream = client
                self.conn = .connected
                self.telemetry.statusText = "Connected to \(host)"
                self.frameSink?.setConnected(true)
                SettingsStore.shared.noteRecentHost(host)
                SettingsStore.shared.update { $0.kronos_host = host }
                self.startTimers()
            }
        }
    }

    func disconnect() {
        userDisconnected = true
        cancelReconnect()
        teardownStream()
        setKeyboardCapture(false)
        conn = .disconnected
        telemetry.statusText = "Disconnected"
        telemetry.modeIndex = 0
        frameSink?.setConnected(false)
    }

    func reconnect() {
        let host = currentHost.isEmpty ? settings.kronos_host : currentHost
        if !host.isEmpty { connect(to: host) }
    }

    // MARK: Streaming settings changes

    /// Re-apply streaming-affecting settings (pull mode, fps) by reconnecting.
    func applyStreamingSettingsChange() {
        if isConnected { reconnect() }
    }

    // MARK: Failure / disconnect handling

    private func handleFailure(_ error: Error) {
        let msg = (error as? StreamClient.StreamError)?.description ?? error.localizedDescription
        conn = .failed(msg)
        telemetry.statusText = msg
        frameSink?.setConnected(false)
        if !userDisconnected { scheduleReconnect() }
    }

    private func handleDisconnected() {
        teardownStream()
        if userDisconnected { return }
        conn = .disconnected
        telemetry.statusText = "Connection lost — reconnecting…"
        frameSink?.setConnected(false)
        scheduleReconnect()
    }

    private func teardownStream() {
        stopTimers()
        stream?.stop()
        stream = nil
        telemetry.fps = 0
        frameCounter = 0
    }

    private func scheduleReconnect() {
        cancelReconnect()
        let item = DispatchWorkItem { [weak self] in self?.reconnect() }
        reconnectItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: item)
    }

    private func cancelReconnect() {
        reconnectItem?.cancel()
        reconnectItem = nil
    }

    // MARK: Timers (FPS counter + mode poll)

    private func startTimers() {
        stopTimers()
        let fpsT = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.telemetry.fps = self.frameCounter
            self.frameCounter = 0
        }
        RunLoop.main.add(fpsT, forMode: .common)
        fpsTimer = fpsT

        let modeT = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.pollMode()
        }
        RunLoop.main.add(modeT, forMode: .common)
        modeTimer = modeT
        pollMode()
    }

    private func stopTimers() {
        fpsTimer?.invalidate(); fpsTimer = nil
        modeTimer?.invalidate(); modeTimer = nil
    }

    private func pollMode() {
        guard isConnected else { return }
        let host = currentHost
        let port = UInt16(settings.ctrl_port)
        DispatchQueue.global(qos: .utility).async {
            let reply = ControlClient.shared.query(host: host, port: port, "STATE", timeoutMs: 1500)
            guard let reply else { return }
            // Reply is space-separated tokens including MODE=<n>.
            var mode = 0
            for tok in reply.split(separator: " ") where tok.hasPrefix("MODE=") {
                mode = Int(tok.dropFirst(5)) ?? 0
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, mode != 0, self.telemetry.modeIndex != mode else { return }
                self.telemetry.modeIndex = mode
            }
        }
    }

    // MARK: View helpers

    func toggleAspectLock() { setAspectLock(!aspectLock) }

    func setAspectLock(_ on: Bool) {
        aspectLock = on
        frameSink?.setAspectLock(on)
    }
}
