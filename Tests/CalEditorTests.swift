import XCTest
@testable import KronosScreenRemote

final class CalEditorTests: XCTestCase {
    @MainActor
    func testNodeDragShiftsTouchMappingAndUndo() {
        let cal = CalEditor()
        cal.setGrid(5)                                   // identity 5x5
        let before = cal.mesh.inverseApply(400, 300, 800, 600)

        cal.beginNodeDrag((2, 2))                        // centre node ~ (400,300)
        cal.updateNodeDrag(frameX: 440, frameY: 330)     // warp it
        cal.endNodeDrag()
        let after = cal.mesh.inverseApply(400, 300, 800, 600)
        XCTAssertFalse(before == after, "editing the mesh should change the touch mapping")

        cal.undo()                                       // restores the node offset
        let undone = cal.mesh.inverseApply(400, 300, 800, 600)
        XCTAssertTrue(undone == before, "undo should restore the mapping")

        cal.redo()
        let redone = cal.mesh.inverseApply(400, 300, 800, 600)
        XCTAssertTrue(redone == after, "redo should reapply the edit")
    }

    func testCalStoreRoundTrip() throws {
        let url = SettingsStore.shared.configDirectory.appendingPathComponent("cal_data.json")
        let backup = try? Data(contentsOf: url)
        defer {
            if let backup { try? backup.write(to: url) }
            else { try? FileManager.default.removeItem(at: url) }
        }
        let mesh = CalMesh(cols: 4, rows: 4)
        mesh.setOffset(1, 1, 10, -5)
        mesh.setOffset(3, 0, 7, 3)
        let dots = [CalBiasDot(nx: 100, ny: 200), CalBiasDot(nx: 700, ny: 10)]
        CalStore.save(mesh, dots)

        let (m2, d2) = CalStore.load()
        XCTAssertEqual(m2.cols, 4)
        XCTAssertEqual(m2.getOffset(1, 1).0, 10)
        XCTAssertEqual(m2.getOffset(1, 1).1, -5)
        XCTAssertEqual(m2.getOffset(3, 0).0, 7)
        XCTAssertEqual(m2.getOffset(0, 0).0, 0)   // sparse: identity nodes preserved
        XCTAssertEqual(d2, dots)
    }
}
