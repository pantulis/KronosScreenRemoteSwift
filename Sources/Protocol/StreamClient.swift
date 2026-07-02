import Foundation
import Network

/// Connects to the Kronos stream port (default 7373), performs the KSCR handshake, and
/// delivers 8bpp palette-indexed frames. Port of stream_receiver.py `StreamReceiver`.
///
/// Pull mode: client sends 0xFF per frame; server responds with a frame.
/// Change mode: server pushes frames whenever the display changes.
///
/// The receive loop runs on a dedicated background thread using blocking-style reads over
/// `NWConnection`. Callbacks (`onFrame`, `onDisconnected`) are invoked on that thread — the
/// caller is responsible for hopping to the main actor.
final class StreamClient {
    enum StreamError: Error, CustomStringConvertible {
        case connectTimeout
        case invalidResponse
        case authRejected          // status 0x01
        case userNotFound          // status 0x02
        case handshakeRejected(UInt8)
        case truncated
        case cancelled

        var description: String {
            switch self {
            case .connectTimeout: return "Connection timed out."
            case .invalidResponse: return "Invalid response from daemon."
            case .authRejected: return "FTP authentication rejected by Kronos daemon."
            case .userNotFound: return "Kronos could not look up credentials — user not found."
            case .handshakeRejected(let s): return String(format: "Handshake rejected by daemon (status 0x%02X)", s)
            case .truncated: return "Handshake payload truncated."
            case .cancelled: return "Stream cancelled."
            }
        }
    }

    // Protocol constants
    private static let magic: [UInt8] = Array("KSCR".utf8)
    static let modePull: UInt8 = 0x01
    static let modeChange: UInt8 = 0x02

    // Configuration
    private let host: String
    private let port: UInt16
    private let mode: UInt8
    private let fps: Int
    private let username: String
    private let password: String

    // Handshake results
    private(set) var width = 800
    private(set) var height = 600
    private(set) var palette: [PaletteEntry] = []

