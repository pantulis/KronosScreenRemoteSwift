import SwiftUI
import AppKit

/// A sink the connection layer pushes decoded frames into, bypassing SwiftUI's per-frame
/// diffing so 15 fps updates never re-evaluate the view tree.
protocol FrameSink: AnyObject {
    func present(_ image: CGImage)
    func setConnected(_ connected: Bool)
    func setAspectLock(_ locked: Bool)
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
    var aspectLock = true { didSet { updateGravity() } }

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
        updateGravity()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    override var isFlipped: Bool { true }   // top-left origin, matching frame coords

    private func updateGravity() {
        layer?.contentsGravity = aspectLock ? .resizeAspect : .resize
    }

    // MARK: FrameSink

    func present(_ image: CGImage) {
        self.image = image
        layer?.contents = image
    }

    func setConnected(_ connected: Bool) {
        self.connected = connected
        if !connected {
            image = nil
            layer?.contents = nil
        }
        needsDisplay = true
    }

    func setAspectLock(_ locked: Bool) { aspectLock = locked }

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

    override func mouseDown(with event: NSEvent) {
        guard let fp = widgetToFrame(location(event)) else { return }
        onActivateKeyboard?()          // clicking the frame activates keyboard capture
        dragPending = true
        dragActive = false
        pendingPos = fp
        lastPos = fp
    }

    override func mouseDragged(with event: NSEvent) {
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

    func makeNSView(context: Context) -> FrameNSView {
        let v = FrameNSView()
        v.aspectLock = aspectLock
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
    }
}
