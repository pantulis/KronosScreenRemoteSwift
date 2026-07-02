import Foundation
import CoreGraphics

/// Converts raw 8bpp palette-indexed Kronos frames into `CGImage`s.
///
/// Mirrors FrameWidget.on_frame in main_window.py: a 256-entry LUT of packed
/// `0xAARRGGBB` values (alpha forced opaque) is applied per pixel, plus optional
/// per-index overrides (palette editor, later phase). Called on the stream thread; owns
/// its own scratch buffer so there's no cross-thread sharing.
final class FrameRenderer {
    private let width: Int
    private let height: Int
    private let count: Int
    private var lut = [UInt32](repeating: 0xFF00_0000, count: 256)
    private var rgba: [UInt32]
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let bitmapInfo = CGBitmapInfo(rawValue:
        CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)

    /// Per-index RGB overrides (index → packed 0x00RRGGBB); empty by default.
    private var overrides: [Int: UInt32] = [:]

    init(width: Int, height: Int, palette: [PaletteEntry]) {
        self.width = width
        self.height = height
        self.count = width * height
        self.rgba = [UInt32](repeating: 0, count: count)
        setPalette(palette)
    }

    func setPalette(_ palette: [PaletteEntry]) {
        for (i, e) in palette.prefix(256).enumerated() {
            let r = UInt32(e.r) << 16
            let g = UInt32(e.g) << 8
            let b = UInt32(e.b)
            lut[i] = 0xFF00_0000 | r | g | b
        }
        applyOverrides()
    }

    func setOverrides(_ ov: [Int: UInt32]) {
        overrides = ov
        applyOverrides()
    }

    private func applyOverrides() {
        for (i, rgb) in overrides where (0..<256).contains(i) {
            lut[i] = 0xFF00_0000 | (rgb & 0x00FF_FFFF)
        }
    }

    /// Expand an index frame into an immutable `CGImage`. Returns nil if `frame` is undersized.
    func makeImage(from frame: [UInt8]) -> CGImage? {
        guard frame.count >= count else { return nil }
        rgba.withUnsafeMutableBufferPointer { dst in
            frame.withUnsafeBufferPointer { src in
                for i in 0..<count { dst[i] = lut[Int(src[i])] }
            }
        }
        let data = rgba.withUnsafeBytes { Data($0) }   // immutable copy for the provider
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: height,
                       bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: colorSpace, bitmapInfo: bitmapInfo,
                       provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }
}
