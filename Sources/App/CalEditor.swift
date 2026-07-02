import CoreGraphics
import Foundation

/// Touch-calibration editing model — the state/logic half of the FrameWidget cal handlers in
/// main_window.py. A reference type shared between `AppState` (touch reads `mesh.inverseApply`)
/// and `FrameNSView` (draws + edits). Mutated on the main thread only.
@MainActor
final class CalEditor {
    private(set) var mesh: CalMesh
    var biasDots: [CalBiasDot]
    var dirty = false

    // Transient interaction state (for drawing).
    var hover: (Int, Int)?
    var dragging: (Int, Int)?
    private var dragStart = (0, 0)

    private var history: [CalHistEntry] = []
    private var histPos = -1

    private static let frameW = 800, frameH = 600
    static let nodeHitRadius: CGFloat = 18     // screen px
    private static let dotHitRadius = 12       // native px

    init() { (mesh, biasDots) = CalStore.load() }

    func save() { CalStore.save(mesh, biasDots); dirty = false }

    /// Replace the mesh with a fresh n×n grid (offsets zeroed); bias dots kept, history cleared.
    func setGrid(_ n: Int) {
        mesh = CalMesh(cols: n, rows: n)
        history.removeAll(); histPos = -1
        dirty = true
    }

    func resetMesh() { mesh.reset(); history.removeAll(); histPos = -1; dirty = true }
    func clearDots() { biasDots.removeAll(); history.removeAll(); histPos = -1; dirty = true }

    // MARK: Node hit-testing / drag

    /// Nearest node within `nodeHitRadius` screen px of a frame point, or nil.
    func hitNode(frameX fx: Int, frameY fy: Int, frameRect: CGRect) -> (Int, Int)? {
        let sx = frameRect.width / CGFloat(Self.frameW), sy = frameRect.height / CGFloat(Self.frameH)
        var best: (node: (Int, Int), d: CGFloat)?
        for c in 0..<mesh.cols {
            for r in 0..<mesh.rows {
                let (nx, ny) = mesh.nodeDst(c, r, Self.frameW, Self.frameH)
                let dx = CGFloat(nx - fx) * sx, dy = CGFloat(ny - fy) * sy
                let d = (dx * dx + dy * dy).squareRoot()
                if d < Self.nodeHitRadius, best == nil || d < best!.d { best = ((c, r), d) }
            }
        }
        return best?.node
    }

    func beginNodeDrag(_ node: (Int, Int)) {
        dragging = node
        dragStart = mesh.getOffset(node.0, node.1)
    }

    func updateNodeDrag(frameX fx: Int, frameY fy: Int) {
        guard let (c, r) = dragging else { return }
        mesh.setOffset(c, r, fx - mesh.natX(c, Self.frameW), fy - mesh.natY(r, Self.frameH))
        dirty = true
    }

    func endNodeDrag() {
        guard let (c, r) = dragging else { return }
        let (nx, ny) = mesh.getOffset(c, r)
        if (nx, ny) != dragStart {
            push(CalHistEntry(kind: .nodeMove, col: c, row: r,
                              oldOffX: dragStart.0, oldOffY: dragStart.1, newOffX: nx, newOffY: ny))
        }
        dragging = nil
    }

    // MARK: Bias dots (right-click add/remove)

    func rightClick(frameX fx: Int, frameY fy: Int) {
        for (i, d) in biasDots.enumerated() {
            let (dx, dy) = mesh.apply(d.nx, d.ny, Self.frameW, Self.frameH)
            let dist = (Double((dx - fx) * (dx - fx) + (dy - fy) * (dy - fy))).squareRoot()
            if dist <= Double(Self.dotHitRadius) {
                let removed = biasDots.remove(at: i)
                push(CalHistEntry(kind: .dotRemoved, dotIdx: i, dot: removed))
                dirty = true
                return
            }
        }
        let (nx, ny) = mesh.inverseApply(fx, fy, Self.frameW, Self.frameH)
        let dot = CalBiasDot(nx: nx, ny: ny)
        biasDots.append(dot)
        push(CalHistEntry(kind: .dotAdded, dotIdx: biasDots.count - 1, dot: dot))
        dirty = true
    }

    // MARK: Undo / redo

    func undo() {
        guard histPos >= 0 else { return }
        let e = history[histPos]
        switch e.kind {
        case .nodeMove: mesh.setOffset(e.col, e.row, e.oldOffX, e.oldOffY)
        case .dotAdded: if e.dotIdx >= 0, e.dotIdx < biasDots.count { biasDots.remove(at: e.dotIdx) }
        case .dotRemoved: if let d = e.dot { biasDots.insert(d, at: min(e.dotIdx, biasDots.count)) }
        }
        histPos -= 1
        dirty = true
    }

    func redo() {
        guard histPos < history.count - 1 else { return }
        histPos += 1
        let e = history[histPos]
        switch e.kind {
        case .nodeMove: mesh.setOffset(e.col, e.row, e.newOffX, e.newOffY)
        case .dotAdded: if let d = e.dot { biasDots.insert(d, at: min(e.dotIdx, biasDots.count)) }
        case .dotRemoved: if e.dotIdx >= 0, e.dotIdx < biasDots.count { biasDots.remove(at: e.dotIdx) }
        }
        dirty = true
    }

    private func push(_ e: CalHistEntry) {
        if histPos < history.count - 1 { history.removeSubrange((histPos + 1)...) }
        history.append(e)
        histPos = history.count - 1
    }
}
