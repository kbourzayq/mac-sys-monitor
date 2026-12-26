import MonitorCore
import SwiftUI

enum Palette {
    typealias Hue = (light: Int, dark: Int)
    static let blue: Hue = (0x2563D9, 0x5B93F5), teal: Hue = (0x008A7C, 0x12A594), indigo: Hue = (0x5B4BD6, 0x8E83FF)
    static let red: Hue = (0xC93A3A, 0xFF6B62), cyan: Hue = (0x0A7FA3, 0x3CC4E8), yellow: Hue = (0x9A6A00, 0xF2C230)
    static let green: Hue = (0x2E8B45, 0x55C870), orange: Hue = (0xC2570C, 0xD9622B)

    static let background = color(0xFFFFFF, 0x1E1F22)
    static let ink = color(0x1B1D1C, 0xECEEED)
    // Shades of the text colour, because the panel is translucent and its backdrop varies.
    static let dim = ink.opacity(0.72)
    static let line = ink.opacity(0.14)
    static let track = ink.opacity(0.1)
    static let cpu = color(blue)
    static let app = color(teal)
    static let wired = color(orange)
    static let compressed = color(0x7A4FD0, 0x8B6CF0)
    static let cached = ink.opacity(0.4)
    static let warning = color(0x8F4700, 0xFFB35C)

    static func color(_ hue: Hue) -> Color { color(hue.light, hue.dark) }

    private static func color(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) {
            NSColor(hex: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

let contentWidth: CGFloat = 360

struct PanelView: View {
    let store: Store
    let machine: Machine
    let openDashboard: () -> Void
    let openSettings: () -> Void
    let openAnalysis: () -> Void
    let openProcesses: () -> Void
    var isInNotch = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var chosen = PanelPage.system

    /// The chosen page can be hidden in Settings while the notch keeps this view.
    private var page: PanelPage { store.preferences.hiddenPages.contains(chosen) ? .system : chosen }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Segments(selection: Binding { page } set: { chosen = $0 }, icon: \.icon,
                         items: machine.pages.filter { !store.preferences.hiddenPages.contains($0) })
                button("Dashboard", icon: "chart.xyaxis.line", action: openDashboard)
                button("Settings", icon: "gearshape", action: openSettings)
            }
            .frame(width: contentWidth)
            .padding(.top, 12)
            ForEach(store.alerts, id: \.self) { AlertMessage(alert: $0) }
            switch page {
            case .system: SystemPage(store: store, machine: machine)
            case .apps: AppsPage(store: store, hasLid: machine.hasBattery, openProcesses: openProcesses)
            case .sensors: SensorsPage(store: store, machine: machine)
            case .network: NetworkPage(store: store)
            case .disk: DiskPage(store: store, openAnalysis: openAnalysis)
            case .battery: BatteryPage(store: store)
            case .dev: DevPage(store: store)
            }
        }
        .onChange(of: page) { store.open(page) }
        .font(.system(size: 13))
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        // The popover's own material shows through; the tint keeps text readable over any wallpaper.
        .background(isInNotch ? .clear : Palette.background.opacity(reduceTransparency ? 1 : 0.5), ignoresSafeAreaEdges: .all)
    }

