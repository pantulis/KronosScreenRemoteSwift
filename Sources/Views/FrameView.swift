import SwiftUI
import AppKit

/// A sink the connection layer pushes decoded frames into, bypassing SwiftUI's per-frame
/// diffing so 15 fps updates never re-evaluate the view tree.
protocol FrameSink: AnyObject {
    func present(_ image: CGImage)
    func setConnected(_ connected: Bool)
    func setAspectLock(_ locked: Bool)
    func redraw()
}

/// AppKit view that renders the Kronos LCD via a CALayer and handles pointer input
/// (touch injection wired in Phase 3). Aspect-lock letterboxing is done by the layer's
/// `contentsGravity`; the same aspect math is exposed as `displayedFrameRect` for
/// mapping pointer coordinates back to 800×600 frame space.
final class FrameNSView: NSView, FrameSink {
    static let frameW = 800
    static let frameH = 600

    private var image: CGImage?
    private var connected = false
    var aspectLock = true { didSet { needsDisplay = true } }

    // Zoom loupe state (pushed from the SwiftUI layer).
    var zoomOn = false { didSet { needsDisplay = true } }
    var zoomLevel: Double = 2.5
    var mode: FrameInterpolation = .high { didSet { if oldValue != mode { cacheKey = ""; needsDisplay = true } } }
    var cursorFrame: (Int, Int)?   // internal for offscreen render tests

    // Calibration editing (Phase 7).
    weak var cal: CalEditor?
    var calMode = false { didSet { needsDisplay = true } }
    var onCalRightClick: ((Int, Int) -> Void)?
    private static let calMargin: CGFloat = 20

    /// Callbacks set by the SwiftUI layer for Phase 3 input. No-ops until wired.
    var onTouchDown: ((Int, Int) -> Void)?
    var onTouchMove: ((Int, Int) -> Void)?
    var onTouchUp: ((Int, Int) -> Void)?
    var onScroll: ((_ deltaY: CGFloat, _ ctrl: Bool) -> Void)?
    var onActivateKeyboard: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    override var isFlipped: Bool { true }   // top-left origin, matching frame coords

    // MARK: FrameSink

    func present(_ image: CGImage) {
        self.image = image
        needsDisplay = true
    }

    func setConnected(_ connected: Bool) {
        self.connected = connected
        if !connected { image = nil }
        needsDisplay = true
    }

    func setAspectLock(_ locked: Bool) { aspectLock = locked }
    func redraw() { needsDisplay = true }

    /// The most-recent decoded frame (for screenshots).
    var currentImage: CGImage? { image }

    /// The frame area used for calibration (inset by the cal margin in cal mode).
    private var calFrameRect: CGRect { displayedFrameRect.insetBy(dx: Self.calMargin, dy: Self.calMargin) }

    /// Map a view point to 800×600 frame space without clamping (cal mode allows out-of-range).
    private func calPoint(_ p: CGPoint) -> (Int, Int) {
        let r = calFrameRect
        return (Int((p.x - r.minX) * CGFloat(Self.frameW) / r.width),
                Int((p.y - r.minY) * CGFloat(Self.frameH) / r.height))
    }

    // MARK: Rendering (frame + overlays)

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(bounds)

