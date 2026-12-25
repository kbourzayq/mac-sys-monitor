import MonitorCore
import SwiftUI

private enum Palette {
    static let background = color(0xFFFFFF, 0x1E1F22)
    static let ink = color(0x1B1D1C, 0xECEEED)
    // Shades of the text colour, because the panel is translucent and its backdrop varies.
    static let dim = ink.opacity(0.72)
    static let line = ink.opacity(0.14)
    static let track = ink.opacity(0.1)
    static let cpu = color(0x2563D9, 0x5B93F5)
    static let app = color(0x008A7C, 0x12A594)
    static let wired = color(0xC2570C, 0xD9622B)
    static let compressed = color(0x7A4FD0, 0x8B6CF0)
    static let cached = ink.opacity(0.4)
    static let warning = color(0x8F4700, 0xFFB35C)

    private static func color(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) {
            NSColor(hex: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

private let contentWidth: CGFloat = 280

struct PanelView: View {
    let store: Store
    let machine: Machine
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private func reading<T>(_ path: KeyPath<SystemSnapshot, Reading<T>>) -> Reading<T> {
        store.snapshot?[keyPath: path] ?? .unavailable("Waiting for the first reading")
    }

    var body: some View {
        VStack(spacing: 0) {
            section { cpu(reading(\.cpu)) }
            Palette.line.frame(height: 1)
            section { memory(reading(\.memory)) }
            Palette.line.frame(height: 1)
            section { system }
        }
        .font(.system(size: 13))
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        // The popover's own material shows through; the tint keeps text readable over any wallpaper.
        .background(Palette.background.opacity(reduceTransparency ? 1 : 0.5).ignoresSafeArea())
    }

    private func section(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(width: contentWidth)
            .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
    }

    private func header(_ title: String, icon: String, color: Color, @ViewBuilder _ value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            RowIcon(name: icon, color: color).font(.system(size: 15, weight: .medium))
            Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader).padding(.leading, 3)
            Spacer()
            value()
        }
    }

    private func big(_ text: String) -> some View {
        Text(text).font(.system(size: 26, weight: .semibold))
    }

    // MARK: CPU

    @ViewBuilder private func cpu(_ cpu: Reading<CPUUsage>) -> some View {
        header("CPU", icon: "cpu", color: Palette.cpu) { ReadingView(reading: cpu) { big(Format.percent($0.total)) } }
        CPUGraph(history: store.history).padding(.top, 8)
        HStack {
            Text("1 min ago")
            Spacer()
            Text("now")
        }
        .font(.system(size: 11)).foregroundStyle(Palette.dim).padding(.top, 2)
        .accessibilityHidden(true)
        cores(cpu).padding(.vertical, 12)
        Row("Load average", icon: "chart.line.uptrend.xyaxis") {
            ReadingView(reading: reading(\.load)) { load in
                HStack(spacing: 10) {
                    ForEach([(1, load.one), (5, load.five), (15, load.fifteen)], id: \.0) { minutes, value in
                        Text(Format.decimal(value, places: 2))
                            .help(minutes == 1 ? "Last minute" : "Last \(minutes) minutes")
                    }
                }
            }
        }
    }

    private func cores(_ cpu: Reading<CPUUsage>) -> some View {
        let groups = machine.coreGroups
        let gap: CGFloat = 18, spacing: CGFloat = 4
        let count = groups.map(\.cores.count).reduce(0, +)
        let width = (contentWidth - gap * CGFloat(groups.count - 1) - spacing * CGFloat(count - groups.count)) / CGFloat(count)
        return HStack(alignment: .top, spacing: gap) {
            ForEach(groups, id: \.cores) { group in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: spacing) {
                        ForEach(Array(group.cores.enumerated()), id: \.element) { position, core in
                            ReadingView(reading: cpu) { usage in
                                CoreBar(fraction: usage.cores[core])
                                    .help("Core \(core + 1): \(Format.percent(usage.cores[core]))")
                                    .accessibilityElement()
                                    .accessibilityLabel("\(group.name) core \(position + 1)")
                                    .accessibilityValue(Format.percent(usage.cores[core]))
                            }
                            .frame(width: width, height: 36)
                        }
                    }
                    Text(group.name).font(.system(size: 11)).foregroundStyle(Palette.dim).accessibilityHidden(true)
                }
            }
        }
    }

    // MARK: Memory

    @ViewBuilder private func memory(_ memory: Reading<MemoryUsage>) -> some View {
        let parts: [(name: String, bytes: KeyPath<MemoryUsage, UInt64>, color: Color)] = [
            ("App", \.app, Palette.app), ("Wired", \.wired, Palette.wired),
            ("Compressed", \.compressed, Palette.compressed), ("Cached", \.cached, Palette.cached),
        ]
        header("Memory", icon: "memorychip", color: Palette.app) {
            ReadingView(reading: memory) { usage in
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    big(Format.decimal(Double(usage.used) / 1_073_741_824, places: 1))
                    Text("of \(usage.total / 1_073_741_824) GB").foregroundStyle(Palette.dim)
                }
                .accessibilityElement(children: .combine)
            }
        }
        if let usage = memory.value {
            HStack(spacing: 2) {
                ForEach(parts, id: \.name) { part in
                    part.color.frame(width: contentWidth * Double(usage[keyPath: part.bytes]) / Double(usage.total))
                }
            }
            .frame(width: contentWidth, height: 14, alignment: .leading)
            .background(Palette.track)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .padding(.top, 12)
            .accessibilityHidden(true)
        }
        Spacer().frame(height: 8)
        ForEach(parts, id: \.name) { part in
            Row(part.name, icon: "square.fill", iconColor: part.color) {
                ReadingView(reading: memory) { Text(Format.gigabytes($0[keyPath: part.bytes])) }
            }
        }
        Row("Swap", icon: "arrow.left.arrow.right") { ReadingView(reading: reading(\.swapUsed)) { Text(Format.gigabytes($0)) } }
        Row("Pressure", icon: "gauge.with.dots.needle.50percent") {
            ReadingView(reading: reading(\.pressure)) { StateText(text: $0.label, isWarning: $0 != .normal) }
        }
    }

    // MARK: System

    @ViewBuilder private var system: some View {
        let thermal = reading(\.thermal)
        let isHot = thermal.value == .serious || thermal.value == .critical
        Row("Thermal state", icon: "thermometer.medium", iconColor: isHot ? Palette.warning : Palette.dim) {
            ReadingView(reading: thermal) {
                StateText(text: $0.label, isWarning: isHot)
            }
        }
        HStack(spacing: 8) {
            RowIcon(name: "laptopcomputer", color: Palette.dim)
            ReadingView(reading: machine.chip) { Text($0) }
            Spacer()
            ReadingView(reading: reading(\.uptime)) { Text("Up \(Format.uptime($0))").foregroundStyle(Palette.dim) }
        }
        .frame(height: 22)
    }
}