    // Callbacks (invoked on the receive thread)
    var onFrame: (([UInt8]) -> Void)?
    var onDisconnected: (() -> Void)?

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "kscr.stream")
    private var worker: Thread?
    private var stopped = false

    init(host: String, port: UInt16, pullMode: Bool, fps: Int,
         username: String = "", password: String = "") {
        self.host = host
        self.port = port
        self.mode = pullMode ? Self.modePull : Self.modeChange
        self.fps = min(max(fps, 1), 15)
        self.username = username
        self.password = password

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        let params = NWParameters(tls: nil, tcp: tcp)
        self.connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port)!,
            using: params)
    }

    // MARK: Handshake (blocking, 10s timeout). Throws on failure.

    func connectAndHandshake() throws {
        let ready = DispatchSemaphore(value: 0)
        var readyError: Error?
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                ready.signal()
            case .failed(let err), .waiting(let err):
                readyError = err
                ready.signal()
            case .cancelled:
                readyError = StreamError.cancelled
                ready.signal()
            default:
                break
            }
        }
        connection.start(queue: queue)

        if ready.wait(timeout: .now() + 10) == .timedOut {
            connection.cancel()
            throw StreamError.connectTimeout
        }
        if let e = readyError { throw e }

        // HELLO: "KSCR" 0x02 mode fps ulen plen  user  pass
        var uBytes = Array(username.data(using: .ascii, allowLossyConversion: true) ?? Data())
        var pBytes = Array(password.data(using: .ascii, allowLossyConversion: true) ?? Data())
        if uBytes.count > 64 { uBytes = Array(uBytes.prefix(64)) }
        if pBytes.count > 128 { pBytes = Array(pBytes.prefix(128)) }
        var hello = Self.magic
        hello += [0x02, mode, UInt8(fps), UInt8(uBytes.count), UInt8(pBytes.count)]
        hello += uBytes
        hello += pBytes
        try sendBlocking(Data(hello))

        // Response header: "KSCR" + 1-byte status
        let hdr = try recvExactly(5)
        guard Array(hdr[0..<4]) == Self.magic else { throw StreamError.invalidResponse }
        switch hdr[4] {
        case 0x00: break
        case 0x01: throw StreamError.authRejected
        case 0x02: throw StreamError.userNotFound
        default: throw StreamError.handshakeRejected(hdr[4])
        }

        // Payload: w(2 LE) + h(2 LE) + palette(256*3)
        let payload = try recvExactly(2 + 2 + 256 * 3)
        width = Int(payload[0]) | (Int(payload[1]) << 8)
        height = Int(payload[2]) | (Int(payload[3]) << 8)
        var pal: [PaletteEntry] = []
        pal.reserveCapacity(256)
        for i in 0..<256 {
            let o = 4 + i * 3
            pal.append(PaletteEntry(r: payload[o], g: payload[o + 1], b: payload[o + 2]))
        }
        palette = pal
    }

    // MARK: Frame receive loop (runs on its own thread).

    func start() {
        let t = Thread { [weak self] in self?.runLoop() }
        t.name = "kscr.stream.loop"
        t.stackSize = 1 << 20
        worker = t
        t.start()
    }

    private func runLoop() {
        let frameSize = width * height
        var master = [UInt8](repeating: 0, count: frameSize)
        var rleScratch = [UInt8](repeating: 0, count: frameSize)
        let interval: TimeInterval = (mode == Self.modePull && fps > 0) ? 1.0 / Double(fps) : 0

        do {
            while !stopped {
                if mode == Self.modePull {
                    try sendBlocking(Data([0xFF]))
                }

                // 4-byte LE length header
                let hdr = try recvExactly(4)
                let length = Int(hdr[0]) | (Int(hdr[1]) << 8) | (Int(hdr[2]) << 16) | (Int(hdr[3]) << 24)

                if length == frameSize {
                    let data = try recvExactly(frameSize)
                    _ = master.withUnsafeMutableBytes { data.copyBytes(to: $0, count: frameSize) }
                    onFrame?(master)
                } else if length > 4 && length < frameSize {
                    let sub = try recvExactly(4)
                    let firstRow = Int(sub[0]) | (Int(sub[1]) << 8)
                    let rowCount = Int(sub[2]) | (Int(sub[3]) << 8)
                    let rleBytes = length - 4
                    let rawBytes = rowCount * width
                    if rawBytes > frameSize || firstRow + rowCount > height {
                        break   // overflow — bail like the Python
                    }
                    let rle = try recvExactly(rleBytes)
                    _ = rleScratch.withUnsafeMutableBytes { rle.copyBytes(to: $0, count: rleBytes) }
                    let off = firstRow * width
                    let got = PackBits.expand(rleScratch, srcLen: rleBytes,
                                              into: &master, dstOffset: off, dstLen: rawBytes)
                    if got != rawBytes { break }
                    onFrame?(master)
                } else {
                    // Unknown packet — drain and skip.
                    _ = try recvExactly(length)
                }

                if mode == Self.modePull && interval > 0 {
                    Thread.sleep(forTimeInterval: interval)
                }
            }
        } catch {
            // Fall through to disconnect notification.
        }

        connection.cancel()
        if !stopped { onDisconnected?() }
    }

    func stop() {
        stopped = true
        connection.cancel()
    }

    // MARK: Blocking I/O helpers over NWConnection

    private func sendBlocking(_ data: Data) throws {
        let sem = DispatchSemaphore(value: 0)
        var sendErr: Error?
        connection.send(content: data, completion: .contentProcessed { err in
            sendErr = err
            sem.signal()
        })
        sem.wait()
        if let e = sendErr { throw e }
    }

    /// Receive exactly `n` bytes, accumulating across multiple reads. Throws on EOF/error.
    private func recvExactly(_ n: Int) throws -> [UInt8] {
        if n == 0 { return [] }
        var out = [UInt8]()
        out.reserveCapacity(n)
        while out.count < n {
            let remaining = n - out.count
            let sem = DispatchSemaphore(value: 0)
            var chunk: Data?
            var recvErr: Error?
            var isEOF = false
            connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) {
                content, _, complete, err in
                chunk = content
                recvErr = err
                if complete && (content == nil || content!.isEmpty) { isEOF = true }
                sem.signal()
            }
            sem.wait()
            if let e = recvErr { throw e }
            if let c = chunk, !c.isEmpty {
                out.append(contentsOf: c)
            }
            if isEOF && out.count < n { throw StreamError.truncated }
            if chunk == nil && recvErr == nil { throw StreamError.truncated }
        }
        return out
    }
}
