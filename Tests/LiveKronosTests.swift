import XCTest
@testable import KronosScreenRemote

/// Live integration test against a real Kronos daemon. Opt-in: only runs when the
/// environment variable `KRONOS_HOST` is set (e.g. `KRONOS_HOST=192.168.100.15`), so
/// ordinary offline test runs skip it.
final class LiveKronosTests: XCTestCase {
    private var host: String? { ProcessInfo.processInfo.environment["KRONOS_HOST"] }

    func testHandshakeAndFrameDecode() throws {
        guard let host else {
            throw XCTSkip("KRONOS_HOST not set — skipping live hardware test")
        }
        let user = ProcessInfo.processInfo.environment["KRONOS_USER"] ?? "kronos"
        let pass = ProcessInfo.processInfo.environment["KRONOS_PASS"] ?? "kronos"

        let client = StreamClient(host: host, port: 7373, pullMode: false, fps: 9,
                                  username: user, password: pass)
        try client.connectAndHandshake()

        print("[live] handshake OK: \(client.width)x\(client.height), palette=\(client.palette.count)")
        XCTAssertEqual(client.width, 800)
        XCTAssertEqual(client.height, 600)
        XCTAssertEqual(client.palette.count, 256)

        let gotFrame = expectation(description: "received at least one decoded frame")
        var frameCount = 0
        var nonZeroPixels = 0
        client.onFrame = { frame in
            frameCount += 1
            if frameCount == 1 {
                nonZeroPixels = frame.reduce(0) { $0 + ($1 != 0 ? 1 : 0) }
                gotFrame.fulfill()
            }
        }
        client.start()

        wait(for: [gotFrame], timeout: 10)
        client.stop()

        print("[live] frames=\(frameCount), first-frame non-zero pixels=\(nonZeroPixels)")
        XCTAssertGreaterThan(frameCount, 0)
        XCTAssertGreaterThan(nonZeroPixels, 0, "frame decoded to all-zero — decode likely wrong")
    }

    func testControlVersionQuery() throws {
        guard let host else {
            throw XCTSkip("KRONOS_HOST not set — skipping live hardware test")
        }
        let reply = ControlClient.shared.query(host: host, port: 7374, "VERSION", timeoutMs: 3000)
        print("[live] VERSION reply: \(reply ?? "<nil>")")
        XCTAssertNotNil(reply, "no reply to VERSION query")
    }
}