    private func button(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).foregroundStyle(Palette.dim).frame(width: 22, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

extension PanelPage {
    var icon: (name: String, hue: Palette.Hue) {
        switch self {
        case .system: ("cpu", Palette.blue)
        case .apps: ("square.stack.3d.up", Palette.teal)
        case .sensors: ("thermometer.medium", Palette.red)
        case .network: ("network", Palette.indigo)
        case .disk: ("internaldrive", Palette.orange)
        case .battery: ("battery.75percent", Palette.green)
        case .dev: ("terminal", Palette.indigo)
        }
    }
}

/// Used by the panel and Settings, with icons, and by the Dashboard, without.
struct Segments<Item: RawRepresentable<String> & CaseIterable & Hashable>: View {
    @Binding var selection: Item
    var icon: ((Item) -> (name: String, hue: Palette.Hue))?
    /// Puts the icon beside the text instead of above it.
    var isOneLine = false
    var items = Array(Item.allCases)
    var title: (Item) -> String = \.rawValue

    var body: some View {
        let layout = isOneLine ? AnyLayout(HStackLayout(spacing: 5)) : AnyLayout(VStackLayout(spacing: 2))
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                Button { selection = item } label: {
                    layout {
                        if let icon = icon?(item) {
                            Image(systemName: icon.name)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(item == selection ? Palette.color(icon.hue) : Palette.dim)
                                .frame(height: 17)
                                .accessibilityHidden(true)
                        }
                        Text(title(item))
                            .font(.system(size: icon == nil || isOneLine ? 12 : 11, weight: item == selection ? .semibold : .regular))
                            .foregroundStyle(item == selection ? Palette.ink : Palette.dim)
                            .fixedSize()
                    }
                    .padding(.horizontal, 3)
                    .frame(maxWidth: .infinity).frame(height: icon == nil ? 24 : isOneLine ? 28 : 38)
                    .background(item == selection ? Palette.line : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == selection ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct AlertMessage: View {
    let alert: SystemAlert

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RowIcon(name: alert.icon, color: Palette.warning).font(.system(size: 15, weight: .medium))
            VStack(alignment: .leading, spacing: 2) {
                Text(alert.title).fontWeight(.semibold)
                Text(alert.advice).font(.system(size: 12)).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: contentWidth)
        .background(Palette.warning.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
    }
}

private struct SystemPage: View {
    let store: Store
    let machine: Machine

    private func reading<T>(_ path: KeyPath<SystemSnapshot, Reading<T>>) -> Reading<T> {
        store.snapshot?[keyPath: path] ?? .unavailable("Waiting for the first reading")
    }

    var body: some View {
        VStack(spacing: 0) {
            PanelSection { cpu(reading(\.cpu)) }
            Palette.line.frame(height: 1)
            PanelSection { memory(reading(\.memory)) }
            Palette.line.frame(height: 1)
            PanelSection { system }
            Palette.line.frame(height: 1)
            PanelSection { SlowView(store: store) }
        }
    }

    private func big(_ text: String) -> some View {
        Text(text).font(.system(size: 26, weight: .semibold))
    }

    // MARK: CPU

    @ViewBuilder private func cpu(_ cpu: Reading<CPUUsage>) -> some View {
        SectionHeader("CPU", icon: "cpu", color: Palette.cpu) { ReadingView(reading: cpu) { big(Format.percent($0.total)) } }
        LastMinuteGraph(history: store.history, series: [.init(color: Palette.cpu, isFilled: true, value: \.cpu)], fullScale: 1,
                        label: "CPU use, last minute", summary: cpuSummary)
            .padding(.top, 8)
        cores(cpu).padding(.vertical, 12)
        Row("Load average", icon: "chart.line.uptrend.xyaxis", iconColor: Palette.cpu) {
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

    private var cpuSummary: String {
        let totals = store.history.compactMap(\.cpu)
        guard let low = totals.min(), let high = totals.max() else { return "No readings yet" }
        return "Between \(Format.percent(low)) and \(Format.percent(high))"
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
        SectionHeader("Memory", icon: "memorychip", color: Palette.app) {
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
        Row("Swap", icon: "arrow.left.arrow.right", iconColor: Palette.color(Palette.indigo)) { ReadingView(reading: reading(\.swapUsed)) { Text(Format.gigabytes($0)) } }
        Row("Pressure", icon: "gauge.with.dots.needle.50percent", iconColor: Palette.color(Palette.cyan)) {
            ReadingView(reading: reading(\.pressure)) { StateText(text: $0.label, isWarning: $0 != .normal) }
        }
    }

    // MARK: System

    @ViewBuilder private var system: some View {
        let thermal = reading(\.thermal)
        let isHot = thermal.value == .serious || thermal.value == .critical
        Row("Thermal state", icon: "thermometer.medium", iconColor: isHot ? Palette.warning : Palette.color(Palette.red)) {
            ReadingView(reading: thermal) {
                StateText(text: $0.label, isWarning: isHot)
            }
        }
        HStack(spacing: 8) {
            RowIcon(name: "laptopcomputer", color: Palette.cpu)
            ReadingView(reading: machine.chip) { Text($0) }
            Spacer()
            ReadingView(reading: reading(\.uptime)) { Text("Up \(Format.uptime($0))").foregroundStyle(Palette.dim) }
        }
        .frame(height: 22)
    }
}

/// Shows the value, or "—" with the reason when there is none.
struct ReadingView<Value: Sendable, Content: View>: View {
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
struct RowIcon: View {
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

struct Row<Value: View>: View {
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

struct StateText: View {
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

struct LastMinuteGraph: View {
    struct Series {
        let color: Color
        var isFilled = false
        let value: (HistoryPoint) -> Double?
    }

    let history: [HistoryPoint]
    let series: [Series]
    let fullScale: Double
    let label: String
    let summary: String

    var body: some View {
        VStack(spacing: 2) {
            Canvas { context, size in
                let top: CGFloat = 2, bottom = size.height - 2
                for y in [top, size.height / 2, bottom] {
                    context.fill(Path(CGRect(x: 0, y: y - 0.5, width: size.width, height: 1)), with: .color(Palette.line))
                }
                guard let now = history.last?.time else { return }
                for item in series {
                    for segment in Store.segments(history, item.value) {
                        let points = segment.map { point in
                            CGPoint(x: size.width * (1 - (now - point.time) / Store.historyLength),
                                    y: bottom - (bottom - top) * point.value / fullScale)
                        }
                        context.drawLine(points, color: item.color, isFilled: item.isFilled, bottom: bottom)
                    }
                }
            }
            .frame(height: 64)
            HStack {
                Text("1 min ago")
                Spacer()
                Text("now")
            }
            .font(.system(size: 11)).foregroundStyle(Palette.dim)
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(summary)
    }
}

extension GraphicsContext {
    func drawLine(_ points: [CGPoint], color: Color, isFilled: Bool, bottom: CGFloat) {
        var line = Path()
        line.addLines(points)
        // A lone reading between two gaps still shows, as a dot.
        if points.count == 1 { line.addLine(to: points[0]) }
        if isFilled {
            var area = line
            area.addLine(to: CGPoint(x: points[points.count - 1].x, y: bottom))
            area.addLine(to: CGPoint(x: points[0].x, y: bottom))
            area.closeSubpath()
            fill(area, with: .color(color.opacity(0.14)))
        }
        stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}

struct PanelSection<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(width: contentWidth)
            .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
    }
}

struct SectionHeader<Value: View>: View {
    let title: String
    let icon: String
    let color: Color
    let value: Value

    init(_ title: String, icon: String, color: Color, @ViewBuilder value: () -> Value) {
        self.title = title
        self.icon = icon
        self.color = color
        self.value = value()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            RowIcon(name: icon, color: color).font(.system(size: 15, weight: .medium))
            Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader).padding(.leading, 3)
            Spacer(minLength: 0)
            value
        }
    }
}
