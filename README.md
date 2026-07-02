# Kronos ScreenRemote — native macOS (SwiftUI)

A native macOS client for remotely viewing and controlling a **Korg Kronos** synthesizer
over Ethernet. It streams the Kronos LCD in real time and forwards touch, button, wheel,
value-slider, and keyboard input back to the device.

This is a native SwiftUI/AppKit port of the PySide6 app
[`KronosScreenRemotePy`](../KronosScreenRemotePy) — no Python/Qt runtime required. It requires
the companion daemon running on the Kronos hardware.

## Status — MVP complete

| Area | State |
|---|---|
| KSCR stream handshake + frame decode (full-frame + PackBits dirty-rect) | ✅ |
| Live LCD rendering (8bpp palette → CGImage, aspect-lock letterbox) | ✅ |
| Connection lifecycle (auto-connect, reconnect, disconnect, FPS, mode poll) | ✅ |
| Touch injection (drag model, inverse calibration) | ✅ |
| Control surface (modes, numpad, EXIT/ENTER, Help/Compare, data wheel) | ✅ |
| Value slider (INC/DEC, 0–127, double-click center) | ✅ |
| Keyboard capture → KEY/BUTTON injection | ✅ |
| Settings (General/Connection/Streaming/View) + menus + layout presets | ✅ |
| FTP file manager (dual-pane: list/upload/download/rename/delete/mkdir) | ✅ |
| Calibration mesh editor, VU meter, perf monitor, macros | ⏳ later phases |

## Build & run

Requires Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`). The `.xcodeproj` is generated from `project.yml` and is
git-ignored.

```bash
xcodegen generate
xcodebuild -project KronosScreenRemote.xcodeproj -scheme KronosScreenRemote \
  -configuration Debug -derivedDataPath ./DerivedData build
open "DerivedData/Build/Products/Debug/KronosScreenRemote.app"
```

Run tests (offline unit tests; live hardware tests are opt-in via `KRONOS_HOST`):

```bash
xcodebuild -project KronosScreenRemote.xcodeproj -scheme KronosScreenRemote test
KRONOS_HOST=192.168.100.15 xcodebuild ... test   # exercises real hardware
```

Settings are stored at
`~/Library/Application Support/KronosScreenRemote/settings.json` (JSON schema-compatible
with the Python app).

## Architecture

```
Sources/
  App/       @main App, AppState (connection + input + UI actions), menus, resources
  Protocol/  StreamClient, ControlClient, PackBits, KeyMap, KeyboardCapture (pure Swift)
  Models/    AppSettings (Codable), PaletteEntry, CalMesh
  Store/     SettingsStore (JSON → Application Support)
  Views/     FrameView, FrameRenderer, ControlSurfaceView, ValueSliderView, StatusBar,
             SettingsView, MainView
Resources/   button art, boot/mode refs, cal_data.json, app icon (from the PySide6 app)
```

Networking uses `Network.framework` (`NWConnection`); the LCD is rendered via a
`CALayer`-backed `NSView` for smooth updates that bypass SwiftUI's per-frame diffing.
