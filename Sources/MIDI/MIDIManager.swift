import CoreMIDI
import Combine

/// Sends MIDI to the Kronos and reads MIDI back from it over CoreMIDI (Mac ⇄ USB/DIN MIDI),
/// independent of the KSCR daemon. Enumerates output destinations + input sources, sends
/// note-on/off, and publishes notes arriving from the selected input source.
@MainActor
final class MIDIManager: ObservableObject {
    struct Endpoint: Identifiable, Hashable {
        let ref: MIDIEndpointRef
        let name: String
        var id: MIDIEndpointRef { ref }
    }

    // Output
    @Published private(set) var destinations: [Endpoint] = []
    @Published var selected: MIDIEndpointRef = 0

    // Input
    @Published private(set) var sources: [Endpoint] = []
    @Published var selectedSource: MIDIEndpointRef = 0 { didSet { connectSource() } }
    @Published private(set) var activeInputNotes: Set<Int> = []

    private var client = MIDIClientRef()
    private var outPort = MIDIPortRef()
    private var inPort = MIDIPortRef()
    private var connectedSource: MIDIEndpointRef = 0

    init() {
        MIDIClientCreate("KronosScreenRemote" as CFString, nil, nil, &client)
        MIDIOutputPortCreate(client, "Out" as CFString, &outPort)
        MIDIInputPortCreateWithBlock(client, "In" as CFString, &inPort) { [weak self] listPtr, _ in
            var events: [(note: Int, on: Bool)] = []
            for packet in listPtr.unsafeSequence() {
                let len = Int(packet.pointee.length)
                withUnsafeBytes(of: packet.pointee.data) { raw in
                    events += Self.parseNoteEvents(bytes: raw, length: len)
                }
            }
            if !events.isEmpty {
                DispatchQueue.main.async { [weak self] in self?.applyInput(events) }
            }
        }
        refresh()
    }

    /// Parse note-on/off events from raw MIDI 1.0 bytes (running status not handled).
    nonisolated static func parseNoteEvents(bytes raw: UnsafeRawBufferPointer, length len: Int) -> [(note: Int, on: Bool)] {
        var events: [(Int, Bool)] = []
        var i = 0
        while i + 2 < len {
            let status = raw[i]
            guard status & 0x80 != 0 else { i += 1; continue }
            let type = status & 0xF0
            if type == 0x90 || type == 0x80 {
                let note = Int(raw[i + 1]), vel = Int(raw[i + 2])
                events.append((note, type == 0x90 && vel > 0))
                i += 3
            } else if type == 0xC0 || type == 0xD0 {
                i += 2
            } else {
                i += 3
            }
        }
        return events
    }

    /// Convenience for tests.
    nonisolated static func parseNoteEvents(_ bytes: [UInt8]) -> [(note: Int, on: Bool)] {
        bytes.withUnsafeBytes { parseNoteEvents(bytes: $0, length: bytes.count) }
    }

    private func applyInput(_ events: [(note: Int, on: Bool)]) {
        for e in events {
            if e.on { activeInputNotes.insert(e.note) } else { activeInputNotes.remove(e.note) }
        }
    }

    // MARK: Enumeration

    /// (Re)enumerate destinations + sources; auto-selects a Kronos endpoint on each side.
    func refresh() {
        var d: [Endpoint] = []
        for i in 0..<MIDIGetNumberOfDestinations() {
            let ep = MIDIGetDestination(i); d.append(Endpoint(ref: ep, name: Self.name(of: ep)))
        }
        destinations = d
        if selected == 0 || !d.contains(where: { $0.ref == selected }) {
            selected = d.first(where: { $0.name.uppercased().contains("KRONOS") })?.ref ?? d.first?.ref ?? 0
        }

        var s: [Endpoint] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let ep = MIDIGetSource(i); s.append(Endpoint(ref: ep, name: Self.name(of: ep)))
        }
        sources = s
        if selectedSource == 0 || !s.contains(where: { $0.ref == selectedSource }) {
            selectedSource = s.first(where: { $0.name.uppercased().contains("KRONOS") })?.ref ?? s.first?.ref ?? 0
        }
    }

    private func connectSource() {
        if connectedSource != 0 { MIDIPortDisconnectSource(inPort, connectedSource); connectedSource = 0 }
        activeInputNotes = []
        if selectedSource != 0 {
            MIDIPortConnectSource(inPort, selectedSource, nil)
            connectedSource = selectedSource
        }
    }

    private static func name(of ep: MIDIEndpointRef) -> String {
        var cf: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(ep, kMIDIPropertyDisplayName, &cf) == noErr,
           let s = cf?.takeRetainedValue() { return s as String }
        return "MIDI \(ep)"
    }

    // MARK: Sending

    func noteOn(_ note: UInt8, velocity: UInt8, channel: Int) {
        send([0x90 | UInt8((channel - 1) & 0x0F), note & 0x7F, velocity & 0x7F])
    }
    func noteOff(_ note: UInt8, channel: Int) {
        send([0x80 | UInt8((channel - 1) & 0x0F), note & 0x7F, 0])
    }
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