/// Shows the value, or "—" with the reason when there is none.
private struct ReadingView<Value: Sendable, Content: View>: View {
    let reading: Reading<Value>
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        switch reading {
        case .value(let value): content(value)
        case .unavailable(let reason):
            Text("—").foregroundStyle(Palette.dim).help(reason).accessibilityLabel("Unavailable. \(reason)")
        }
    }
}

/// Decorative: the text beside it says the same, so VoiceOver skips it.
private struct RowIcon: View {
    let name: String
    let color: Color

    var body: some View {
        Image(systemName: name)
            .imageScale(name == "square.fill" ? .small : .medium)
            .foregroundStyle(color)
            .frame(width: 18)
            .accessibilityHidden(true)
    }
}

private struct Row<Value: View>: View {
    let title: String
    let icon: String
    let iconColor: Color
    let value: Value

    init(_ title: String, icon: String, iconColor: Color = Palette.dim, @ViewBuilder value: () -> Value) {
        self.title = title
        self.icon = icon
        self.iconColor = iconColor
        self.value = value()
    }

    var body: some View {
        HStack(spacing: 8) {
            RowIcon(name: icon, color: iconColor)
            Text(title)
            Spacer()
            value
        }
        .frame(height: 22)
        .accessibilityElement(children: .combine)
    }
}

private struct StateText: View {
    let text: String
    let isWarning: Bool

    var body: some View {
        if isWarning {
            Text("▲ \(text)").fontWeight(.semibold).foregroundStyle(Palette.warning).accessibilityLabel("Warning: \(text)")
        } else {
            Text(text)
        }
    }
}

private struct CoreBar: View {
    let fraction: Double

    var body: some View {
        Palette.track
            .overlay(alignment: .bottom) {
                UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                    .fill(Palette.cpu)
                    .frame(height: 36 * fraction)
            }
            .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}

private struct CPUGraph: View {
    let history: [CPUPoint]

    var body: some View {
        Canvas { context, size in
            let top: CGFloat = 2, bottom = size.height - 2
            for y in [top, size.height / 2, bottom] {
                context.fill(Path(CGRect(x: 0, y: y - 0.5, width: size.width, height: 1)), with: .color(Palette.line))
            }
            guard let now = history.last?.time else { return }
            for segment in Store.segments(history) {
                let points = segment.map { point in
                    CGPoint(x: size.width * (1 - (now - point.time) / Store.historyLength),
                            y: bottom - (bottom - top) * point.total)
                }
                var line = Path()
                line.addLines(points)
                // A lone reading between two gaps still shows, as a dot.
                if points.count == 1 { line.addLine(to: points[0]) }
                var area = line
                area.addLine(to: CGPoint(x: points[points.count - 1].x, y: bottom))
                area.addLine(to: CGPoint(x: points[0].x, y: bottom))
                area.closeSubpath()
                context.fill(area, with: .color(Palette.cpu.opacity(0.14)))
                context.stroke(line, with: .color(Palette.cpu), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(height: 64)
        .accessibilityElement()
        .accessibilityLabel("CPU use, last minute")
        .accessibilityValue(summary)
    }

    private var summary: String {
        let totals = history.compactMap(\.total)
        guard let low = totals.min(), let high = totals.max() else { return "No readings yet" }
        return "Between \(Format.percent(low)) and \(Format.percent(high))"
    }
}
