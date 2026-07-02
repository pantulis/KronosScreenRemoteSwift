import XCTest
@testable import KronosScreenRemote

final class PackBitsTests: XCTestCase {
    /// Minimal PackBits encoder (for generating test vectors only).
    private func encode(_ input: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        var i = 0
        let n = input.count
        while i < n {
            // Count a run of identical bytes.
            var runLen = 1
            while i + runLen < n && input[i + runLen] == input[i] && runLen < 128 { runLen += 1 }
            if runLen >= 2 {
                out.append(UInt8(257 - runLen))
                out.append(input[i])
                i += runLen
            } else {
                // Gather a literal span until a 2+ run starts.
                var litStart = i
                var litLen = 0
                while i < n && litLen < 128 {
                    var next = 1
                    while i + next < n && input[i + next] == input[i] && next < 3 { next += 1 }
                    if next >= 2 { break }
                    i += 1; litLen += 1
                }
                out.append(UInt8(litLen - 1))
                out.append(contentsOf: input[litStart..<litStart + litLen])
                _ = litStart
            }
        }
        return out
    }

    func testRoundTripKnownVectors() {
        let cases: [[UInt8]] = [
            [0],
            [1, 2, 3, 4, 5],
            [7, 7, 7, 7, 7, 7, 7, 7],
            [1, 1, 2, 3, 3, 3, 4, 5, 5],
            Array(repeating: 42, count: 300),
            (0..<255).map { UInt8($0) },
        ]
        for input in cases {
            let encoded = encode(input)
            var dst = [UInt8](repeating: 0, count: input.count)
            let written = PackBits.expand(encoded, srcLen: encoded.count,
                                          into: &dst, dstOffset: 0, dstLen: input.count)
            XCTAssertEqual(written, input.count, "written count mismatch for \(input.prefix(8))…")
            XCTAssertEqual(dst, input, "round-trip mismatch for \(input.prefix(8))…")
        }
    }

    func testLiteralAndRunControlBytes() {
        // Literal "AB" (n=1 → 2 bytes) then run of 3×'C' (n=257-3=254).
        let encoded: [UInt8] = [1, 0x41, 0x42, 254, 0x43]
        var dst = [UInt8](repeating: 0, count: 5)
        let written = PackBits.expand(encoded, srcLen: encoded.count, into: &dst, dstOffset: 0, dstLen: 5)
        XCTAssertEqual(written, 5)
        XCTAssertEqual(dst, [0x41, 0x42, 0x43, 0x43, 0x43])
    }

    func testNopControlByteSkipped() {
        // 128 is a NOP; surrounding data must still decode.
        let encoded: [UInt8] = [0, 0x10, 128, 0, 0x20]
        var dst = [UInt8](repeating: 0, count: 2)
        let written = PackBits.expand(encoded, srcLen: encoded.count, into: &dst, dstOffset: 0, dstLen: 2)
        XCTAssertEqual(written, 2)
        XCTAssertEqual(dst, [0x10, 0x20])
    }
}

final class CalMeshTests: XCTestCase {
    func testIdentityMeshIsPassthrough() {
        let mesh = CalMesh(cols: 5, rows: 5)
        XCTAssertTrue(mesh.isIdentity)
        for (px, py) in [(0, 0), (400, 300), (799, 599), (123, 456)] {
            let (ix, iy) = mesh.inverseApply(px, py, 800, 600)
            XCTAssertEqual(ix, px)
            XCTAssertEqual(iy, py)
        }
    }

    func testInverseUndoesForwardWarp() {
        let mesh = CalMesh(cols: 3, rows: 3)
        mesh.setOffset(1, 1, 12, -8)   // nudge the center node
        // For a warped mesh, inverse(apply(p)) should return close to p.
        for (px, py) in [(200, 150), (400, 300), (600, 450)] {
            let (fx, fy) = mesh.apply(px, py, 800, 600)
            let (ix, iy) = mesh.inverseApply(fx, fy, 800, 600)
            XCTAssertLessThanOrEqual(abs(ix - px), 2, "x inverse drift too large")
            XCTAssertLessThanOrEqual(abs(iy - py), 2, "y inverse drift too large")
        }
    }
}
