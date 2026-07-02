import CoreMIDI
import Combine

/// Sends MIDI to the Kronos over CoreMIDI (Mac → USB/DIN MIDI), independent of the KSCR
/// daemon. Enumerates output destinations and sends note-on/off + control messages.
@MainActor
final class MIDIManager: ObservableObject {
    struct Destination: Identifiable, Hashable {
        let ref: MIDIEndpointRef
        let name: String
        var id: MIDIEndpointRef { ref }
    }

    @Published private(set) var destinations: [Destination] = []
    @Published var selected: MIDIEndpointRef = 0        // 0 = none

    private var client = MIDIClientRef()
    private var outPort = MIDIPortRef()

    init() {
        MIDIClientCreate("KronosScreenRemote" as CFString, nil, nil, &client)
        MIDIOutputPortCreate(client, "Out" as CFString, &outPort)
        refresh()
    }

    /// (Re)enumerate MIDI output destinations; auto-selects the Kronos if present.
    func refresh() {
        var out: [Destination] = []
        for i in 0..<MIDIGetNumberOfDestinations() {
            let ep = MIDIGetDestination(i)
            out.append(Destination(ref: ep, name: Self.name(of: ep)))
        }
        destinations = out
        if selected == 0 || !out.contains(where: { $0.ref == selected }) {
            selected = out.first(where: { $0.name.uppercased().contains("KRONOS") })?.ref ?? out.first?.ref ?? 0
        }
    }

    private static func name(of ep: MIDIEndpointRef) -> String {
        var cf: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(ep, kMIDIPropertyDisplayName, &cf) == noErr,
           let s = cf?.takeRetainedValue() { return s as String }
        return "MIDI \(ep)"
    }

    // MARK: Sending

    /// channel is 1…16; note/velocity 0…127.
    func noteOn(_ note: UInt8, velocity: UInt8, channel: Int) {
        send([0x90 | UInt8((channel - 1) & 0x0F), note & 0x7F, velocity & 0x7F])
    }
    func noteOff(_ note: UInt8, channel: Int) {
        send([0x80 | UInt8((channel - 1) & 0x0F), note & 0x7F, 0])
    }
    /// All-notes-off (CC 123) — panic.
    func allNotesOff(channel: Int) {
        send([0xB0 | UInt8((channel - 1) & 0x0F), 123, 0])
    }

    func send(_ bytes: [UInt8]) {
        guard selected != 0, !bytes.isEmpty, bytes.count <= 256 else { return }
        var packet = MIDIPacket()
        packet.timeStamp = 0
        packet.length = UInt16(bytes.count)
        withUnsafeMutablePointer(to: &packet.data) { tuple in
            tuple.withMemoryRebound(to: UInt8.self, capacity: 256) { p in
                for i in 0..<bytes.count { p[i] = bytes[i] }
            }
        }
        var list = MIDIPacketList(numPackets: 1, packet: packet)
        MIDISend(outPort, selected, &list)
    }
}
