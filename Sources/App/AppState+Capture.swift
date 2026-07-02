import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Screenshot / clipboard capture of the live LCD — port of the screenshot handlers in
/// main_window.py (_save_screenshot / _quick_save_screenshot / _copy_frame_to_clipboard /
/// _open_screenshots_folder), sourced from `latestImage`.
extension AppState {
    /// Screenshots folder: the configured dir, else Application Support/…/Screenshots.
    private var screenshotDir: URL {
        let s = settings.screenshot_dir.trimmingCharacters(in: .whitespaces)
        if !s.isEmpty { return URL(fileURLWithPath: s) }
        let dir = SettingsStore.shared.configDirectory.appendingPathComponent("Screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func timestampName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        return "kronos_\(f.string(from: Date())).png"
    }

    private func writePNG(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    func saveScreenshotAs() {
        guard let image = latestImage else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = timestampName()
        panel.directoryURL = screenshotDir
        if panel.runModal() == .OK, let url = panel.url {
            _ = writePNG(image, to: url)
        }
    }

    func quickSaveScreenshot() {
        guard let image = latestImage else { return }
        let url = screenshotDir.appendingPathComponent(timestampName())
        if writePNG(image, to: url) {
            telemetry.statusText = "Screenshot saved: \(url.lastPathComponent)"
        }
    }

    func copyFrameToClipboard() {
        guard let image = latestImage else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        let nsImage = NSImage(size: rep.size)
        nsImage.addRepresentation(rep)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([nsImage])
        telemetry.statusText = "Frame copied to clipboard"
    }

    func openScreenshotsFolder() {
        NSWorkspace.shared.open(screenshotDir)
    }

    /// Render the whole main-window content (LCD + panels + status bar + piano drawer) to a PNG
    /// via the app's own view hierarchy — no Screen Recording permission needed.
    func captureWindowScreenshot() {
        guard let win = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible }),
              let content = win.contentView,
              let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
        content.cacheDisplay(in: content.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let url = screenshotDir.appendingPathComponent("window_screenshot.png")
        try? png.write(to: url)
        telemetry.statusText = "Window screenshot saved: \(url.path)"
    }
}
