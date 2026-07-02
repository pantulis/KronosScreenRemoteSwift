import SwiftUI

/// Performance dashboard window — port of perf_window.py `PerformanceWindow`.
struct PerfView: View {
    @StateObject private var model = PerfModel()

    // Palette (perf_window.py constants).
    private let cpuLine = Color(red: 0x88/255, green: 0xAA/255, blue: 0xDD/255)
    private let cpuArea = Color(red: 0x1A/255, green: 0x30/255, blue: 0x55/255)
    private let grid = Color(red: 0x33/255, green: 0x33/255, blue: 0x33/255)
    private let dim = Color(red: 0x88/255, green: 0x88/255, blue: 0x88/255)
    private let memColor = Color(red: 0xAA/255, green: 0xCC/255, blue: 0x88/255)
    private let ssdColor = Color(red: 0xDD/255, green: 0xAA/255, blue: 0x55/255)
    private let usbColor = Color(red: 0x88/255, green: 0xDD/255, blue: 0xDD/255)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            group("CPU") {
                cpuGraph.frame(height: 60)
                bar("Overall", pct: model.snapshot.cpuOverall, color: cpuLine)
                ForEach(Array(model.snapshot.cores.enumerated()), id: \.offset) { idx, v in
                    bar("  CPU\(idx)", pct: v, color: cpuLine)
                }
            }
            group("Memory") {
                bar("Kernel Memory", used: model.snapshot.memUsedMB, total: model.snapshot.memTotalMB, color: memColor)
            }
            group("Storage") {
                bar("SSD1", used: model.snapshot.ssd1Used, total: model.snapshot.ssd1Total, color: ssdColor)
                if model.snapshot.ssd2Total > 0 {
                    bar("SSD2", used: model.snapshot.ssd2Used, total: model.snapshot.ssd2Total, color: ssdColor)
                }
                ForEach(Array(model.snapshot.usb.enumerated()), id: \.offset) { idx, u in
                    bar("USB\(idx)", used: u.used, total: u.total, color: usbColor)
                }
            }
            group("System") {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                    row("Uptime", model.snapshot.uptimeText)
                    row("Mode", model.snapshot.modeText)
                    row("Load avg", model.snapshot.load)
                    tempRow("Temp 1", model.snapshot.temps[0])
                    tempRow("Temp 2", model.snapshot.temps[1])
                    tempRow("Temp 3", model.snapshot.temps[2])
                    row("Fan 1", model.snapshot.fanText)
                    row("Audio", model.snapshot.audioText)
                }
            }
            Spacer()
            HStack {
                Circle().fill(model.connected ? .green : .red).frame(width: 8, height: 8)
                Text(model.connected ? "Connected" : "Not connected").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("Update:").font(.caption).foregroundStyle(dim)
                Picker("", selection: $model.intervalIndex) {
                    ForEach(Array(PerfModel.intervals.enumerated()), id: \.offset) { i, iv in
                        Text(iv.0).tag(i)
                    }
                }.labelsHidden().frame(width: 80)
            }
        }
        .padding(12)
        .frame(minWidth: 420, minHeight: 540)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    // MARK: Pieces

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color(red: 0x88/255, green: 0xAA/255, blue: 0xDD/255))
            content()
        }
        .padding(8)
        .background(Color(red: 0x25/255, green: 0x25/255, blue: 0x25/255), in: RoundedRectangle(cornerRadius: 3))
    }

    private var cpuGraph: some View {
        let history = model.cpuHistory
        return Canvas { ctx, size in
            for f in [0.25, 0.5, 0.75] {
                let y = (1 - f) * size.height
                var p = Path(); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(grid), lineWidth: 1)
            }
            let n = history.count
            guard n > 1 else { return }
            let step = size.width / CGFloat(n - 1)
            func pt(_ i: Int) -> CGPoint {
                CGPoint(x: CGFloat(i) * step, y: (1 - history[i] / 100) * size.height)
            }
            var area = Path(); area.move(to: CGPoint(x: 0, y: size.height))
            for i in 0..<n { area.addLine(to: pt(i)) }
            area.addLine(to: CGPoint(x: size.width, y: size.height)); area.closeSubpath()
            ctx.fill(area, with: .color(cpuArea))
            var line = Path(); line.move(to: pt(0))
            for i in 1..<n { line.addLine(to: pt(i)) }
            ctx.stroke(line, with: .color(cpuLine), lineWidth: 1.5)
        }
        .background(Color(red: 0x25/255, green: 0x25/255, blue: 0x25/255))
    }

    private func bar(_ label: String, pct: Double, color: Color) -> some View {
        barRow(label, fraction: pct >= 0 ? pct / 100 : 0, value: pct >= 0 ? "\(Int(pct))%" : "—", color: color)
    }
    private func bar(_ label: String, used: Int, total: Int, color: Color) -> some View {
        barRow(label, fraction: total > 0 ? Double(used) / Double(total) : 0,
               value: total > 0 ? "\(Int(Double(used) * 100 / Double(total)))%" : "—", color: color)
    }
    private func barRow(_ label: String, fraction: Double, value: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 11)).foregroundStyle(dim).frame(width: 84, alignment: .leading)
            ProgressView(value: min(1, max(0, fraction))).tint(color)
            Text(value).font(.system(size: 11)).frame(width: 40, alignment: .trailing)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text("\(label):").font(.system(size: 11)).foregroundStyle(dim).frame(width: 90, alignment: .leading)
            Text(value).font(.system(size: 11))
        }
    }
    private func tempRow(_ label: String, _ temp: Double?) -> some View {
        let color: Color = temp.map { $0 >= 90 ? .red : ($0 >= 80 ? .orange : .primary) } ?? .primary
        return GridRow {
            Text("\(label):").font(.system(size: 11)).foregroundStyle(dim).frame(width: 90, alignment: .leading)
            Text(temp.map { String(format: "%.1f °C", $0) } ?? "—").font(.system(size: 11)).foregroundStyle(color)
        }
    }
}