        let rect = displayedFrameRect
        if let image {
            // Pick the source image + CG interpolation per the selected backend. CoreGraphics
            // scales inline; Core Image / EPX produce a pre-scaled image (drawn 1:1) so the
            // GPU / pixel-art algorithm does the resampling.
            let toDraw: CGImage
            let interp: NSImageInterpolation
            switch mode.backend {
            case .coreGraphics(let q):
                toDraw = image; interp = q
            case .coreImage(let bicubic):
                toDraw = processed(image, rect: rect) { src, targetPx in
                    FrameScalers.coreImageScale(src, to: targetPx, bicubic: bicubic)
                } ?? image
                interp = .none
            case .epx:
                toDraw = processed(image, rect: rect) { src, _ in FrameScalers.epx2x(src) } ?? image
                interp = .high   // EPX doubles resolution; fit to the display rect smoothly
            }
            // NSImage.draw(respectFlipped:) renders upright in this flipped view.
            let ns = NSImage(cgImage: toDraw, size: NSSize(width: toDraw.width, height: toDraw.height))
            ns.draw(in: rect, from: .zero, operation: .copy, fraction: 1,
                    respectFlipped: true, hints: [.interpolation: interp])

            if zoomOn, let c = cursorFrame {
                drawLoupe(ctx, frameRect: rect, cursor: c)
            }
        }
        if calMode, let cal { drawCalOverlay(ctx, cal: cal) }
    }

    // Cache the CI/EPX result so it isn't recomputed on mere cursor moves (loupe redraws).
    private var cacheKey = ""
    private var cacheImage: CGImage?

    private func processed(_ src: CGImage, rect: CGRect, _ make: (CGImage, CGSize) -> CGImage?) -> CGImage? {
        let scaleF = window?.backingScaleFactor ?? 2
        let targetPx = CGSize(width: rect.width * scaleF, height: rect.height * scaleF)
        let key = "\(ObjectIdentifier(src))-\(Int(targetPx.width))x\(Int(targetPx.height))-\(mode.rawValue)"
        if key == cacheKey, let cacheImage { return cacheImage }
        let result = make(src, targetPx)
        cacheKey = key; cacheImage = result
        return result
    }

    // MARK: Calibration overlay (port of overlay_renderer.draw_cal_overlay)

    private func drawCalOverlay(_ ctx: CGContext, cal: CalEditor) {
        let r = calFrameRect
        let w = CGFloat(Self.frameW), h = CGFloat(Self.frameH)
        let sx = r.width / w, sy = r.height / h
        func screen(_ nx: Int, _ ny: Int) -> CGPoint {
            CGPoint(x: r.minX + CGFloat(nx) * sx, y: r.minY + CGFloat(ny) * sy)
        }
        let mesh = cal.mesh

        // Dim veil over the working area.
        ctx.setFillColor(NSColor(white: 0, alpha: 100.0 / 255).cgColor)
        ctx.fill(r)

        // Grid lines connecting warped node positions.
        ctx.setStrokeColor(NSColor(red: 0, green: 0xBB / 255, blue: 0x50 / 255, alpha: 210.0 / 255).cgColor)
        ctx.setLineWidth(1.8)
        for c in 0..<mesh.cols {
            for rr in 0..<(mesh.rows - 1) {
                let a = mesh.nodeDst(c, rr, Self.frameW, Self.frameH)
                let b = mesh.nodeDst(c, rr + 1, Self.frameW, Self.frameH)
                ctx.strokeLineSegments(between: [screen(a.0, a.1), screen(b.0, b.1)])
            }
        }
        for rr in 0..<mesh.rows {
            for c in 0..<(mesh.cols - 1) {
                let a = mesh.nodeDst(c, rr, Self.frameW, Self.frameH)
                let b = mesh.nodeDst(c + 1, rr, Self.frameW, Self.frameH)
                ctx.strokeLineSegments(between: [screen(a.0, a.1), screen(b.0, b.1)])
            }
        }

        // Nodes (idle green / hover yellow / dragging orange).
        for c in 0..<mesh.cols {
            for rr in 0..<mesh.rows {
                let color: NSColor
                if cal.dragging.map({ $0 == (c, rr) }) == true {
                    color = NSColor(red: 1, green: 0x60 / 255, blue: 0, alpha: 220.0 / 255)
                } else if cal.hover.map({ $0 == (c, rr) }) == true {
                    color = NSColor(red: 1, green: 1, blue: 0, alpha: 220.0 / 255)
                } else {
                    color = NSColor(red: 0, green: 1, blue: 0x80 / 255, alpha: 180.0 / 255)
                }
                let p = screen(mesh.nodeDst(c, rr, Self.frameW, Self.frameH).0,
                               mesh.nodeDst(c, rr, Self.frameW, Self.frameH).1)
                ctx.setFillColor(color.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
            }
        }

        // Bias dots (cyan outline + crosshair) at their forward-warped positions.
        ctx.setStrokeColor(NSColor(red: 0, green: 0xCC / 255, blue: 1, alpha: 200.0 / 255).cgColor)
        ctx.setLineWidth(1.5)
        for d in cal.biasDots {
            let (dx, dy) = mesh.apply(d.nx, d.ny, Self.frameW, Self.frameH)
            let p = screen(dx, dy)
            ctx.strokeEllipse(in: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
            ctx.strokeLineSegments(between: [CGPoint(x: p.x - 3, y: p.y), CGPoint(x: p.x + 3, y: p.y),
                                             CGPoint(x: p.x, y: p.y - 3), CGPoint(x: p.x, y: p.y + 3)])
        }

        // Bottom legend / status bar.
        let barH: CGFloat = 18
        let bar = CGRect(x: r.minX, y: r.maxY - barH, width: r.width, height: barH)
        ctx.setFillColor(NSColor(white: 0, alpha: 180.0 / 255).cgColor)
        ctx.fill(bar)
        let dirtyFlag = cal.dirty ? " [unsaved]" : ""
        let text = "Calibration\(dirtyFlag)   |   S: save   X: clear dots   R: reset   ⌘Z/⌘Y: undo/redo   RClick: dot   Esc: exit"
        let color = cal.dirty ? NSColor(red: 0xCC / 255, green: 0x44 / 255, blue: 0x44 / 255, alpha: 1)
                              : NSColor(red: 0x44 / 255, green: 0xBB / 255, blue: 0x44 / 255, alpha: 1)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Courier New", size: 10) ?? NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: color,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        str.draw(at: CGPoint(x: bar.midX - size.width / 2, y: bar.midY - size.height / 2))
    }

    private func drawLoupe(_ ctx: CGContext, frameRect: CGRect, cursor: (Int, Int)) {
        guard let image else { return }
        let loupeW: CGFloat = 200, loupeH: CGFloat = 150
        let zoom = max(1.0, CGFloat(zoomLevel))
        let srcW = loupeW / zoom, srcH = loupeH / zoom
        let fw = CGFloat(Self.frameW), fh = CGFloat(Self.frameH)
        var srcX = CGFloat(cursor.0) - srcW / 2
        var srcY = CGFloat(cursor.1) - srcH / 2
        srcX = max(0, min(fw - srcW, srcX))
        srcY = max(0, min(fh - srcH, srcY))
        // CGImage.cropping origin is top-left, matching frame coords.
        guard let crop = image.cropping(to: CGRect(x: srcX, y: srcY, width: srcW, height: srcH)) else { return }

        let scaleX = frameRect.width / fw, scaleY = frameRect.height / fh
        let cx = frameRect.minX + CGFloat(cursor.0) * scaleX
        let cy = frameRect.minY + CGFloat(cursor.1) * scaleY
        var lx = cx + 20, ly = cy - loupeH - 20
        if lx + loupeW > frameRect.maxX { lx = cx - loupeW - 20 }
        if ly < frameRect.minY { ly = cy + 20 }
        let dst = CGRect(x: lx, y: ly, width: loupeW, height: loupeH)

        let ns = NSImage(cgImage: crop, size: NSSize(width: crop.width, height: crop.height))
        ns.draw(in: dst, from: .zero, operation: .copy, fraction: 1,
                respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none])

        ctx.setStrokeColor(NSColor(red: 0.23, green: 0.56, blue: 0.75, alpha: 1).cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(dst)
        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.47).cgColor)
        ctx.setLineWidth(1)
        let mx = dst.midX, my = dst.midY
        ctx.strokeLineSegments(between: [CGPoint(x: mx - 8, y: my), CGPoint(x: mx + 8, y: my),
                                         CGPoint(x: mx, y: my - 8), CGPoint(x: mx, y: my + 8)])
    }

    // MARK: Geometry — the on-screen rect the 800×600 frame occupies (aspect-fit).

    var displayedFrameRect: CGRect {
        let b = bounds
        guard aspectLock else { return b }
        let target = CGFloat(Self.frameW) / CGFloat(Self.frameH)
        let have = b.width / max(b.height, 1)
        if have > target {
            let w = b.height * target
            return CGRect(x: (b.width - w) / 2, y: 0, width: w, height: b.height)
        } else {
            let h = b.width / target
            return CGRect(x: 0, y: (b.height - h) / 2, width: b.width, height: h)
        }
    }

    /// Map a point in view coordinates to 800×600 frame space, or nil if outside the image.
    private func widgetToFrame(_ p: CGPoint) -> (Int, Int)? {
        let r = displayedFrameRect
        guard r.width > 0, r.height > 0 else { return nil }
        let fx = Int((p.x - r.minX) * CGFloat(Self.frameW) / r.width)
        let fy = Int((p.y - r.minY) * CGFloat(Self.frameH) / r.height)
        if fx < 0 || fy < 0 || fx >= Self.frameW || fy >= Self.frameH { return nil }
        return (fx, fy)
    }

    // MARK: Touch drag model (port of FrameWidget mouse handlers)

    private static let dragStart = 8   // px manhattan to start a drag
    private static let dragMove = 3    // px to send a TOUCH_MOVE
    private var dragPending = false
    private var dragActive = false
    private var pendingPos = (0, 0)
    private var lastPos = (0, 0)

    private func location(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func updateCursor(_ event: NSEvent) {
        cursorFrame = widgetToFrame(location(event))
        if zoomOn { needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(event)
        if calMode, let cal, cal.dragging == nil {
            let p = calPoint(location(event))
            let hit = cal.hitNode(frameX: p.0, frameY: p.1, frameRect: calFrameRect)
            if !Self.equalNode(cal.hover, hit) { cal.hover = hit; needsDisplay = true }
        }
    }

    private static func equalNode(_ a: (Int, Int)?, _ b: (Int, Int)?) -> Bool {
        a?.0 == b?.0 && a?.1 == b?.1
    }

    override func mouseDown(with event: NSEvent) {
        updateCursor(event)
        if calMode {
            if let cal {
                let p = calPoint(location(event))
                if let node = cal.hitNode(frameX: p.0, frameY: p.1, frameRect: calFrameRect) {
                    cal.beginNodeDrag(node)
                    needsDisplay = true
                }
            }
            return   // no touch / keyboard capture in cal mode
        }
        guard let fp = widgetToFrame(location(event)) else { return }
        onActivateKeyboard?()          // clicking the frame activates keyboard capture
        dragPending = true
        dragActive = false
        pendingPos = fp
        lastPos = fp
    }

    override func rightMouseDown(with event: NSEvent) {
        guard calMode, let cal else { super.rightMouseDown(with: event); return }
        let p = calPoint(location(event))
        cal.rightClick(frameX: p.0, frameY: p.1)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        updateCursor(event)
        if calMode {
            if let cal, cal.dragging != nil {
                let p = calPoint(location(event))
                cal.updateNodeDrag(frameX: p.0, frameY: p.1)
                needsDisplay = true
            }
            return
        }
        guard let fp = widgetToFrame(location(event)) else { return }
        if dragPending {
            let d = abs(fp.0 - pendingPos.0) + abs(fp.1 - pendingPos.1)
            if d >= Self.dragStart {
                onTouchDown?(pendingPos.0, pendingPos.1)
                dragPending = false
                dragActive = true
                lastPos = fp
            }
        }
        if dragActive {
            let d = abs(fp.0 - lastPos.0) + abs(fp.1 - lastPos.1)
            if d >= Self.dragMove {
                onTouchMove?(fp.0, fp.1)
                lastPos = fp
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        if calMode {
            if let cal, cal.dragging != nil { cal.endNodeDrag(); needsDisplay = true }
            return
        }
        let fp = widgetToFrame(location(event))
        if dragPending {
            dragPending = false
            // Simple click (no drag started) — tap = down + up at the press point.
            onTouchDown?(pendingPos.0, pendingPos.1)
            onTouchUp?(pendingPos.0, pendingPos.1)
        } else if dragActive {
            dragActive = false
            let end = fp ?? lastPos
            onTouchUp?(end.0, end.1)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let ctrl = event.modifierFlags.contains(.control)
        onScroll?(event.scrollingDeltaY, ctrl)
    }
}

/// SwiftUI wrapper. Registers the underlying `FrameNSView` as the app's frame sink so the
/// connection layer can push images straight to the layer.
struct FrameView: NSViewRepresentable {
    let appState: AppState
    var aspectLock: Bool
    var zoomOn: Bool
    var zoomLevel: Double
    var calMode: Bool
    var mode: FrameInterpolation

    func makeNSView(context: Context) -> FrameNSView {
        let v = FrameNSView()
        v.aspectLock = aspectLock
        v.zoomOn = zoomOn
        v.zoomLevel = zoomLevel
        v.mode = mode
        v.cal = appState.cal
        v.calMode = calMode
        let app = appState
        v.onTouchDown = { app.touchDown(frameX: $0, frameY: $1) }
        v.onTouchMove = { app.touchMove(frameX: $0, frameY: $1) }
        v.onTouchUp = { app.touchUp(frameX: $0, frameY: $1) }
        v.onScroll = { app.handleFrameScroll($0, ctrl: $1) }
        v.onActivateKeyboard = { app.activateKeyboardCapture() }
        app.attachFrameSink(v)
        return v
    }

    func updateNSView(_ nsView: FrameNSView, context: Context) {
        nsView.aspectLock = aspectLock
        nsView.zoomOn = zoomOn
        nsView.zoomLevel = zoomLevel
        nsView.mode = mode
        nsView.calMode = calMode
    }
}
