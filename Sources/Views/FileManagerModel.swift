import SwiftUI
import AppKit

/// A local-filesystem row (left pane).
struct LocalItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let isDir: Bool
    let size: Int
    let modified: Date?
    var id: URL { url }
    var sizeText: String {
        if isDir { return "<DIR>" }
        if size < 1024 { return "\(size) B" }
        if size < 1_048_576 { return "\(size / 1024) KB" }
        return "\(size / 1_048_576) MB"
    }
}

extension FileEntry {
    var dateText: String { FileManagerModel.df.string(from: modified ?? Date(timeIntervalSince1970: 0)) }
}
extension LocalItem {
    var dateText: String { modified.map { FileManagerModel.df.string(from: $0) } ?? "" }
}

/// Backing model for the dual-pane FTP file manager — port of file_manager.py
/// `FileManagerWindow`. Left pane = local filesystem, right = Kronos FTP. FTP work runs on a
/// serial background queue; results publish on the main actor.
@MainActor
final class FileManagerModel: ObservableObject {
    static let df: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; return f
    }()

    // Local pane
    @Published var localURL: URL
    @Published var localItems: [LocalItem] = []
    @Published var localSelection: Set<URL> = []

    // Remote pane
    @Published var remotePath = "/"
    @Published var remoteItems: [FileEntry] = []
    @Published var remoteSelection: Set<String> = []

    @Published var status = "Not connected"
    @Published var busy = false

    private var ftp: FTPClient?
    private let ftpQueue = DispatchQueue(label: "ftp.worker")

    init() {
        localURL = FileManager.default.homeDirectoryForCurrentUser
        refreshLocal()
    }

    // MARK: Local pane

    func refreshLocal() {
        let url = localURL
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles])) ?? []
        var items = contents.map { u -> LocalItem in
            let v = try? u.resourceValues(forKeys: Set(keys))
            return LocalItem(url: u, name: u.lastPathComponent,
                             isDir: v?.isDirectory ?? false,
                             size: v?.fileSize ?? 0,
                             modified: v?.contentModificationDate)
        }
        items.sort { ($0.isDir ? 0 : 1, $0.name.lowercased()) < ($1.isDir ? 0 : 1, $1.name.lowercased()) }
        localItems = items
        localSelection = []
    }

    func openLocal(_ item: LocalItem) {
        guard item.isDir else { return }
        localURL = item.url
        refreshLocal()
    }

    func localUp() {
        let parent = localURL.deletingLastPathComponent()
        if parent != localURL { localURL = parent; refreshLocal() }
    }

    // MARK: Remote pane

    private func withFTP(_ label: String, _ work: @escaping (FTPClient) throws -> Void) {
        busy = true
        status = label
        ftpQueue.async { [weak self] in
            guard let self else { return }
            do {
                let client = try self.connectedClient()
                try work(client)
                Task { @MainActor in self.busy = false }
            } catch {
                let msg = (error as? FTPClient.FTPError)?.description ?? error.localizedDescription
                Task { @MainActor in self.status = msg; self.busy = false }
            }
        }
    }

    /// Must be called on ftpQueue.
    private func connectedClient() throws -> FTPClient {
        if let ftp { return ftp }
        let s = SettingsStore.shared.settings
        let c = FTPClient(host: s.kronos_host, port: UInt16(s.ftp_port),
                          user: s.ftp_username, pass: s.ftp_password)
        try c.connect()
        ftp = c
        return c
    }

    func connectRemote() { refreshRemote() }

    func refreshRemote() {
        let path = remotePath
        withFTP("Listing \(path)…") { [weak self] client in
            let entries = try client.list(path).sorted {
                ($0.isDirectory ? 0 : 1, $0.name.lowercased()) < ($1.isDirectory ? 0 : 1, $1.name.lowercased())
            }
            Task { @MainActor in
                self?.remoteItems = entries
                self?.remoteSelection = []
                self?.status = "\(entries.count) items in \(path)"
                if SettingsStore.shared.settings.debug_logging {
                    print("[filemanager] remote \(path): \(entries.count) items — \(entries.map { $0.name })")
                }
            }
        }
    }

    func openRemote(_ entry: FileEntry) {
        guard entry.isDirectory else { return }
        remotePath = entry.fullPath
        refreshRemote()
    }

    func remoteUp() {
        guard remotePath != "/" else { return }
        remotePath = FTPClient.parentPath(remotePath)
        refreshRemote()
    }

    // MARK: Transfers

    func uploadSelection() {
        let files = localItems.filter { localSelection.contains($0.url) && !$0.isDir }
        guard !files.isEmpty else { return }
        let dest = remotePath
        let existing = Set(remoteItems.map { $0.name })
        let conflicts = files.filter { existing.contains($0.name) }
        if !conflicts.isEmpty, !confirm("\(conflicts.count) file(s) already exist on the Kronos. Overwrite?") {
            return
        }
        withFTP("Uploading \(files.count) file(s)…") { [weak self] client in
            for f in files {
                try client.upload(localURL: f.url, remote: self!.remoteJoin(dest, f.name))
            }
            Task { @MainActor in self?.refreshRemote() }
        }
    }

    func downloadSelection() {
        let files = remoteItems.filter { remoteSelection.contains($0.fullPath) && !$0.isDirectory }
        guard !files.isEmpty else { return }
        let destDir = localURL
        let conflicts = files.filter { FileManager.default.fileExists(atPath: destDir.appendingPathComponent($0.name).path) }
        if !conflicts.isEmpty, !confirm("\(conflicts.count) file(s) already exist locally. Overwrite?") {
            return
        }
        withFTP("Downloading \(files.count) file(s)…") { [weak self] client in
            for f in files {
                let local = destDir.appendingPathComponent(f.name)
                try? FileManager.default.removeItem(at: local)
                try client.download(remote: f.fullPath, toLocal: local)
            }
            Task { @MainActor in self?.refreshLocal() }
        }
    }

    // MARK: Mutations

    func deleteRemoteSelection() {
        let items = remoteItems.filter { remoteSelection.contains($0.fullPath) }
        guard !items.isEmpty, confirm("Delete \(items.count) item(s) from the Kronos? This cannot be undone.") else { return }
        withFTP("Deleting…") { [weak self] client in
            for e in items {
                if e.isDirectory { try client.deleteDirectory(e.fullPath) } else { try client.deleteFile(e.fullPath) }
            }
            Task { @MainActor in self?.refreshRemote() }
        }
    }

    func deleteLocalSelection() {
        let items = localItems.filter { localSelection.contains($0.url) }
        guard !items.isEmpty, confirm("Move \(items.count) item(s) to the Trash?") else { return }
        for i in items { try? FileManager.default.trashItem(at: i.url, resultingItemURL: nil) }
        refreshLocal()
    }

    func newRemoteFolder() {
        guard let name = prompt("New folder name:", default: "New Folder"), !name.isEmpty else { return }
        let path = remoteJoin(remotePath, name)
        withFTP("Creating \(name)…") { [weak self] client in
            try client.makeDirectory(path)
            Task { @MainActor in self?.refreshRemote() }
        }
    }

    func newLocalFolder() {
        guard let name = prompt("New folder name:", default: "New Folder"), !name.isEmpty else { return }
        try? FileManager.default.createDirectory(at: localURL.appendingPathComponent(name), withIntermediateDirectories: true)
        refreshLocal()
    }

    func renameRemoteSelection() {
        guard let e = remoteItems.first(where: { remoteSelection.contains($0.fullPath) }) else { return }
        guard let name = prompt("Rename to:", default: e.name), !name.isEmpty, name != e.name else { return }
        let newPath = remoteJoin(FTPClient.parentPath(e.fullPath), name)
        withFTP("Renaming…") { [weak self] client in
            try client.rename(e.fullPath, to: newPath)
            Task { @MainActor in self?.refreshRemote() }
        }
    }

    func renameLocalSelection() {
        guard let i = localItems.first(where: { localSelection.contains($0.url) }) else { return }
        guard let name = prompt("Rename to:", default: i.name), !name.isEmpty, name != i.name else { return }
        try? FileManager.default.moveItem(at: i.url, to: i.url.deletingLastPathComponent().appendingPathComponent(name))
        refreshLocal()
    }

    // MARK: Helpers

    private func remoteJoin(_ dir: String, _ name: String) -> String {
        dir == "/" ? "/\(name)" : "\(dir)/\(name)"
    }

    private func confirm(_ message: String) -> Bool {
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    private func prompt(_ message: String, default def: String) -> String? {
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = def
        a.accessoryView = field
        let resp = a.runModal()
        return resp == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
