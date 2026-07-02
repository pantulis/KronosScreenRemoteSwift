import XCTest
import AppKit
@testable import KronosScreenRemote

/// Verifies FrameNSView renders the LCD upright (not vertically flipped) through its draw path.
final class RenderTests: XCTestCase {
    @MainActor
    func testFrameRendersUpright() throws {
        // Build an 800×600 image: top half red (palette 1), bottom half blue (palette 2).
        var palette = [PaletteEntry](repeating: PaletteEntry(r: 0, g: 0, b: 0), count: 256)
        palette[1] = PaletteEntry(r: 255, g: 0, b: 0)     // red
        palette[2] = PaletteEntry(r: 0, g: 0, b: 255)     // blue
        let renderer = FrameRenderer(width: 800, height: 600, palette: palette)
        var frame = [UInt8](repeating: 1, count: 800 * 600)
        for i in (300 * 800)..<(600 * 800) { frame[i] = 2 }   // bottom half blue
        let image = try XCTUnwrap(renderer.makeImage(from: frame))

        // Render the view offscreen at native size (aspect off → fills exactly).
        let view = FrameNSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.aspectLock = false
        view.setConnected(true)
        view.present(image)

        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)

        // colorAt uses top-left origin; sample relative to the (possibly 2×/Retina) rep size.
        let w = rep.pixelsWide, h = rep.pixelsHigh
        let top = try XCTUnwrap(rep.colorAt(x: w / 2, y: h / 10))
        let bottom = try XCTUnwrap(rep.colorAt(x: w / 2, y: h * 9 / 10))
        XCTAssertGreaterThan(top.redComponent, 0.8, "top of frame should be red (upright)")
        XCTAssertLessThan(top.blueComponent, 0.2)
        XCTAssertGreaterThan(bottom.blueComponent, 0.8, "bottom of frame should be blue (upright)")
        XCTAssertLessThan(bottom.redComponent, 0.2)
    }
}
