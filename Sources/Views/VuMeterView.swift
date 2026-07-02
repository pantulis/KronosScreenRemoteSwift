import SwiftUI

/// Two-channel horizontal VU meter — port of vu_meter.py `VuMeterWidget` drawing.
/// 110×14, green→yellow→red segments, white peak marker, latched clip; click resets clip.
struct VuMeterView: View {
    @ObservedObject var meter: AudioMeter

    private static let bgColor = Color(red: 5/255, green: 18/255, blue: 5/255)
    private static let green = Color(red: 0, green: 224/255, blue: 64/255)
    private static let yellow = Color(red: 216/255, green: 200/255, blue: 0)
    private static let red = Color(red: 232/255, green: 32/255, blue: 0)

    var body: some View {
        // Snapshot actor-isolated values for the nonisolated Canvas closure.
        let lL = meter.levelL, lR = meter.levelR
        let pL = meter.peakL, pR = meter.peakR
        let cL = meter.clipL, cR = meter.clipR

        Canvas { ctx, size in
            let gap: CGFloat = 2
            let barH = max(1, (size.height - gap) / 2)
            drawBar(ctx, rect: CGRect(x: 0, y: 0, width: size.width, height: barH), level: lL, peak: pL, clip: cL)
            drawBar(ctx, rect: CGRect(x: 0, y: barH + gap, width: size.width, height: barH), level: lR, peak: pR, clip: cR)
        }
        .frame(width: 110, height: 14)
        .onTapGesture { meter.resetClip() }
        .help("Audio output levels — click to reset clip")
    }

    private func drawBar(_ ctx: GraphicsContext, rect: CGRect, level: Double, peak: Double, clip: Bool) {
        ctx.fill(Path(rect), with: .color(Self.bgColor))
        let w = rect.width
        let fillX = CGFloat(AudioMeter.dbToFrac(level)) * w
        let yellowX = CGFloat(AudioMeter.dbToFrac(AudioMeter.yellowDB)) * w
        let redX = CGFloat(AudioMeter.dbToFrac(AudioMeter.redDB)) * w
        func seg(_ x0: CGFloat, _ x1: CGFloat, _ c: Color) {
            if x1 > x0 { ctx.fill(Path(CGRect(x: rect.minX + x0, y: rect.minY, width: x1 - x0, height: rect.height)), with: .color(c)) }
        }
        seg(0, min(fillX, yellowX), Self.green)
        seg(yellowX, min(fillX, redX), Self.yellow)
        seg(redX, fillX, Self.red)

        let peakX = CGFloat(AudioMeter.dbToFrac(peak)) * w
        if peakX > 1 {
            ctx.fill(Path(CGRect(x: rect.minX + peakX - 1, y: rect.minY, width: 2, height: rect.height)), with: .color(.white))
        }
        if clip {
            ctx.fill(Path(CGRect(x: rect.maxX - 2, y: rect.minY, width: 2, height: rect.height)), with: .color(Self.red))
        }
    }
}
