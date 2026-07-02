import Foundation

/// A single palette color (port of models.py `PaletteEntry`).
struct PaletteEntry: Equatable {
    var r: UInt8
    var g: UInt8
    var b: UInt8
}

/// Bias dot in Kronos-native pixel coordinates (port of models.py `CalBiasDot`).
struct CalBiasDot: Equatable {
    var nx: Int
    var ny: Int
}

/// Calibration undo/redo history (port of models.py `CalHistKind`/`CalHistEntry`).
enum CalHistKind { case nodeMove, dotAdded, dotRemoved }

struct CalHistEntry {
    let kind: CalHistKind
    var col = 0, row = 0
    var oldOffX = 0, oldOffY = 0, newOffX = 0, newOffY = 0
    var dotIdx = -1
    var dot: CalBiasDot?
}

/// Warp-mesh touch calibration — port of models.py `CalMesh`.
///
/// A `cols × rows` grid of per-node (x, y) pixel offsets over the natural grid
/// position. `apply` is the forward bilinear warp; `inverseApply` is the 16-iteration
/// Newton inverse used to convert a touched display pixel back to Kronos-native coords.
final class CalMesh {
    let cols: Int
    let rows: Int
    private var offX: [[Int]]
    private var offY: [[Int]]

    init(cols: Int = 5, rows: Int = 5) {
        self.cols = cols
        self.rows = rows
        self.offX = Array(repeating: Array(repeating: 0, count: rows), count: cols)
        self.offY = Array(repeating: Array(repeating: 0, count: rows), count: cols)
    }

    /// Python 3 `round` semantics: round half to even (banker's rounding).
    private static func pyRound(_ v: Double) -> Int { Int(v.rounded(.toNearestOrEven)) }

    func natX(_ col: Int, _ w: Int) -> Int {
        Self.pyRound(Double(col) * Double(w - 1) / Double(cols - 1))
    }
    func natY(_ row: Int, _ h: Int) -> Int {
        Self.pyRound(Double(row) * Double(h - 1) / Double(rows - 1))
    }

    func getOffset(_ col: Int, _ row: Int) -> (Int, Int) { (offX[col][row], offY[col][row]) }

    func setOffset(_ col: Int, _ row: Int, _ ox: Int, _ oy: Int) {
        guard col >= 0, col < cols, row >= 0, row < rows else { return }
        offX[col][row] = ox
        offY[col][row] = oy
    }

    func nodeDst(_ col: Int, _ row: Int, _ w: Int, _ h: Int) -> (Int, Int) {
        (natX(col, w) + offX[col][row], natY(row, h) + offY[col][row])
    }

    // MARK: Forward map

    func apply(_ px: Int, _ py: Int, _ w: Int, _ h: Int) -> (Int, Int) {
        let (fx, fy) = applyF(Double(px), Double(py), w, h)
        return (max(0, min(w - 1, Self.pyRound(fx))),
                max(0, min(h - 1, Self.pyRound(fy))))
    }

    private func applyF(_ px: Double, _ py: Double, _ w: Int, _ h: Int) -> (Double, Double) {
        let cellW = Double(w - 1) / Double(cols - 1)
        let cellH = Double(h - 1) / Double(rows - 1)
        let col = max(0, min(cols - 2, Int(px / cellW)))
        let row = max(0, min(rows - 2, Int(py / cellH)))
        let tx = max(0.0, min(1.0, (px - Double(col) * cellW) / cellW))
        let ty = max(0.0, min(1.0, (py - Double(row) * cellH) / cellH))
        let (tlx, tly) = nodeDst(col,     row,     w, h)
        let (trx, tryv) = nodeDst(col + 1, row,     w, h)
        let (blx, bly) = nodeDst(col,     row + 1, w, h)
        let (brx, bry) = nodeDst(col + 1, row + 1, w, h)
        return (Self.bilerp(Double(tlx), Double(trx), Double(blx), Double(brx), tx, ty),
                Self.bilerp(Double(tly), Double(tryv), Double(bly), Double(bry), tx, ty))
    }

    // MARK: Inverse map (Newton)

    func inverseApply(_ px: Int, _ py: Int, _ w: Int, _ h: Int) -> (Int, Int) {
        var x = Double(px), y = Double(py)
        for _ in 0..<16 {
            let (fx, fy) = applyF(x, y, w, h)
            let dx = Double(px) - fx, dy = Double(py) - fy
            x = max(0.0, min(Double(w - 1), x + dx))
            y = max(0.0, min(Double(h - 1), y + dy))
            if dx * dx + dy * dy < 0.01 { break }
        }
        return (max(0, min(w - 1, Self.pyRound(x))),
                max(0, min(h - 1, Self.pyRound(y))))
    }

    func reset() {
        offX = Array(repeating: Array(repeating: 0, count: rows), count: cols)
        offY = Array(repeating: Array(repeating: 0, count: rows), count: cols)
    }

    var isIdentity: Bool {
        for c in 0..<cols {
            for r in 0..<rows where offX[c][r] != 0 || offY[c][r] != 0 { return false }
        }
        return true
    }

    private static func bilerp(_ tl: Double, _ tr: Double, _ bl: Double, _ br: Double,
                               _ tx: Double, _ ty: Double) -> Double {
        func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
        return lerp(lerp(tl, tr, tx), lerp(bl, br, tx), ty)
    }
}
