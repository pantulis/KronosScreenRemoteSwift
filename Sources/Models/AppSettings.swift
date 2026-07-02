import Foundation

/// Recorded keyboard macro (port of app_settings.py `MacroDef`). Full editor lands in Phase 8.
struct MacroDef: Codable, Equatable {
    var description: String = ""
    var trigger_key: Int = 0
    var trigger_mods: Int = 0
    var step_delay_ms: Int = 100
    var steps: [String] = []
}

/// Host-key → Linux-raw-keycode override (port of app_settings.py `RawKeyMap`). Editor in Phase 8.
struct RawKeyMap: Codable, Equatable {
    var label: String = ""
    var host_key: Int = 0
    var host_mods: Int = 0
    var raw_code: Int = 0
    var send_shift: Bool = false
}

/// Persisted application settings — port of app_settings.py `AppSettings`.
/// JSON field names are kept identical to the Python `settings.json` schema so the two
/// apps' config files stay mutually readable.
struct AppSettings: Codable, Equatable {
    // Connection
    var kronos_host: String = ""
    var stream_port: Int = 7373
    var ctrl_port: Int = 7374

    // Streaming
    var pull_mode: Bool = false
    var max_fps: Int = 15

    // General
    var prompt_before_quitting: Bool = true
    var hide_data_input: Bool = false
    var hide_value_input: Bool = false
    var screenshot_dir: String = ""

    // FTP authentication (required by the stream daemon handshake)
    var ftp_username: String = ""
    var ftp_password: String = ""
    var ftp_port: Int = 21

    // VGA output
    var vga_mirror_enabled: Bool = false
    var screensaver_timeout: Int = 300

    // UI layout
    var layout_preset: String = "Full"
    var focused_data_expanded: Bool = false
    var focused_value_expanded: Bool = false

    // Boot screen
    var boot_screen_threshold: Int = 60
    var disable_boot_screen: Bool = false

    // View
    var zoom_default_level: Double = 2.5
    var zoom_window_size: Double = 1.0

    // Debug
    var debug_logging: Bool = false

    // Misc
    var always_on_top: Bool = false
    var recent_hosts: [String] = []
    var keybinds: [String: String] = [:]
    var macros: [MacroDef] = []
    var raw_key_maps: [RawKeyMap] = []

    /// Clamp `max_fps` into the valid 1…15 range.
    var clampedFps: Int { max(1, min(15, max_fps)) }

    /// All fields default-initializable so a missing settings file yields sane defaults.
    init() {}
}
