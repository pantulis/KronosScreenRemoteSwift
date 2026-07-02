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
}

/// SwiftUI wrapper. Registers the underlying `FrameNSView` as the app's frame sink so the
/// connection layer can push images straight to the layer.
struct FrameView: NSViewRepresentable {
    let appState: AppState
    var aspectLock: Bool

    func makeNSView(context: Context) -> FrameNSView {
        let v = FrameNSView()
        v.aspectLock = aspectLock
        appState.attachFrameSink(v)
        return v
    }

    func updateNSView(_ nsView: FrameNSView, context: Context) {
        nsView.aspectLock = aspectLock
    }
}
