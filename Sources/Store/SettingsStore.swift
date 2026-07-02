import Foundation

/// JSON persistence for `AppSettings` — the macOS-native replacement for storage.py.
///
/// Config lives in `~/Library/Application Support/KronosScreenRemote/settings.json`
/// (the macOS convention), rather than next to the executable as the Python app did.
/// JSON field names match the Python schema so files remain mutually readable.
final class SettingsStore {
    static let shared = SettingsStore()

    private let fm = FileManager.default
    private let dir: URL
    private let fileURL: URL

    private(set) var settings: AppSettings

    private init() {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        dir = base.appendingPathComponent("KronosScreenRemote", isDirectory: true)
        fileURL = dir.appendingPathComponent("settings.json")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        settings = Self.load(from: fileURL) ?? AppSettings()
    }

    private static func load(from url: URL) -> AppSettings? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        // Tolerate a partial/legacy file: decode into defaults where keys are missing.
        return try? dec.decode(AppSettings.self, from: data)
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(settings) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// Mutate settings and persist in one call.
    func update(_ mutate: (inout AppSettings) -> Void) {
        mutate(&settings)
        save()
    }

    /// Record a host at the front of the most-recently-used list (capped at 10).
    func noteRecentHost(_ host: String) {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { return }
        update { s in
            var list = s.recent_hosts.filter { $0 != h }
            list.insert(h, at: 0)
            s.recent_hosts = Array(list.prefix(10))
        }
    }

    var configDirectory: URL { dir }
}
