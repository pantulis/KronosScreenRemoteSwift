import XCTest
import CoreMIDI
@testable import KronosScreenRemote

final class MIDIInTests: XCTestCase {
    func testParseNoteEvents() {
        // Note On C4 (vel 100), Note On E4 (vel 0 = off), Note Off G4.
        let events = MIDIManager.parseNoteEvents([0x90, 60, 100, 0x90, 64, 0, 0x80, 67, 40])
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events[0].note, 60); XCTAssertTrue(events[0].on)
        XCTAssertEqual(events[1].note, 64); XCTAssertFalse(events[1].on)   // note-on vel0 → off
        XCTAssertEqual(events[2].note, 67); XCTAssertFalse(events[2].on)
    }

    @MainActor
    func testMidiInLoopback() throws {
        // Create a virtual MIDI source and feed the manager's input port from it.
        var client = MIDIClientRef()
        MIDIClientCreate("KSRTestClient" as CFString, nil, nil, &client)
        var src = MIDIEndpointRef()
        guard MIDISourceCreate(client, "KSRTestVirtualSource" as CFString, &src) == noErr else {
            throw XCTSkip("could not create virtual MIDI source")
        }
        defer { MIDIEndpointDispose(src); MIDIClientDispose(client) }

        let mgr = MIDIManager()
        mgr.selectedSource = src                       // connect app input to our virtual source

        let gotOn = expectation(description: "note on received")
        var c = mgr.$activeInputNotes.sink { if $0.contains(72) { gotOn.fulfill() } }

        sendVirtual(src, [0x90, 72, 90])               // Note On C5
        wait(for: [gotOn], timeout: 3)
        XCTAssertTrue(mgr.activeInputNotes.contains(72))
        c.cancel()

        let gotOff = expectation(description: "note off received")
        c = mgr.$activeInputNotes.sink { if !$0.contains(72) { gotOff.fulfill() } }
        sendVirtual(src, [0x80, 72, 0])                // Note Off C5
        wait(for: [gotOff], timeout: 3)
        XCTAssertFalse(mgr.activeInputNotes.contains(72))
        c.cancel()
    }

    private func sendVirtual(_ src: MIDIEndpointRef, _ bytes: [UInt8]) {
        var packet = MIDIPacket(); packet.timeStamp = 0; packet.length = UInt16(bytes.count)
        withUnsafeMutablePointer(to: &packet.data) { t in
            t.withMemoryRebound(to: UInt8.self, capacity: 256) { p in for i in 0..<bytes.count { p[i] = bytes[i] } }
        }
        var list = MIDIPacketList(numPackets: 1, packet: packet)
        MIDIReceived(src, &list)
    }
}
