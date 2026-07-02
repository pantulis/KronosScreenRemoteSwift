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
        let bw = ww * 0.60, bh = size.height * 0.63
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

    /// Notes arriving from MIDI IN (played on the Kronos) — highlighted in green.
    var highlight = Set<Int>() { didSet { if oldValue != highlight { needsDisplay = true } } }

    private var pressed = Set<Int>()
    private var current: Int?

    override var isFlipped: Bool { true }

    /// Gradient (top, bottom) for a key given its state.
    private func keyColors(down: Bool, input: Bool, black: Bool) -> (NSColor, NSColor) {
        if down {   // local click — blue
            return (NSColor(red: 0.72, green: 0.83, blue: 1.0, alpha: 1),
                    NSColor(red: 0.52, green: 0.70, blue: 0.98, alpha: 1))
        }
        if input {  // incoming from the Kronos — green
            return black ? (NSColor(red: 0.30, green: 0.70, blue: 0.38, alpha: 1),
                            NSColor(red: 0.13, green: 0.42, blue: 0.20, alpha: 1))
                         : (NSColor(red: 0.58, green: 0.92, blue: 0.64, alpha: 1),
                            NSColor(red: 0.38, green: 0.80, blue: 0.48, alpha: 1))
        }
        return black ? (NSColor(white: 0.30, alpha: 1), NSColor(white: 0.04, alpha: 1))
                     : (NSColor(white: 1.0, alpha: 1), NSColor(white: 0.88, alpha: 1))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let size = bounds.size
        ctx.setFillColor(NSColor(white: 0.06, alpha: 1).cgColor)
        ctx.fill(bounds)

        // White keys.
        for (i, note) in layout.whiteNotes.enumerated() {
            let r = layout.whiteRect(i, size).insetBy(dx: 0.6, dy: 0)
            let path = Self.roundedBottom(r, radius: min(4, r.width * 0.25))
            let isDown = pressed.contains(note)
            let (top, bot) = keyColors(down: isDown, input: highlight.contains(note), black: false)
            Self.fillGradient(ctx, path, top, bot)
            // Right-edge shading for separation + subtle 3D.
            ctx.saveGState(); ctx.addPath(path); ctx.clip()
            ctx.setFillColor(NSColor(white: 0.0, alpha: 0.06).cgColor)
            ctx.fill(CGRect(x: r.maxX - 1.5, y: r.minY, width: 1.5, height: r.height))
            ctx.restoreGState()
            if note % 12 == 0 {   // label each C with its octave (C4 = MIDI 60)
                let s = NSAttributedString(string: "C\(note / 12 - 1)", attributes: [
                    .font: NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor(white: 0.55, alpha: 1)])
                s.draw(at: CGPoint(x: r.midX - s.size().width / 2, y: r.maxY - 13))
            }
        }

        // Soft top shadow (as if cast by a felt strip) over the white keys.
        let shadow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                colors: [NSColor(white: 0, alpha: 0.28).cgColor, NSColor(white: 0, alpha: 0).cgColor] as CFArray,
                                locations: [0, 1])!
        ctx.drawLinearGradient(shadow, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 9), options: [])
        // Thin red felt line at the very top.
        ctx.setFillColor(NSColor(red: 0.45, green: 0.09, blue: 0.11, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: 2))

        // Black keys, drawn on top with a drop shadow and rounded bottom.
        for bk in layout.blackKeys {
            let r = layout.blackRect(leftWhite: bk.leftWhite, size)
            let isDown = pressed.contains(bk.note)
            let bh = isDown ? r.height - 3 : r.height          // pressed keys look shorter
            let kr = CGRect(x: r.minX, y: r.minY, width: r.width, height: bh)
            let path = Self.roundedBottom(kr, radius: min(3, kr.width * 0.3))

            // Drop shadow.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 2.5, color: NSColor(white: 0, alpha: 0.5).cgColor)
            ctx.addPath(path); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
            ctx.restoreGState()

            let (top, bot) = keyColors(down: isDown, input: highlight.contains(bk.note), black: true)
            Self.fillGradient(ctx, path, top, bot)
            // Glossy top highlight.
            ctx.saveGState(); ctx.addPath(path); ctx.clip()
            ctx.setFillColor(NSColor(white: 1, alpha: isDown ? 0.25 : 0.14).cgColor)
            ctx.fill(CGRect(x: kr.minX + 1, y: kr.minY + 1, width: kr.width - 2, height: 3))
            ctx.restoreGState()
        }
    }

    /// A rect with only its bottom corners rounded (quad curves avoid flipped-arc pitfalls).
    private static func roundedBottom(_ r: CGRect, radius rad: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - rad))
        p.addQuadCurve(to: CGPoint(x: r.maxX - rad, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + rad, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - rad), control: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }

    private static func fillGradient(_ ctx: CGContext, _ path: CGPath, _ top: NSColor, _ bottom: NSColor) {
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
        let b = path.boundingBoxOfPath
        ctx.drawLinearGradient(g, start: CGPoint(x: b.midX, y: b.minY), end: CGPoint(x: b.midX, y: b.maxY), options: [])
        ctx.restoreGState()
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
    var highlight: Set<Int>
    var onNoteOn: (Int) -> Void
    var onNoteOff: (Int) -> Void

    func makeNSView(context: Context) -> PianoKeyboardNSView { PianoKeyboardNSView() }
    func updateNSView(_ v: PianoKeyboardNSView, context: Context) {
        v.layout = layout
        v.highlight = highlight
        v.onNoteOn = onNoteOn
        v.onNoteOff = onNoteOff
    }
}

/// MIDI keyboard window: destination picker + channel/velocity/octave controls + piano.
struct PianoView: View {
    @ObservedObject var midi: MIDIManager
    @State private var channel = 1
    @State private var velocity = 100.0
    private let startNote = 21              // A0 — full 88-key piano (A0…C8)
    private let whiteCount = 52             // 52 white keys = 88 total

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Picker("MIDI Out", selection: $midi.selected) {
                    Text("None").tag(MIDIEndpointRef(0))
                    ForEach(midi.destinations) { d in Text(d.name).tag(d.ref) }
                }
                .frame(maxWidth: 220)
                Picker("MIDI In", selection: $midi.selectedSource) {
                    Text("None").tag(MIDIEndpointRef(0))
                    ForEach(midi.sources) { s in Text(s.name).tag(s.ref) }
                }
                .frame(maxWidth: 220)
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
                Button("All Notes Off") { midi.allNotesOff(channel: channel) }
                Spacer()
            }
            PianoKeyboard(
                layout: PianoLayout(startNote: startNote, whiteCount: whiteCount),
                highlight: midi.activeInputNotes,
                onNoteOn: { midi.noteOn(UInt8($0), velocity: UInt8(velocity), channel: channel) },
                onNoteOff: { midi.noteOff(UInt8($0), channel: channel) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(10)
    }
}
