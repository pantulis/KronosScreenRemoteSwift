import Foundation
import Network

/// Persistent TCP connection to the Kronos control port (default 7374).
/// Port of ctrl_client.py `CtrlClient`.
///
/// Commands are queued and sent on a background serial queue. `TOUCH_MOVE` commands are
/// coalesced so only the latest pending position is sent. STATE / SYSINFO / VERSION queries
/// use short-lived one-shot connections that omit the `CTRL_PERSIST` prefix.
final class ControlClient {
    static let shared = ControlClient()

    private static let persistHeader = "CTRL_PERSIST\n"

    private var host: String?
    private var port: UInt16 = 7374

    private let workQueue = DispatchQueue(label: "kscr.ctrl.work")   // serial command pump
    private let netQueue = DispatchQueue(label: "kscr.ctrl.net")     // NWConnection callbacks
    private let lock = NSLock()

    private var connection: NWConnection?
    private var pendingMove: String?

    private init() {}

    // MARK: Public API

    /// Send a command (mirrors CtrlClient.send). TOUCH_MOVE is coalesced; other commands
    /// flush any pending move first to preserve ordering.
    func send(host: String, port: UInt16, _ cmd: String) {
        self.host = host
        self.port = port

        if cmd.hasPrefix("TOUCH_MOVE ") {
            lock.lock(); pendingMove = cmd; lock.unlock()
            workQueue.async { [weak self] in self?.flushMove() }
        } else {
            lock.lock(); let pm = pendingMove; pendingMove = nil; lock.unlock()
            workQueue.async { [weak self] in
                if let pm { self?.sendOne(pm) }
                self?.sendOne(cmd)
            }
        }
    }

    /// Drop the persistent connection (e.g. on host change / reconnect).
    func reset() {
        lock.lock()
        let c = connection
        connection = nil
        lock.unlock()
        c?.cancel()
    }

    private func flushMove() {
        lock.lock(); let cmd = pendingMove; pendingMove = nil; lock.unlock()
        if let cmd { sendOne(cmd) }
    }

    // MARK: Command pump

    private func sendOne(_ cmd: String) {
        guard let host else { return }
        let data = Data((cmd + "\n").utf8)

        lock.lock(); let existing = connection; lock.unlock()
        if let existing {
            existing.send(content: data, completion: .contentProcessed { [weak self] err in
                if err != nil { self?.dropSocket(existing) }
            })
            return
        }

        if let fresh = connectPersistent(host: host, port: port) {
            fresh.send(content: data, completion: .contentProcessed { [weak self] err in
                if err != nil { self?.dropSocket(fresh) }
            })
        }
    }

    private func connectPersistent(host: String, port: UInt16) -> NWConnection? {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let conn = NWConnection(host: NWEndpoint.Host(host),
                                port: NWEndpoint.Port(rawValue: port)!,
                                using: NWParameters(tls: nil, tcp: tcp))

        let ready = DispatchSemaphore(value: 0)
        var ok = false
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready: ok = true; ready.signal()
            case .failed, .cancelled: ok = false; ready.signal()
            default: break
            }
        }
        conn.start(queue: netQueue)
        if ready.wait(timeout: .now() + 2) == .timedOut || !ok {
            conn.cancel()
            return nil
        }

        // Send the persistent header, then start draining OK acks.
        conn.send(content: Data(Self.persistHeader.utf8), completion: .idempotent)
        lock.lock(); connection = conn; lock.unlock()
        drainLoop(conn)
        return conn
    }

    /// Continuously discard the server's `OK\n` responses so its send buffer never fills.
    private func drainLoop(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 256) { [weak self] _, _, complete, err in
            if err != nil || complete {
                self?.dropSocket(conn)
                return
            }
            self?.drainLoop(conn)
        }
    }

    private func dropSocket(_ conn: NWConnection) {
        lock.lock()
        if connection === conn { connection = nil }
        lock.unlock()
        conn.cancel()
    }

    // MARK: One-shot queries (no CTRL_PERSIST)

    /// Send a command on a short-lived connection and return the trimmed single-line reply.
    func query(host: String, port: UInt16, _ cmd: String, timeoutMs: Int = 2000) -> String? {
        oneShot(host: host, port: port, cmd: cmd, timeoutMs: timeoutMs, multiline: false)
    }

    /// Send a command and read a multi-line reply terminated by an `OK` line (used for SYSINFO).
    func queryMulti(host: String, port: UInt16, _ cmd: String, timeoutMs: Int = 5000) -> String? {
        oneShot(host: host, port: port, cmd: cmd, timeoutMs: timeoutMs, multiline: true)
    }

    private func oneShot(host: String, port: UInt16, cmd: String, timeoutMs: Int, multiline: Bool) -> String? {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let conn = NWConnection(host: NWEndpoint.Host(host),
                                port: NWEndpoint.Port(rawValue: port)!,
                                using: NWParameters(tls: nil, tcp: tcp))
        let deadline = DispatchTime.now() + .milliseconds(timeoutMs)
        let ready = DispatchSemaphore(value: 0)
        var ok = false
        conn.stateUpdateHandler = { st in
            switch st {
            case .ready: ok = true; ready.signal()
            case .failed, .cancelled: ok = false; ready.signal()
            default: break
            }
        }
        conn.start(queue: netQueue)
        if ready.wait(timeout: deadline) == .timedOut || !ok { conn.cancel(); return nil }

        conn.send(content: Data((cmd + "\n").utf8), completion: .idempotent)

        var buf = Data()
        let done = DispatchSemaphore(value: 0)
        func readMore() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { content, _, complete, err in
                if let content { buf.append(content) }
                let text = String(decoding: buf, as: UTF8.self)
                let finishedMulti = multiline &&
                    (text.hasSuffix("OK") || text.hasSuffix("OK\n") || text.contains("\nOK\n") || buf.count > 65536)
                if err != nil || complete || (!multiline && !buf.isEmpty) || finishedMulti {
                    done.signal()
                    return
                }
                readMore()
            }
        }
        readMore()
        _ = done.wait(timeout: deadline)
        conn.cancel()
        if buf.isEmpty { return nil }
        return String(decoding: buf, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
