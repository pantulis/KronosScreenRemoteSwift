import SwiftUI

/// Dual-pane FTP file manager window — port of file_manager.py `FileManagerWindow`.
/// Left = local filesystem, right = Kronos FTP. Navigation via Up/Open buttons (and
/// double-click); transfers and mutations via the per-pane action rows.
struct FileManagerView: View {
    @StateObject private var model = FileManagerModel()

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                localPane
                remotePane
            }
            Divider()
            HStack(spacing: 8) {
                if model.busy { ProgressView().controlSize(.small) }
                Text(model.status).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 10).frame(height: 24)
        }
        .frame(minWidth: 860, minHeight: 480)
        .onAppear { model.connectRemote() }
    }

    // MARK: Local pane

    private var localPane: some View {
        VStack(spacing: 4) {
            HStack {
                Button { model.localUp() } label: { Image(systemName: "arrow.up") }
                Text(model.localURL.path).lineLimit(1).truncationMode(.head)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button { model.newLocalFolder() } label: { Image(systemName: "folder.badge.plus") }
                Button { model.refreshLocal() } label: { Image(systemName: "arrow.clockwise") }
            }
            Table(model.localItems, selection: $model.localSelection) {
                TableColumn("Name") { item in
                    Label(item.name, systemImage: item.isDir ? "folder.fill" : "doc")
                        .lineLimit(1)
                }
                TableColumn("Size") { Text($0.sizeText).font(.system(size: 11)) }
                TableColumn("Modified") { Text($0.dateText).font(.system(size: 11)) }
            }
            .contextMenu(forSelectionType: URL.self) { _ in
                Button("Open") { openLocal() }
            } primaryAction: { _ in openLocal() }

            HStack {
                Button("Open") { openLocal() }
                Button("Rename") { model.renameLocalSelection() }.disabled(model.localSelection.count != 1)
                Button("Trash") { model.deleteLocalSelection() }.disabled(model.localSelection.isEmpty)
                Spacer()
                Button { model.uploadSelection() } label: { Label("Upload", systemImage: "arrow.right") }
                    .disabled(model.localSelection.isEmpty)
            }
        }
        .padding(8)
        .frame(minWidth: 380)
    }

    // MARK: Remote pane

    private var remotePane: some View {
        VStack(spacing: 4) {
            HStack {
                Button { model.remoteUp() } label: { Image(systemName: "arrow.up") }
                Text("Kronos: \(model.remotePath)").lineLimit(1).truncationMode(.head)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button { model.newRemoteFolder() } label: { Image(systemName: "folder.badge.plus") }
                Button { model.refreshRemote() } label: { Image(systemName: "arrow.clockwise") }
            }
            Table(model.remoteItems, selection: $model.remoteSelection) {
                TableColumn("Name") { item in
                    Label(item.name, systemImage: item.isDirectory ? "folder.fill" : "doc")
                        .lineLimit(1)
                }
                TableColumn("Size") { Text($0.sizeText).font(.system(size: 11)) }
                TableColumn("Modified") { Text($0.dateText).font(.system(size: 11)) }
            }
            .contextMenu(forSelectionType: String.self) { _ in
                Button("Open") { openRemote() }
            } primaryAction: { _ in openRemote() }

            HStack {
                Button { model.downloadSelection() } label: { Label("Download", systemImage: "arrow.left") }
                    .disabled(model.remoteSelection.isEmpty)
                Spacer()
                Button("Open") { openRemote() }
                Button("Rename") { model.renameRemoteSelection() }.disabled(model.remoteSelection.count != 1)
                Button("Delete") { model.deleteRemoteSelection() }.disabled(model.remoteSelection.isEmpty)
            }
        }
        .padding(8)
        .frame(minWidth: 380)
    }

    private func openLocal() {
        if let sel = model.localSelection.first,
           let item = model.localItems.first(where: { $0.url == sel }) {
            model.openLocal(item)
        }
    }

    private func openRemote() {
        if let sel = model.remoteSelection.first,
           let item = model.remoteItems.first(where: { $0.fullPath == sel }) {
            model.openRemote(item)
        }
    }
}
