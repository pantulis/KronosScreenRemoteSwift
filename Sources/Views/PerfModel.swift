import SwiftUI

/// Parsed SYSINFO snapshot (see perf_window.py `_apply`).
struct PerfSnapshot: Equatable {
    var cpuOverall: Double = -1
    var cores: [Double] = []            // present cores only, in order
    var memUsedMB = 0, memTotalMB = 0
    var ssd1Used = 0, ssd1Total = 0
    var ssd2Used = 0, ssd2Total = 0     // ssd2Total == 0 → absent
    var usb: [(used: Int, total: Int)] = []
    var uptimeText = "—"
    var modeText = "—"
    var load = "—"
    var temps: [Double?] = [nil, nil, nil]
    var fanText = "—"
    var audioText = "—"

    static func == (a: PerfSnapshot, b: PerfSnapshot) -> Bool {
        a.cpuOverall == b.cpuOverall && a.cores == b.cores &&
        a.memUsedMB == b.memUsedMB && a.memTotalMB == b.memTotalMB &&
        a.ssd1Used == b.ssd1Used && a.ssd1Total == b.ssd1Total &&
        a.ssd2Used == b.ssd2Used && a.ssd2Total == b.ssd2Total &&
        a.usb.map { [$0.used, $0.total] } == b.usb.map { [$0.used, $0.total] } &&
        a.uptimeText == b.uptimeText && a.modeText == b.modeText && a.load == b.load &&
        a.temps == b.temps && a.fanText == b.fanText && a.audioText == b.audioText
    }
}

/// Polls the daemon's SYSINFO and publishes a dashboard snapshot — port of perf_window.py.
@MainActor
final class PerfModel: ObservableObject {
    static let intervals: [(String, TimeInterval)] =
        [("1 s", 1), ("5 s", 5), ("10 s", 10), ("30 s", 30), ("1 min", 60)]

    @Published var snapshot = PerfSnapshot()
    @Published var cpuHistory = [Double](repeating: 0, count: 60)
    @Published var connected = false
    @Published var intervalIndex = 0 { didSet { restart() } }

    private var timer: Timer?

    func start() { restart() }

    func stop() {
        timer?.invalidate(); timer = nil
    }

    private func restart() {
        timer?.invalidate()
        let t = Timer(timeInterval: Self.intervals[intervalIndex].1, repeats: true) { [weak self] _ in
            self?.poll()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    private func poll() {
        let s = SettingsStore.shared.settings
        let host = s.kronos_host
        let port = UInt16(s.ctrl_port)
        guard !host.isEmpty else { connected = false; return }
        DispatchQueue.global(qos: .utility).async {
            let reply = ControlClient.shared.queryMulti(host: host, port: port, "SYSINFO", timeoutMs: 4000)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard let reply, reply.contains("=") else { self.connected = false; return }
                self.connected = true
                let snap = Self.parse(reply)
                self.snapshot = snap
                if SettingsStore.shared.settings.debug_logging {
                    print("[perf] mem=\(snap.memUsedMB)/\(snap.memTotalMB)MB ssd1=\(snap.ssd1Used)/\(snap.ssd1Total)MB temps=\(snap.temps) fan=\(snap.fanText) uptime=\(snap.uptimeText) mode=\(snap.modeText)")
                }
                if snap.cpuOverall >= 0 {
                    self.cpuHistory.removeFirst()
                    self.cpuHistory.append(max(0, min(100, snap.cpuOverall)))
                }
            }
        }
    }

    // MARK: SYSINFO parsing (pure — unit-tested)

    nonisolated static func parse(_ reply: String) -> PerfSnapshot {
        // Split on the LF scalar, dropping CR (a String split on "\n" mishandles the "\r\n"
        // grapheme cluster).
        var kv: [String: String] = [:]
        var line = String.UnicodeScalarView()
        func flush() {
            let s = String(line)
            if let eq = s.firstIndex(of: "=") {
                kv[String(s[..<eq]).trimmingCharacters(in: .whitespaces)] =
                    String(s[s.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            }
            line = String.UnicodeScalarView()
        }
        for u in reply.unicodeScalars {
            if u == "\n" { flush() } else if u == "\r" { continue } else { line.append(u) }
        }
        flush()

        func i(_ k: String, _ d: Int = 0) -> Int { Int(kv[k] ?? "") ?? d }
        func dbl(_ k: String, _ d: Double = 0) -> Double { Double(kv[k] ?? "") ?? d }

        var s = PerfSnapshot()
        s.cpuOverall = dbl("CPU_PCT", -1)
        for n in 0..<4 {
            let v = dbl("CPU\(n)_PCT", -1)
            if v >= 0 { s.cores.append(v) }
        }
        let memTotal = i("MEM_TOTAL_KB")
        let memAvail = Int(kv["MEM_AVAIL_KB"] ?? kv["MEM_FREE_KB"] ?? "0") ?? 0
        if memTotal > 0 { s.memUsedMB = (memTotal - memAvail) / 1024; s.memTotalMB = memTotal / 1024 }

        s.ssd1Total = i("DISK_TOTAL_MB"); s.ssd1Used = s.ssd1Total - i("DISK_FREE_MB")
        s.ssd2Total = i("RW2_TOTAL_MB"); s.ssd2Used = s.ssd2Total - i("RW2_FREE_MB")

        let usbCount = i("USB_COUNT")
        for n in 0..<2 {
            let total = i("USB\(n)_TOTAL_MB")
            if n < usbCount && total > 0 { s.usb.append((used: total - i("USB\(n)_FREE_MB"), total: total)) }
        }

        let up = i("UPTIME")
        let h = up / 3600, m = (up % 3600) / 60, sec = up % 60
        s.uptimeText = String(format: "%dh %02dm %02ds", h, m, sec)

        let modeNames = ["", "Setlist", "Combi", "Program", "Sequence", "Sampling", "Global", "Disk"]
        let mi = i("MODE", -1)
        s.modeText = (1...7).contains(mi) ? modeNames[mi] : (kv["MODE"] ?? "—")

        s.load = kv["LOAD"] ?? "—"
        s.temps = (1...3).map { kv["TEMP\($0)"].flatMap(Double.init) }
        s.fanText = (kv["FAN1_RPM"]).map { "\($0) RPM" } ?? "—"

        var audio: [String] = []
        if let sr = kv["AUDIO_SR"], !sr.isEmpty { audio.append("\(sr) Hz") }
        if let ch = kv["AUDIO_OUT_CH"], !ch.isEmpty { audio.append("\(ch)ch") }
        if let rto = kv["AUDIO_RTO"], rto == "0" || rto == "1" { audio.append(rto == "1" ? "Active" : "Idle") }
        s.audioText = audio.isEmpty ? "—" : audio.joined(separator: "  ")

        return s
    }
}
