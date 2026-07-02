import SwiftUI
import AppKit
import CoreMIDI

/// Piano-key geometry + hit-testing (pure, unit-tested).
struct PianoLayout: Equatable {
    var startNote: Int      // must be a white key (C by default)
    var whiteCount: Int

    static func isBlack(_ note: Int) -> Bool {
        [1, 3, 6, 8, 10].contains(((note % 12) + 12) % 12)
    }

    /// The `whiteCount` white-key MIDI notes, ascending from `startNote`.
    var whiteNotes: [Int] {
        var out: [Int] = []
        var n = startNote
        while out.count < whiteCount {
            if !Self.isBlack(n) { out.append(n) }
            n += 1
        }
        return out
    }

    /// Black keys as (note, index of the white key to their left).
    var blackKeys: [(note: Int, leftWhite: Int)] {
        let whites = whiteNotes
        var out: [(Int, Int)] = []
        for (i, wn) in whites.enumerated() where i < whites.count - 1 && Self.isBlack(wn + 1) {
            out.append((wn + 1, i))
        }
        return out
    }

    func whiteWidth(_ w: CGFloat) -> CGFloat { w / CGFloat(whiteCount) }

    func whiteRect(_ i: Int, _ size: CGSize) -> CGRect {
        let ww = whiteWidth(size.width)
        return CGRect(x: CGFloat(i) * ww, y: 0, width: ww, height: size.height)
    }
    func blackRect(leftWhite i: Int, _ size: CGSize) -> CGRect {
        let ww = whiteWidth(size.width)
        let bw = ww * 0.62, bh = size.height * 0.6
        return CGRect(x: CGFloat(i + 1) * ww - bw / 2, y: 0, width: bw, height: bh)
    }

    /// Hit-test a point (flipped view coords, y from top) → MIDI note, or nil.
    func note(at p: CGPoint, size: CGSize) -> Int? {
        for bk in blackKeys where blackRect(leftWhite: bk.leftWhite, size).contains(p) { return bk.note }
        let idx = Int(p.x / whiteWidth(size.width))
        let whites = whiteNotes
        return (0..<whites.count).contains(idx) ? whites[idx] : nil
    }
}

/// AppKit piano keyboard: draws keys, plays notes on click/drag (glissando).
final class PianoKeyboardNSView: NSView {
    var layout = PianoLayout(startNote: 48, whiteCount: 21) { didSet { needsDisplay = true } }
    var onNoteOn: ((Int) -> Void)?
    var onNoteOff: ((Int) -> Void)?

    private var pressed = Set<Int>()
    private var current: Int?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let size = bounds.size
        // White keys.
        for (i, note) in layout.whiteNotes.enumerated() {
            let r = layout.whiteRect(i, size)
            ctx.setFillColor((pressed.contains(note) ? NSColor(red: 0.55, green: 0.75, blue: 1, alpha: 1) : .white).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(NSColor(white: 0.3, alpha: 1).cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5))
            if note % 12 == 0 {   // label C notes with octave (C3 = MIDI 48)
                let s = NSAttributedString(string: "C\(note / 12 - 1)", attributes: [
                    .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.gray])
                s.draw(at: CGPoint(x: r.minX + 2, y: r.maxY - 14))
            }
        }
        // Black keys on top.
        for bk in layout.blackKeys {
            let r = layout.blackRect(leftWhite: bk.leftWhite, size)
            ctx.setFillColor((pressed.contains(bk.note) ? NSColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1) : .black).cgColor)
            ctx.fill(r)
        }
    }

    private func loc(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func mouseDown(with event: NSEvent) { play(layout.note(at: loc(event), size: bounds.size)) }

    override func mouseDragged(with event: NSEvent) {
        let n = layout.note(at: loc(event), size: bounds.size)
        if n != current { play(n) }
    }

    override func mouseUp(with event: NSEvent) { play(nil) }

    /// Switch the currently-sounding note to `note` (nil = release).
    private func play(_ note: Int?) {
        if note == current { return }
        if let c = current { pressed.remove(c); onNoteOff?(c) }
        current = note
        if let n = note { pressed.insert(n); onNoteOn?(n) }
        needsDisplay = true
    }
}

struct PianoKeyboard: NSViewRepresentable {
    var layout: PianoLayout
    var onNoteOn: (Int) -> Void
    var onNoteOff: (Int) -> Void

    func makeNSView(context: Context) -> PianoKeyboardNSView { PianoKeyboardNSView() }
    func updateNSView(_ v: PianoKeyboardNSView, context: Context) {
        v.layout = layout
        v.onNoteOn = onNoteOn
        v.onNoteOff = onNoteOff
    }
}

/// MIDI keyboard window: destination picker + channel/velocity/octave controls + piano.
struct PianoView: View {
    @ObservedObject var midi: MIDIManager
    @State private var channel = 1
    @State private var velocity = 100.0
    @State private var startNote = 48       // C3
    private let whiteCount = 21             // 3 octaves

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Picker("MIDI Out", selection: $midi.selected) {
                    Text("None").tag(MIDIEndpointRef(0))
                    ForEach(midi.destinations) { d in Text(d.name).tag(d.ref) }
                }
                .frame(maxWidth: 260)
                Button { midi.refresh() } label: { Image(systemName: "arrow.clockwise") }
                Spacer()
            }
            HStack(spacing: 14) {
                Picker("Ch", selection: $channel) {
                    ForEach(1...16, id: \.self) { Text("\($0)").tag($0) }
                }.frame(width: 90)
                HStack {
                    Text("Vel").font(.caption)
                    Slider(value: $velocity, in: 1...127).frame(width: 120)
                    Text("\(Int(velocity))").font(.caption.monospacedDigit()).frame(width: 28)
                }
                Stepper("Octave", onIncrement: { shiftOctave(1) }, onDecrement: { shiftOctave(-1) })
                    .fixedSize()
                Button("All Notes Off") { midi.allNotesOff(channel: channel) }
                Spacer()
            }
            PianoKeyboard(
                layout: PianoLayout(startNote: startNote, whiteCount: whiteCount),
                onNoteOn: { midi.noteOn(UInt8($0), velocity: UInt8(velocity), channel: channel) },
                onNoteOff: { midi.noteOff(UInt8($0), channel: channel) }
            )
            .frame(minHeight: 140)
        }
        .padding(12)
        .frame(minWidth: 720, minHeight: 240)
    }

    private func shiftOctave(_ delta: Int) {
        startNote = max(0, min(108, startNote + delta * 12))
    }
}
