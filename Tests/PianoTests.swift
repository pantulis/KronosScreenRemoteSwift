import XCTest
@testable import KronosScreenRemote

final class PianoTests: XCTestCase {
    func testLayoutAndHitTest() {
        let layout = PianoLayout(startNote: 48, whiteCount: 21)   // C3, 3 octaves
        let size = CGSize(width: 210, height: 100)                // whiteWidth = 10

        XCTAssertEqual(layout.whiteNotes.first, 48)
        XCTAssertEqual(layout.whiteNotes.count, 21)
        XCTAssertEqual(layout.whiteNotes.prefix(8).map { $0 }, [48, 50, 52, 53, 55, 57, 59, 60])

        // First-octave black keys: C#3 D#3 F#3 G#3 A#3 = 49,51,54,56,58 (not 53=F, not 60=C).
        let blacks = layout.blackKeys.map { $0.note }
        XCTAssertEqual(Array(blacks.prefix(5)), [49, 51, 54, 56, 58])

        // White key hit-test (lower area, below the black overlay).
        XCTAssertEqual(layout.note(at: CGPoint(x: 5, y: 90), size: size), 48)   // C3
        XCTAssertEqual(layout.note(at: CGPoint(x: 25, y: 90), size: size), 52)  // E3

        // Black key hit-test (upper area over the C/D boundary → C#3=49).
        XCTAssertEqual(layout.note(at: CGPoint(x: 10, y: 20), size: size), 49)
    }
}
