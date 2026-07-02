import XCTest
@testable import KronosScreenRemote

final class VuMeterTests: XCTestCase {
    func testDbToFrac() {
        XCTAssertEqual(AudioMeter.dbToFrac(-60), 0.0, accuracy: 1e-9)
        XCTAssertEqual(AudioMeter.dbToFrac(0), 1.0, accuracy: 1e-9)
        XCTAssertEqual(AudioMeter.dbToFrac(-12), 0.6, accuracy: 1e-9)   // segment boundary
        XCTAssertEqual(AudioMeter.dbToFrac(-6), 0.8, accuracy: 1e-9)    // top segment midpoint
        XCTAssertEqual(AudioMeter.dbToFrac(-36), 0.3, accuracy: 1e-9)   // bottom segment midpoint
        XCTAssertEqual(AudioMeter.dbToFrac(-100), 0.0, accuracy: 1e-9)  // clamped
        XCTAssertEqual(AudioMeter.dbToFrac(10), 1.0, accuracy: 1e-9)    // clamped
    }

    func testDbfs() {
        // Full-scale sine-ish: constant 1.0 samples → rms 1.0 → 0 dBFS.
        var full = [Float](repeating: 1.0, count: 256)
        XCTAssertEqual(full.withUnsafeBufferPointer { AudioMeter.dbfs($0.baseAddress!, 256) }, 0.0, accuracy: 0.01)
        // Silence → very negative (epsilon floor ~ -120 dB).
        var silent = [Float](repeating: 0.0, count: 256)
        XCTAssertLessThan(silent.withUnsafeBufferPointer { AudioMeter.dbfs($0.baseAddress!, 256) }, -100)
        _ = full; _ = silent
    }
}
