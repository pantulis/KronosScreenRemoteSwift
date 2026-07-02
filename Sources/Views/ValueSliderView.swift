import SwiftUI
import AppKit

/// Left "value input" panel — port of main_window.py `KronosValueSliderPanel`.
/// Design space 282×600: INC/DEC buttons plus a draggable 0–127 value slider mirroring the
/// Kronos front-panel VALUE control. Double-click snaps to center (64).
struct ValueSliderView: View {
    @ObservedObject var app: AppState

    // Geometry constants (from KronosValueSliderPanel).
    private static let dsW: CGFloat = 282, dsH: CGFloat = 600
    private static let btnW: CGFloat = 50, btnH: CGFloat = 24, btnX: CGFloat = 114
    private static let incY: CGFloat = 72, decY: CGFloat = 146
    private static let canvasLeft: CGFloat = 87, canvasTop: CGFloat = 300
    private static let canvasRight: CGFloat = 87, canvasBottom: CGFloat = 30
    private static let thumbW: CGFloat = 72, thumbH: CGFloat = 42
    private static let travel: CGFloat = 228, thumbHalf: CGFloat = 21
    private static let space = "valuePanel"

    @State private var thumbTop: CGFloat = 228   // starts at value 0 (bottom)
    @State private var value = 0
    @State private var pressed: String?

    private var canvasRect: CGRect {
        CGRect(x: Self.canvasLeft, y: Self.canvasTop,
               width: Self.dsW - Self.canvasLeft - Self.canvasRight,
               height: Self.dsH - Self.canvasTop - Self.canvasBottom)
    }

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / Self.dsW, geo.size.height / Self.dsH)
            let ox = (geo.size.width - Self.dsW * scale) / 2
            let oy = (geo.size.height - Self.dsH * scale) / 2

            ZStack(alignment: .topLeading) {
                Color.black

                // Background: drawn at the XAML offset (-33,-113) sized 349×713, but clipped
                // to the 282×600 panel rect so it doesn't bleed into the frame area.
                Color.clear
                    .frame(width: Self.dsW * scale, height: Self.dsH * scale)
                    .overlay(alignment: .topLeading) {
                        if let bg = ImageCache.shared["KronosLeftSide2EMPTY"] {
                            Image(nsImage: bg).resizable()
                                .frame(width: 349 * scale, height: 713 * scale)
                                .offset(x: -33 * scale, y: -113 * scale)
                        }
                    }
                    .clipped()
                    .offset(x: ox, y: oy)

                button("INC", y: Self.incY, scale: scale, ox: ox, oy: oy)
                button("DEC", y: Self.decY, scale: scale, ox: ox, oy: oy)

                // Slider thumb
                if let thumb = ImageCache.shared["Slider"] {
                    Image(nsImage: thumb).resizable()
                        .frame(width: Self.thumbW * scale, height: Self.thumbH * scale)
                        .offset(x: ox + (Self.canvasLeft + 17) * scale,
                                y: oy + (Self.canvasTop + thumbTop) * scale)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: Self.space)
            // One drag gesture over the whole panel, in a named coordinate space so the point
            // is unambiguous regardless of child offsets; gated to the slider track column.
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { v in
                        let dx = (v.location.x - ox) / scale
                        let dy = (v.location.y - oy) / scale
                        // Allow the full track column width; only require the vertical band.
                        if dy >= Self.canvasTop - Self.thumbHalf,
                           dy <= Self.dsH - Self.canvasBottom,
                           dx >= Self.canvasLeft - 20, dx <= Self.dsW - Self.canvasRight + 20 {
                            updateFromMouse(dy)
                        }
                    }
            )
            .simultaneousGesture(
                SpatialTapGesture(count: 2, coordinateSpace: .named(Self.space))
                    .onEnded { v in
                        let dy = (v.location.y - oy) / scale
                        if dy >= Self.canvasTop, dy <= Self.dsH - Self.canvasBottom { setValue(64) }
                    }
            )
        }
        .background(Color.black)
    }

    @ViewBuilder
    private func button(_ name: String, y: CGFloat, scale: CGFloat, ox: CGFloat, oy: CGFloat) -> some View {
        if let img = ImageCache.shared["UnlitThinButton"] {
            let off: CGFloat = pressed == name ? 2 : 0
            Image(nsImage: img).resizable()
                .frame(width: Self.btnW * scale, height: Self.btnH * scale)
                .offset(x: ox + Self.btnX * scale, y: oy + (y + off) * scale)
                .onTapGesture { tapButton(name) }
        }
    }

    private func tapButton(_ name: String) {
        pressed = name
        app.leftPanelButton(name)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if pressed == name { pressed = nil }
        }
    }

    private func updateFromMouse(_ designY: CGFloat) {
        let localY = designY - Self.canvasTop
        let top = max(0, min(localY - Self.thumbHalf, Self.travel))
        thumbTop = top
        let newVal = Int((127.0 * (Self.travel - top) / Self.travel).rounded())
        if newVal != value {
            value = newVal
            app.valueSlider(newVal)
            if SettingsStore.shared.settings.debug_logging {
                print("[vslider] designY=\(Int(designY)) -> value=\(newVal)")
            }
        }
    }

    private func setValue(_ v: Int) {
        value = v
        thumbTop = Self.travel * CGFloat(127 - v) / 127.0
        app.valueSlider(v)
    }
}
