import Foundation
import Network

/// One remote file/directory entry — port of file_manager.py `FileEntry`.
struct FileEntry: Identifiable, Hashable {
    let name: String
    let fullPath: String
    let isDirectory: Bool
    let size: Int
    let modified: Date?
    var id: String { fullPath }

    var sizeText: String {
        if isDirectory { return "<DIR>" }
        if size < 1024 { return "\(size) B" }
        if size < 1_048_576 { return "\(size / 1024) KB" }
        return "\(size / 1_048_576) MB"
    }
}

/// Minimal FTP client (passive mode, binary) over `Network.framework`.
///
/// Foundation has no FTP client, so this reimplements the subset file_manager.py used via
/// `ftplib`: LOGIN, MLSD (with a LIST fallback), RETR, STOR, DELE, RMD (recursive), MKD,
/// RNFR/RNTO, and existence checks. All methods are blocking and must be called off the main
/// thread. Not thread-safe: use one instance per worker queue.
final class FTPClient {
    enum FTPError: Error, CustomStringConvertible {
        case connect(String)
        case login(String)
        case command(String)
        case passive
        case data(String)
        case notConnected
        var description: String {
            switch self {
            case .connect(let m): return "FTP connect failed: \(m)"
            case .login(let m): return "FTP login failed: \(m)"
            case .command(let m): return "FTP error: \(m)"
            case .passive: return "FTP passive-mode negotiation failed."
            case .data(let m): return "FTP data transfer failed: \(m)"
            case .notConnected: return "FTP not connected."
            }
        }
    }

    private let host: String
    private let port: UInt16
    private let user: String
    private let pass: String

    private var control: NWConnection?
    private var inBuffer = Data()
    private let queue = DispatchQueue(label: "ftp.control")

    init(host: String, port: UInt16, user: String, pass: String) {
        self.host = host
        self.port = port
        self.user = user
        self.pass = pass
    }

    // MARK: Connection lifecycle

    func connect() throws {
        let conn = makeConnection(host: host, port: port)
        try startBlocking(conn)
        control = conn
        inBuffer.removeAll(keepingCapacity: true)

        let greeting = try readResponse()
        guard greeting.code == 220 else { throw FTPError.connect(greeting.text) }
        let u = try command("USER \(user)")
        guard u.code == 331 || u.code == 230 else { throw FTPError.login(u.text) }
        if u.code == 331 {
            let p = try command("PASS \(pass)")
            guard p.code == 230 else { throw FTPError.login(p.text) }
        }
        _ = try? command("TYPE I")
    }

    func disconnect() {
        if let c = control { _ = try? command("QUIT"); c.cancel() }
        control = nil
    }

    private func ensureConnected() throws {
        if control == nil { try connect(); return }
        // Cheap liveness probe; reconnect on failure.
        if (try? command("NOOP")) == nil { try connect() }
    }

    // MARK: Directory listing (MLSD, LIST fallback)

    func list(_ path: String) throws -> [FileEntry] {
        try ensureConnected()
        if let entries = try? mlsd(path) { return entries }
        return try listFallback(path)
    }

    /// Split raw transfer bytes into lines on LF, trimming trailing CR. (A String split on
    /// "\n"/"\r" is wrong here — Swift treats "\r\n" as one grapheme cluster.)
    private func lines(_ data: Data) -> [String] {
        data.split(separator: 0x0A, omittingEmptySubsequences: true).map { seg in
            var s = seg
            if s.last == 0x0D { s = s.dropLast() }
            return String(decoding: s, as: UTF8.self)
        }
    }

    private func mlsd(_ path: String) throws -> [FileEntry] {
        let data = try dataCommand("MLSD \(path)")
        var out: [FileEntry] = []
        for line in lines(data) {
            guard let sp = line.firstIndex(of: " ") else { continue }
            let factsStr = line[..<sp]
            let name = String(line[line.index(after: sp)...])
            if name == "." || name == ".." || name.isEmpty { continue }
            var isDir = false, size = 0
            var modified: Date?
            for fact in factsStr.split(separator: ";") {
                let kv = fact.split(separator: "=", maxSplits: 1)
                guard kv.count == 2 else { continue }
                let key = kv[0].lowercased(), val = String(kv[1])
                switch key {
                case "type": isDir = val.hasPrefix("dir")
                case "size": size = Int(val) ?? 0
                case "modify": modified = Self.parseModify(val)
                default: break
                }
            }
            out.append(FileEntry(name: name, fullPath: joinPath(path, name),
                                 isDirectory: isDir, size: isDir ? 0 : size, modified: modified))
        }
        return out
    }

