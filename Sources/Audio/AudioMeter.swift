import AVFoundation
import CoreAudio
import Combine

/// Real-time L/R audio metering — port of vu_meter.py (`AudioCapture` + the metering half of
/// `VuMeterWidget`). Captures from a selected input device via `AVAudioEngine`, computes per
/// channel RMS→dBFS, and advances level/peak/clip on a display timer with the Python's decay
/// and peak-hold constants. `VuMeterView` observes the published levels.
@MainActor
final class AudioMeter: ObservableObject {
    struct Device: Identifiable, Hashable { let id: AudioDeviceID; let name: String }

    // Metering constants (vu_meter.py:21-29). nonisolated so the pure math below is clean.
    nonisolated static let minDB = -60.0
    nonisolated static let maxDB = 0.0
    nonisolated static let yellowDB = -12.0
    nonisolated static let redDB = -6.0
    nonisolated static let inputTrim = 0.0     // CoreAudio: re-tuned from the WASAPI +7.5 dB
    nonisolated static let decayRate = 22.0    // dB/s
    nonisolated static let peakHold = 1.5      // s
    nonisolated static let peakDecay = 3.5     // dB/s

    @Published private(set) var levelL = minDB
    @Published private(set) var levelR = minDB
    @Published private(set) var peakL = minDB
    @Published private(set) var peakR = minDB
    @Published private(set) var clipL = false
    @Published private(set) var clipR = false
    @Published private(set) var running = false
    @Published var selectedDevice: AudioDeviceID?

    private let engine = AVAudioEngine()
    private var rawL = minDB, rawR = minDB
    private var holdL = 0.0, holdR = 0.0
    private var displayTimer: Timer?
    private var lastTick = CFAbsoluteTimeGetCurrent()

    // MARK: Device enumeration (CoreAudio)

    nonisolated static func inputDevices() -> [Device] {
        var size = UInt32(0)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.compactMap { id -> Device? in
            guard inputChannelCount(id) > 0 else { return nil }
            return Device(id: id, name: deviceName(id))
        }
    }

    nonisolated private static func inputChannelCount(_ id: AudioDeviceID) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let bl = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { bl.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, bl) == noErr else { return 0 }
        let abl = UnsafeMutableAudioBufferListPointer(bl.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    nonisolated private static func deviceName(_ id: AudioDeviceID) -> String {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr else { return "Device \(id)" }
        return name as String
    }

    // MARK: Capture lifecycle

    func start(device: AudioDeviceID?) {
        stop()
        selectedDevice = device
        // Point the input AUHAL at the chosen device (default input if nil).
        if let device, let unit = engine.inputNode.audioUnit {
            var dev = device
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                 kAudioUnitScope_Global, 0, &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.channelCount > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let ch = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            let nc = Int(buffer.format.channelCount)
            let l = Self.dbfs(ch[0], n)
            let r = Self.dbfs(ch[min(1, nc - 1)], n)
            Task { @MainActor [weak self] in self?.rawL = l; self?.rawR = r }
        }
        do {
            try engine.start()
            running = true
            startDisplayTimer()
        } catch {
            running = false
        }
    }

    func stop() {
        displayTimer?.invalidate(); displayTimer = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        running = false
    }

    func resetClip() { clipL = false; clipR = false }

    // MARK: Metering math

    /// RMS→dBFS with the same 1e-12 epsilon as the Python.
    nonisolated static func dbfs(_ samples: UnsafePointer<Float>, _ n: Int) -> Double {
        guard n > 0 else { return minDB }
        var sum = 0.0
        for i in 0..<n { let v = Double(samples[i]); sum += v * v }
        let rms = (sum / Double(n) + 1e-12).squareRoot()
        return 20.0 * log10(rms)
    }

    /// Bar fill fraction — two-segment mapping (vu_meter.py `_db_to_frac`).
    nonisolated static func dbToFrac(_ db: Double) -> Double {
        if db <= minDB { return 0 }
        if db >= maxDB { return 1 }
        if db <= yellowDB { return 0.6 * (db - minDB) / (yellowDB - minDB) }
        return 0.6 + 0.4 * (db - yellowDB) / (maxDB - yellowDB)
    }

    private func startDisplayTimer() {
        lastTick = CFAbsoluteTimeGetCurrent()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        displayTimer = t
    }

    private func tick() {
        let now = CFAbsoluteTimeGetCurrent()
        let dt = min(0.1, now - lastTick)
        lastTick = now
        (levelL, peakL, holdL, clipL) = Self.advance(raw: rawL + Self.inputTrim, level: levelL, peak: peakL, hold: holdL, clip: clipL, dt: dt)
        (levelR, peakR, holdR, clipR) = Self.advance(raw: rawR + Self.inputTrim, level: levelR, peak: peakR, hold: holdR, clip: clipR, dt: dt)
    }

    private static func advance(raw: Double, level: Double, peak: Double, hold: Double, clip: Bool, dt: Double)
        -> (level: Double, peak: Double, hold: Double, clip: Bool) {
        var level = level, peak = peak, hold = hold, clip = clip
        level = raw >= level ? raw : max(raw, level - decayRate * dt)
        if raw >= peak { peak = raw; hold = peakHold }
        else { hold -= dt; if hold <= 0 { peak = max(level, peak - peakDecay * dt) } }
        if raw >= 0 { clip = true }
        return (level, peak, hold, clip)
    }
}
