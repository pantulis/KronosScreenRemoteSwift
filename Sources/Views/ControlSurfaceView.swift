import SwiftUI
import AppKit

/// The virtual control panel — port of control_surface.py `KronosControlSurface`.
/// Buttons and the data wheel are laid out in an 800×600 design space, uniform-scaled and
/// letterboxed to fit, matching the Python `_BUTTON_DEFS` geometry exactly.
struct ControlSurfaceView: View {
    @ObservedObject var app: AppState
    @ObservedObject var telemetry: Telemetry
    @State private var toggled: Set<String> = []
    @State private var wheelDragSteps = 0
    @State private var wheelAngle = 0.0

    struct Btn: Identifiable {
        let id = UUID()
        let name: String
        let x, y, w, h: CGFloat
        let unlit: String
        let lit: String?
        let toggle: Bool
        let mode: Int          // radio-group mode index (0 = not a mode button)
        let command: String    // daemon command
    }

    // (name, x, y, w, h, unlit, lit, toggle, mode, command) — mirrors _BUTTON_DEFS + _CTRL_BTN_CMD.
    static let buttons: [Btn] = [
        Btn(name: "Setlist",  x: 87,  y: 90,  w: 110, h: 27, unlit: "UnlitWideButton", lit: "LitWideButton", toggle: false, mode: 1, command: "BUTTON SETLIST"),
        Btn(name: "Combi",    x: 289, y: 91,  w: 110, h: 27, unlit: "UnlitWideButton", lit: "LitWideButton", toggle: false, mode: 2, command: "BUTTON COMBI"),
        Btn(name: "Program",  x: 407, y: 91,  w: 110, h: 27, unlit: "UnlitWideButton", lit: "LitWideButton", toggle: false, mode: 3, command: "BUTTON PROGRAM"),
        Btn(name: "Sequence", x: 522, y: 91,  w: 110, h: 27, unlit: "UnlitWideButton", lit: "LitWideButton", toggle: false, mode: 4, command: "BUTTON SEQUENCE"),
        Btn(name: "Sampling", x: 289, y: 169, w: 110, h: 27, unlit: "UnlitWideButton", lit: "LitWideButton", toggle: false, mode: 5, command: "BUTTON SAMPLING"),
        Btn(name: "Global",   x: 407, y: 169, w: 110, h: 27, unlit: "UnlitWideButton", lit: "LitWideButton", toggle: false, mode: 6, command: "BUTTON GLOBAL"),
        Btn(name: "Disk",     x: 522, y: 169, w: 110, h: 27, unlit: "UnlitWideButton", lit: "LitWideButton", toggle: false, mode: 7, command: "BUTTON DISK"),
        Btn(name: "Help",     x: 671, y: 91,  w: 50,  h: 27, unlit: "UnlitThinButton", lit: "LitThinButton", toggle: true,  mode: 0, command: "BUTTON HELP"),
        Btn(name: "Compare",  x: 671, y: 169, w: 50,  h: 27, unlit: "UnlitThinButton", lit: "LitThinButton", toggle: true,  mode: 0, command: "BUTTON COMPARE"),
        Btn(name: "NUM7",     x: 289, y: 250, w: 110, h: 25, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM7"),
        Btn(name: "NUM8",     x: 407, y: 250, w: 110, h: 25, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM8"),
        Btn(name: "NUM9",     x: 522, y: 250, w: 110, h: 25, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM9"),
        Btn(name: "NUM4",     x: 289, y: 328, w: 110, h: 27, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM4"),
        Btn(name: "NUM5",     x: 407, y: 328, w: 110, h: 27, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM5"),
        Btn(name: "NUM6",     x: 524, y: 328, w: 110, h: 27, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM6"),
        Btn(name: "NUM1",     x: 289, y: 409, w: 110, h: 27, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM1"),
        Btn(name: "NUM2",     x: 407, y: 409, w: 110, h: 27, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM2"),
        Btn(name: "NUM3",     x: 524, y: 409, w: 110, h: 27, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM3"),
        Btn(name: "NUM_DASH", x: 290, y: 489, w: 110, h: 27, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM_DASH"),
        Btn(name: "NUM0",     x: 407, y: 489, w: 110, h: 27, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM0"),
        Btn(name: "NUM_DOT",  x: 524, y: 489, w: 110, h: 27, unlit: "UnlitWideButton", lit: nil, toggle: false, mode: 0, command: "BUTTON NUM_DOT"),
        Btn(name: "EXIT",     x: 80,  y: 493, w: 117, h: 27, unlit: "ExitButton",      lit: nil, toggle: false, mode: 0, command: "BUTTON EXIT"),
        Btn(name: "ENTER",    x: 639, y: 489, w: 117, h: 27, unlit: "ExitButton",      lit: nil, toggle: false, mode: 0, command: "BUTTON ENTER"),
    ]

    // Data-wheel design-space rect.
    private static let wheel = CGRect(x: 41, y: 222, width: 202, height: 218)
    private static let wheelPxPerStep: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 800, geo.size.height / 600)
            let ox = (geo.size.width - 800 * scale) / 2
            let oy = (geo.size.height - 600 * scale) / 2

            ZStack(alignment: .topLeading) {
                Color.black
                if let bg = ImageCache.shared["DataEntrySurfaceEmpty"] {
                    Image(nsImage: bg).resizable()
                        .frame(width: 800 * scale, height: 600 * scale)
                        .offset(x: ox, y: oy)
                }

                ForEach(Self.buttons) { b in
                    buttonView(b, scale: scale, ox: ox, oy: oy)
                }

                wheelView(scale: scale, ox: ox, oy: oy)
            }
        }
        .background(Color.black)
    }

    @ViewBuilder
    private func buttonView(_ b: Btn, scale: CGFloat, ox: CGFloat, oy: CGFloat) -> some View {
        let isLit = (b.mode != 0 && telemetry.modeIndex == b.mode) || (b.toggle && toggled.contains(b.name))
        let imgName = (isLit ? b.lit : nil) ?? b.unlit
        if let img = ImageCache.shared[imgName] {
            Image(nsImage: img).resizable()
                .frame(width: b.w * scale, height: b.h * scale)
                .offset(x: ox + b.x * scale, y: oy + b.y * scale)
                .onTapGesture { tap(b) }
        }
    }

    private func tap(_ b: Btn) {
        if b.toggle {
            if toggled.contains(b.name) { toggled.remove(b.name) } else { toggled.insert(b.name) }
        }
        app.controlButton(command: b.command, modeIndex: b.mode)
    }

    @ViewBuilder
    private func wheelView(scale: CGFloat, ox: CGFloat, oy: CGFloat) -> some View {
        let r = Self.wheel
        // Preserve the wheel image's natural aspect within its rect (circle stays circular).
        let img = ImageCache.shared["DataWheelTransparent"]
        let natural = img?.size ?? CGSize(width: r.width, height: r.height)
        let s = min(r.width / natural.width, r.height / natural.height)
        let dw = natural.width * s, dh = natural.height * s
        let cx = r.minX + (r.width - dw) / 2
        let cy = r.minY + (r.height - dh) / 2

        Group {
            if let img {
                Image(nsImage: img).resizable()
                    .frame(width: dw * scale, height: dh * scale)
                    .rotationEffect(.degrees(wheelAngle))
                    .offset(x: ox + cx * scale, y: oy + cy * scale)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let steps = Int(-value.translation.height / (Self.wheelPxPerStep * scale))
                    let diff = steps - wheelDragSteps
                    if diff != 0 {
                        wheelDragSteps = steps
                        app.wheelStep(diff)
                        wheelAngle = Double((steps % 3)) * 10.0
                    }
                }
                .onEnded { _ in wheelDragSteps = 0 }
        )
    }
}

/// Simple NSImage cache for the flat-bundled control-surface art.
final class ImageCache {
    static let shared = ImageCache()
    private var cache: [String: NSImage] = [:]
    subscript(name: String) -> NSImage? {
        if let hit = cache[name] { return hit }
        guard let img = Res.image(name) else { return nil }
        cache[name] = img
        return img
    }
}
