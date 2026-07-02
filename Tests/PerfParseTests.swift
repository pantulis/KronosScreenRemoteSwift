import XCTest
@testable import KronosScreenRemote

final class PerfParseTests: XCTestCase {
    func testSysinfoParse() {
        let base = """
        CPU_PCT=42
        CPU0_PCT=40
        CPU1_PCT=44
        CPU2_PCT=-1
        MEM_TOTAL_KB=2097152
        MEM_AVAIL_KB=1048576
        DISK_TOTAL_MB=60000
        DISK_FREE_MB=45000
        RW2_TOTAL_MB=0
        USB_COUNT=1
        USB0_TOTAL_MB=16000
        USB0_FREE_MB=4000
        UPTIME=3725
        MODE=2
        LOAD=0.15
        TEMP1=55.5
        TEMP2=82.0
        TEMP3=95.0
        FAN1_RPM=2400
        AUDIO_SR=48000
        AUDIO_OUT_CH=6
        AUDIO_RTO=1
        OK
        """
        // Use CRLF line endings to also exercise the \r\n grapheme handling.
        let s = PerfModel.parse(base.replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertEqual(s.cpuOverall, 42)
        XCTAssertEqual(s.cores, [40, 44])           // CPU2=-1 dropped, CPU3 absent
        XCTAssertEqual(s.memTotalMB, 2048)
        XCTAssertEqual(s.memUsedMB, 1024)
        XCTAssertEqual(s.ssd1Total, 60000); XCTAssertEqual(s.ssd1Used, 15000)
        XCTAssertEqual(s.ssd2Total, 0)
        XCTAssertEqual(s.usb.count, 1)
        XCTAssertEqual(s.usb.first?.total, 16000); XCTAssertEqual(s.usb.first?.used, 12000)
        XCTAssertEqual(s.uptimeText, "1h 02m 05s")
        XCTAssertEqual(s.modeText, "Combi")
        XCTAssertEqual(s.load, "0.15")
        XCTAssertEqual(s.temps[0], 55.5); XCTAssertEqual(s.temps[1], 82.0); XCTAssertEqual(s.temps[2], 95.0)
        XCTAssertEqual(s.fanText, "2400 RPM")
        XCTAssertEqual(s.audioText, "48000 Hz  6ch  Active")
    }
}