    private func listFallback(_ path: String) throws -> [FileEntry] {
        let data = try dataCommand("LIST \(path)")
        var out: [FileEntry] = []
        for line in lines(data) {
            // Unix long listing: perms links owner group size mon day time name (split max 9).
            let parts = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: true)
            guard parts.count >= 9 else { continue }
            let name = String(parts[8])
            if name == "." || name == ".." { continue }
            let isDir = line.hasPrefix("d")
            let size = isDir ? 0 : (Int(parts[4]) ?? 0)
            out.append(FileEntry(name: name, fullPath: joinPath(path, name),
                                 isDirectory: isDir, size: size, modified: nil))
        }
        return out
    }

    // MARK: Transfers

    func download(remote: String, toLocal localURL: URL) throws {
        try ensureConnected()
        let data = try dataCommand("RETR \(remote)")
        try data.write(to: localURL)
    }

    func upload(localURL: URL, remote: String) throws {
        try ensureConnected()
        let data = try Data(contentsOf: localURL)
        try dataSend("STOR \(remote)", payload: data)
    }

    // MARK: Mutations

    func deleteFile(_ path: String) throws {
        try ensureConnected()
        let r = try command("DELE \(path)")
        guard (200..<300).contains(r.code) else { throw FTPError.command(r.text) }
    }

    func deleteDirectory(_ path: String) throws {
        try ensureConnected()
        for e in try list(path) {
            if e.isDirectory { try deleteDirectory(e.fullPath) } else { try deleteFile(e.fullPath) }
        }
        let r = try command("RMD \(path)")
        guard (200..<300).contains(r.code) else { throw FTPError.command(r.text) }
    }

    func makeDirectory(_ path: String) throws {
        try ensureConnected()
        let r = try command("MKD \(path)")
        guard (200..<300).contains(r.code) else { throw FTPError.command(r.text) }
    }

    func rename(_ old: String, to new: String) throws {
        try ensureConnected()
        let r1 = try command("RNFR \(old)")
        guard r1.code == 350 else { throw FTPError.command(r1.text) }
        let r2 = try command("RNTO \(new)")
        guard (200..<300).contains(r2.code) else { throw FTPError.command(r2.text) }
    }

    func exists(_ path: String) -> Bool {
        let parent = Self.parentPath(path)
        let name = (path as NSString).lastPathComponent
        return ((try? list(parent)) ?? []).contains { $0.name == name }
    }

    // MARK: Command / response plumbing

    private struct Response { let code: Int; let text: String }

    @discardableResult
    private func command(_ cmd: String) throws -> Response {
        guard let c = control else { throw FTPError.notConnected }
        try sendBlocking(c, Data((cmd + "\r\n").utf8))
        return try readResponse()
    }

    /// Read a full FTP reply (handles multi-line "NNN-" continuations).
    private func readResponse() throws -> Response {
        let first = try readLine()
        guard first.count >= 4, let code = Int(first.prefix(3)) else {
            throw FTPError.command(first)
        }
        // Multi-line if the 4th char is '-': read until a line begins with "NNN ".
        if first[first.index(first.startIndex, offsetBy: 3)] == "-" {
            let terminator = String(format: "%03d ", code)
            while true {
                let line = try readLine()
                if line.hasPrefix(terminator) { break }
            }
        }
        return Response(code: code, text: first)
    }

    /// A command whose reply data comes back over a passive data connection (MLSD/LIST/RETR).
    private func dataCommand(_ cmd: String) throws -> Data {
        let dataConn = try openPassive()
        let pre = try command(cmd)
        guard pre.code == 150 || pre.code == 125 else {
            dataConn.cancel()
            throw FTPError.data(pre.text)
        }
        let payload = try readAll(dataConn)
        dataConn.cancel()
        let done = try readResponse()
        guard (200..<300).contains(done.code) else { throw FTPError.data(done.text) }
        return payload
    }

    /// A command that streams payload out over a passive data connection (STOR).
    private func dataSend(_ cmd: String, payload: Data) throws {
        let dataConn = try openPassive()
        let pre = try command(cmd)
        guard pre.code == 150 || pre.code == 125 else {
            dataConn.cancel()
            throw FTPError.data(pre.text)
        }
        try sendBlocking(dataConn, payload)
        dataConn.cancel()   // EOF signals end of file to the server
        let done = try readResponse()
        guard (200..<300).contains(done.code) else { throw FTPError.data(done.text) }
    }

    /// PASV → parse (h1,h2,h3,h4,p1,p2) → open data connection.
    private func openPassive() throws -> NWConnection {
        let r = try command("PASV")
        guard r.code == 227,
              let open = r.text.firstIndex(of: "("),
              let close = r.text.firstIndex(of: ")") else { throw FTPError.passive }
        let nums = r.text[r.text.index(after: open)..<close].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard nums.count == 6 else { throw FTPError.passive }
        let dataHost = "\(nums[0]).\(nums[1]).\(nums[2]).\(nums[3])"
        let dataPort = UInt16(nums[4] * 256 + nums[5])
        let conn = makeConnection(host: dataHost, port: dataPort)
        try startBlocking(conn)
        return conn
    }

    // MARK: Low-level NWConnection helpers

    private func makeConnection(host: String, port: UInt16) -> NWConnection {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        return NWConnection(host: NWEndpoint.Host(host),
                            port: NWEndpoint.Port(rawValue: port)!,
                            using: NWParameters(tls: nil, tcp: tcp))
    }

    private func startBlocking(_ conn: NWConnection) throws {
        let sem = DispatchSemaphore(value: 0)
        var err: Error?
        conn.stateUpdateHandler = { st in
            switch st {
            case .ready: sem.signal()
            case .failed(let e): err = e; sem.signal()
            case .cancelled: err = FTPError.connect("cancelled"); sem.signal()
            default: break
            }
        }
        conn.start(queue: queue)
        if sem.wait(timeout: .now() + 10) == .timedOut { conn.cancel(); throw FTPError.connect("timeout") }
        if let err { throw err }
    }

    private func sendBlocking(_ conn: NWConnection, _ data: Data) throws {
        let sem = DispatchSemaphore(value: 0)
        var err: Error?
        conn.send(content: data, completion: .contentProcessed { e in err = e; sem.signal() })
        sem.wait()
        if let err { throw err }
    }

    /// Read one CRLF-terminated line from the control connection.
    private func readLine() throws -> String {
        while true {
            if let nl = inBuffer.firstIndex(of: 0x0A) {
                let lineData = inBuffer[inBuffer.startIndex..<nl]
                inBuffer.removeSubrange(inBuffer.startIndex...nl)
                var s = String(decoding: lineData, as: UTF8.self)
                if s.hasSuffix("\r") { s.removeLast() }
                return s
            }
            guard let chunk = try receiveSome(control), !chunk.isEmpty else {
                throw FTPError.command("connection closed")
            }
            inBuffer.append(chunk)
        }
    }

    /// Read a passive data connection to EOF. A receive error here means the server closed
    /// the data socket (some servers RST/FIN abruptly) — that's normal end-of-data; the
    /// control channel's 2xx reply is what actually confirms success.
    private func readAll(_ conn: NWConnection) throws -> Data {
        var out = Data()
        while true {
            let chunk: Data?
            do { chunk = try receiveSome(conn) } catch { break }
            guard let c = chunk, !c.isEmpty else { break }
            out.append(c)
        }
        return out
    }

    private func receiveSome(_ conn: NWConnection?) throws -> Data? {
        guard let conn else { throw FTPError.notConnected }
        let sem = DispatchSemaphore(value: 0)
        var data: Data?
        var err: Error?
        var eof = false
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { content, _, complete, e in
            data = content; err = e
            if complete && (content == nil || content!.isEmpty) { eof = true }
            sem.signal()
        }
        sem.wait()
        if let err { throw err }
        if eof && (data == nil || data!.isEmpty) { return Data() }
        return data ?? Data()
    }

    // MARK: Path / date helpers

    private func joinPath(_ dir: String, _ name: String) -> String {
        dir == "/" ? "/\(name)" : "\(dir.hasSuffix("/") ? String(dir.dropLast()) : dir)/\(name)"
    }

    static func parentPath(_ path: String) -> String {
        var clean = path
        if clean.hasSuffix("/") { clean.removeLast() }
        guard let idx = clean.lastIndex(of: "/") else { return "/" }
        return idx == clean.startIndex ? "/" : String(clean[clean.startIndex..<idx])
    }

    private static func parseModify(_ s: String) -> Date? {
        guard s.count >= 14 else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMddHHmmss"
        f.timeZone = TimeZone(identifier: "UTC")
        return f.date(from: String(s.prefix(14)))
    }
}
