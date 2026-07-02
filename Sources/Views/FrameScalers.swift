import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics

/// Off-the-shelf and custom scalers for the LCD frame. Core Image runs on the GPU; EPX is a
/// CPU pixel-art doubler.
enum FrameScalers {
    /// GPU-backed Core Image context (Metal by default).
    static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let bgr = CGColorSpaceCreateDeviceRGB()
    private static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// Scale via Core Image Lanczos or Bicubic to a target pixel size (GPU).
    static func coreImageScale(_ src: CGImage, to targetPx: CGSize, bicubic: Bool) -> CGImage? {
        guard targetPx.width >= 1, targetPx.height >= 1 else { return nil }
        let ci = CIImage(cgImage: src)
        let scale = targetPx.height / CGFloat(src.height)
        let out: CIImage?
        if bicubic {
            let f = CIFilter.bicubicScaleTransform()
            f.inputImage = ci; f.scale = Float(scale); f.aspectRatio = 1
            out = f.outputImage
        } else {
            let f = CIFilter.lanczosScaleTransform()
            f.inputImage = ci; f.scale = Float(scale); f.aspectRatio = 1
            out = f.outputImage
        }
        guard let out else { return nil }
        return ciContext.createCGImage(out, from: CGRect(x: 0, y: 0, width: targetPx.width, height: targetPx.height))
    }

    // MARK: EPX / Scale2x (CPU pixel-art doubler)

    static func epx2x(_ src: CGImage) -> CGImage? {
        let w = src.width, h = src.height
        guard let px = readPixels(src) else { return nil }
        let ow = w * 2, oh = h * 2
        var out = [UInt32](repeating: 0, count: ow * oh)
        func at(_ x: Int, _ y: Int) -> UInt32 {
            px[min(max(y, 0), h - 1) * w + min(max(x, 0), w - 1)]
        }
        px.withUnsafeBufferPointer { p in
            for y in 0..<h {
                for x in 0..<w {
                    let P = p[y * w + x]
                    let A = at(x, y - 1), B = at(x + 1, y), C = at(x - 1, y), D = at(x, y + 1)
                    var e0 = P, e1 = P, e2 = P, e3 = P
                    if C == A && C != D && A != B { e0 = A }
                    if A == B && A != C && B != D { e1 = B }
                    if D == C && D != B && C != A { e2 = C }
                    if B == D && B != A && D != C { e3 = D }
                    let oy = y * 2, ox = x * 2
                    out[oy * ow + ox] = e0
                    out[oy * ow + ox + 1] = e1
                    out[(oy + 1) * ow + ox] = e2
                    out[(oy + 1) * ow + ox + 1] = e3
                }
            }
        }
        return makeImage(out, ow, oh)
    }

    private static func readPixels(_ img: CGImage) -> [UInt32]? {
        let w = img.width, h = img.height
        var buf = [UInt32](repeating: 0, count: w * h)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: bgr, bitmapInfo: bitmapInfo) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? buf : nil
    }

    private static func makeImage(_ pixels: [UInt32], _ w: Int, _ h: Int) -> CGImage? {
        var data = pixels
        return data.withUnsafeMutableBytes { raw -> CGImage? in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: bgr, bitmapInfo: bitmapInfo) else { return nil }
            return ctx.makeImage()
        }
    }
}
