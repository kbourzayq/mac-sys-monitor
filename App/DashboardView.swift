import MonitorCore
import SwiftUI

private enum DashboardPage: String, CaseIterable { case charts = "Charts", diagnostics = "Diagnostics" }

/// Where the pointer is, as a fraction of a chart's width. Only the views that show it read it, so moving the pointer redraws little.
@MainActor @Observable
private final class Pointer {
    var fraction: Double?
    /// Entering one chart can be reported before leaving another.
    @ObservationIgnored var chart = ""
}

private struct ChartSeries {
    let name: String
    let color: Color
    let metric: Metric
    var isFilled = false
}

private struct ChartCard: Identifiable {
    let id: String
    let icon: String
    let color: Color
    let series: [ChartSeries]
    let top: Double
    /// Top, middle, bottom.
    let ticks: [String]
    let format: (Double) -> String
}

struct DashboardView: View {
    let store: Store
    @State private var page = DashboardPage.charts
    @State private var range = ChartRange.hour
    @State private var pointer = Pointer()

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Segments(selection: $page).frame(width: 190)
                Spacer()
                if page == .charts {
                    PointerTime(end: store.charts.lastTime, range: range, pointer: pointer)
                    Segments(selection: $range).frame(width: 220)
                }
            }
            switch page {
            case .charts:
                LazyVGrid(columns: Array(repeating: GridItem(spacing: 12), count: 2), spacing: 12) {
                    ForEach(cards) { ChartCardView(card: $0, history: store.charts, apps: { store.appHistory }, range: range, pointer: pointer, isFirst: $0.id == "CPU") }
                }
            case .diagnostics: Diagnostics(store: store)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(width: 860, height: 612)
        .font(.system(size: 13))
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        .background(Palette.background)
    }

    // MARK: The six charts

    private var cards: [ChartCard] {
        let preferences = store.preferences
        func highest(_ metrics: Metric...) -> Double {
            metrics.flatMap { store.charts.chart($0, range).lines.joined().map(\.value) }.max() ?? 0
        }
        func card(_ title: String, _ icon: String, _ color: Color, _ series: [ChartSeries]? = nil, metric: Metric = .cpu,
                  top: Double, bottom: String, tick: ((Double) -> String)? = nil, format: @escaping (Double) -> String) -> ChartCard {
            ChartCard(id: title, icon: icon, color: color, series: series ?? [ChartSeries(name: title, color: color, metric: metric, isFilled: true)],
                      top: top, ticks: [(tick ?? format)(top), (tick ?? format)(top / 2), bottom], format: format)
        }
        let degrees = { Format.degrees($0, inFahrenheit: preferences.usesFahrenheit) }
        let speed = { Format.speedText($0, inBits: preferences.usesBits) }
        let gigabyte = 1_073_741_824.0
        let unit = preferences.usesBits ? 8.0 : 1 // Round in the unit shown.
        let memory = store.snapshot?.memory.value.map { Double($0.total) } ?? Double(ProcessInfo.processInfo.physicalMemory)
        return [
            card("CPU", "cpu", Palette.cpu, metric: .cpu, top: 1, bottom: "0%", format: Format.percent),
            card("Memory", "memorychip", Palette.app, metric: .memory, top: memory, bottom: "0",
                 tick: { "\(Format.decimal($0 / gigabyte, places: 0)) GB" }, format: { Format.gigabytes(UInt64($0)) }),
            card("Temperature", "thermometer.medium", Palette.color(Palette.red), [
                ChartSeries(name: "Chip", color: Palette.color(Palette.red), metric: .chip),
                ChartSeries(name: "GPU", color: Palette.color(Palette.indigo), metric: .gpu),
            ], top: 110, bottom: degrees(0), format: degrees),
            card("Fan", "fan", Palette.color(Palette.cyan), metric: .fan, top: max(store.fanMaximum ?? 0, highest(.fan), 1000), bottom: "Off",
                 tick: { Format.decimal($0, places: 0) }, format: Format.rpm),
            card("Network", "network", Palette.color(Palette.indigo), [
                ChartSeries(name: "Down", color: Palette.cpu, metric: .download),
                ChartSeries(name: "Up", color: Palette.wired, metric: .upload),
            ], top: Calculator.roundedUp(highest(.download, .upload) * unit, atLeast: 1_000_000) / unit, bottom: "0", format: speed),
            card("GPU power", "bolt", Palette.color(Palette.yellow), metric: .power,
                 top: Calculator.roundedUp(highest(.power), atLeast: 1), bottom: "0", format: Format.watts),
        ]
    }
}

private struct PointerTime: View {
    let end: Date?
    let range: ChartRange
    let pointer: Pointer

    var body: some View {
        if let fraction = pointer.fraction, let end {
            let time = end - range.length * (1 - fraction)
            HStack(spacing: 6) {
                Text(time, format: .dateTime.hour().minute()).fontWeight(.semibold)
                // The rest of the app is in English, so the day is too.
                Text(time, format: .dateTime.weekday().day().month().locale(Locale(identifier: "en_GB"))).foregroundStyle(Palette.dim)
            }
        }
    }
}

private struct ChartCardView: View {
    typealias Chart = (lines: [[ChartPoint]], gaps: [ChartGap])
    private static let height: CGFloat = 92

    let card: ChartCard
    let history: ChartHistory
    let apps: () -> AppHistory
    let range: ChartRange
    let pointer: Pointer
    let isFirst: Bool
    @State private var picked: PickedMoment?
    /// Where the click was, as a fraction of the chart's width.
    @State private var pickedPlace = 0.0

    var body: some View {
        let charts: [Chart] = card.series.map { history.chart($0.metric, range) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                RowIcon(name: card.icon, color: card.color).font(.system(size: 14, weight: .medium))
                Text(card.id).fontWeight(.semibold)
                Spacer()
                ChartValues(card: card, charts: charts, latest: history.latest, end: history.lastTime, range: range, pointer: pointer)
            }
            .frame(height: 18)
            HStack(alignment: .top, spacing: 6) {
                plot(charts)
                    .overlay(alignment: .top) {
                        PointerLine(card: card, charts: charts, end: history.lastTime, range: range, pointer: pointer).frame(height: Self.height)
                    }
                VStack(alignment: .leading) {
                    Text(card.ticks[0])
                    Spacer()
                    Text(card.ticks[1])
                    Spacer()
                    Text(card.ticks[2])
                }
                .font(.system(size: 10)).foregroundStyle(Palette.dim).lineLimit(1)
                .frame(width: 52, height: Self.height + 12, alignment: .leading)
                .offset(y: -6)
            }
        }
        .padding(14)
        .background(Palette.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement()
        .accessibilityLabel("\(card.id), \(range.rawValue.lowercased())")
        .accessibilityValue(spoken(charts))
        .accessibilityAction(named: "What happened at the highest point?") {
            guard let end = history.lastTime, let highest = charts.first?.lines.joined().max(by: { $0.value < $1.value }) else { return }
            pick(1 - end.timeIntervalSince(highest.time) / range.length)
        }
    }

    // MARK: What happened?

    private func pick(_ fraction: Double) {
        guard let end = history.lastTime else { return }
        let time = end - range.length * (1 - fraction)
        let values = card.series.map { ($0.name, ChartHistory.reading(at: time, in: history.chart($0.metric, range), range)) }
        let shown = values.compactMap { name, reading in
            reading.value.map { "\(values.count > 1 ? name : card.id) \(card.format($0))" }
        }
        pickedPlace = fraction
        picked = PickedMoment(time: time, value: shown.isEmpty ? card.id : shown.joined(separator: "  "),
                              explanation: explanation(at: time, missing: values.first?.1.reason))
    }

    private func explanation(at time: Date, missing: String?) -> Explanation {
        if card.id == "Network" {
            return Explanation(headline: "Not noted per app", detail: "The Network page shows which apps use the network right now.")
        }
        guard var found = card.id == "Memory" ? apps().memory(at: time) : apps().processor(at: time, range) else {
            return Explanation(headline: "Apps weren't noted then", detail: missing ?? "The first note comes about a minute after the app starts, and after a sleep.")
        }
        if card.id == "GPU power" {
            found.detail = "macOS doesn't show which apps use the GPU, so this is about the processor. \(found.detail ?? "")"
        }
        return found
    }

    private func plot(_ charts: [Chart]) -> some View {
        Canvas { context, size in
            let bottom = Self.height - 1
            for y in [1, Self.height / 2, bottom] {
                context.fill(Path(CGRect(x: 0, y: y - 0.5, width: size.width, height: 1)), with: .color(Palette.line))
            }
            guard let end = history.lastTime else { return }
            func x(_ time: Date) -> CGFloat { size.width * (1 - end.timeIntervalSince(time) / range.length) }
            var plot = context
            plot.clip(to: Path(CGRect(x: 0, y: 0, width: size.width, height: Self.height)))
            // Series on one chart come from the same source, so they share their gaps.
            for gap in charts.first?.gaps ?? [] { draw(gap, from: x(gap.start), to: x(gap.end), in: plot) }
            for (series, chart) in zip(card.series, charts) {
                for line in chart.lines {
                    let points = line.map { CGPoint(x: x($0.time), y: bottom - (bottom - 1) * min(1, max(0, $0.value / card.top))) }
                    plot.drawLine(points, color: series.color, isFilled: series.isFilled, bottom: bottom)
                }
            }
            for step in 0...4 {
                let time = end - range.length * (1 - Double(step) / 4)
                let label = step == 4 ? Text("now") : Text(time, format: .dateTime.hour().minute())
                context.draw(label.font(.system(size: 10)).foregroundStyle(Palette.dim),
                             at: CGPoint(x: size.width * Double(step) / 4, y: Self.height + 13),
                             anchor: step == 0 ? .leading : step == 4 ? .trailing : .center)
            }
        }
        .frame(height: Self.height + 20)
        .overlay {
            GeometryReader { area in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        pointer.chart = card.id
                        pointer.fraction = min(1, max(0, point.x / area.size.width))
                    case .ended: if pointer.chart == card.id { pointer.fraction = nil }
                    }
                }
                .onTapGesture { pick(min(1, max(0, $0.x / area.size.width))) }
                .popover(isPresented: Binding { picked != nil } set: { if !$0 { picked = nil } },
                         attachmentAnchor: .point(UnitPoint(x: pickedPlace, y: 0.45)), arrowEdge: .bottom) {
                    if let picked { ExplanationView(moment: picked) }
                }
            }
        }
    }

    /// Stripes, with the reason when it fits. Sleep is named only once, on the first chart.
    private func draw(_ gap: ChartGap, from start: CGFloat, to end: CGFloat, in context: GraphicsContext) {
        let area = CGRect(x: max(0, start), y: 0, width: end - max(0, start), height: Self.height)
        var striped = context
        striped.clip(to: Path(area))
        striped.fill(Path(area), with: .color(Palette.ink.opacity(0.05)))
        var stripes = Path()
        // Anchored to the chart, not the gap, or they would shimmer as it moves.
        for x in stride(from: -Self.height, to: area.maxX, by: 7) {
            stripes.move(to: CGPoint(x: x, y: Self.height))
            stripes.addLine(to: CGPoint(x: x + Self.height, y: 0))
        }
        striped.stroke(stripes, with: .color(Palette.ink.opacity(0.13)), lineWidth: 1)
        guard isFirst || gap.reason != ChartGap.asleep else { return }
        let label = context.resolve(Text(gap.reason).font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.dim))
        let size = label.measure(in: CGSize(width: 1000, height: 100))
        guard size.width <= area.width else { return }
        context.draw(label, at: CGPoint(x: area.midX, y: Self.height * 0.25))
    }

    private func spoken(_ charts: [Chart]) -> String {
        zip(card.series, charts).map { series, chart in
            let name = card.series.count > 1 ? "\(series.name) " : ""
            let now = switch history.latest[series.metric] {
            case .value(let value)?: "now \(card.format(value))"
            case .unavailable(let reason)?: "unavailable, \(reason)"
            case nil: "no readings yet"
            }
            let values = chart.lines.joined().map(\.value)
            guard let low = values.min(), let high = values.max() else { return name + now }
            return "\(name)\(now), between \(card.format(low)) and \(card.format(high))"
        }.joined(separator: ". ")
    }
}

/// The current values, or those under the pointer.
private struct ChartValues: View {
    let card: ChartCard
    let charts: [ChartCardView.Chart]
    let latest: [Metric: Reading<Double>]
    let end: Date?
    let range: ChartRange
    let pointer: Pointer

    var body: some View {
        let readings: [Reading<Double>] = zip(card.series, charts).map { series, chart in
            if let fraction = pointer.fraction, let end {
                return ChartHistory.reading(at: end - range.length * (1 - fraction), in: chart, range)
            }
            return latest[series.metric] ?? .unavailable("Waiting for the first reading")
        }
        let reasons = Set(readings.map(\.reason))
        if let shared = reasons.first, reasons.count == 1, let shared {
            Text("— \(shared)").foregroundStyle(Palette.dim).lineLimit(1).help(shared)
        } else {
            ForEach(Array(zip(card.series, readings)), id: \.0.name) { series, reading in
                HStack(spacing: 4) {
                    if card.series.count > 1 {
                        Circle().fill(series.color).frame(width: 7, height: 7)
                        Text(series.name).foregroundStyle(Palette.dim)
                    }
                    ReadingView(reading: reading) { Text(card.format($0)).fontWeight(.semibold) }
                }
                .padding(.leading, 6)
            }
        }
    }
}

private struct PointerLine: View {
    let card: ChartCard
    let charts: [ChartCardView.Chart]
    let end: Date?
    let range: ChartRange
    let pointer: Pointer

    var body: some View {
        Canvas { context, size in
            guard let fraction = pointer.fraction, let end else { return }
            let x = size.width * fraction, bottom = size.height - 1
            context.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)), with: .color(Palette.ink.opacity(0.55)))
            for (series, chart) in zip(card.series, charts) {
                guard let value = ChartHistory.reading(at: end - range.length * (1 - fraction), in: chart, range).value else { continue }
                let y = bottom - (bottom - 1) * min(1, max(0, value / card.top))
                for (radius, color) in [(5.0, Palette.background), (3.5, series.color)] {
                    context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(color))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: Diagnostics

private struct Diagnostics: View {
    let store: Store

    private struct Item: Identifiable {
        let id: String, icon: String
        let hue: Palette.Hue
        let source: String
        let now: Reading<String>
    }

    private var items: [Item] {
        let preferences = store.preferences, snapshot = store.snapshot, latest = store.charts.latest
        func now<T>(_ reading: Reading<T>?, _ text: (T) -> String) -> Reading<String> {
            reading?.map(text) ?? .unavailable("Waiting for the first reading")
        }
        func whileOpen(_ page: PanelPage) -> Reading<String> { .unavailable("Read only while the \(page.rawValue) page is open") }
        let smc = "Sensor chip (AppleSMC), undocumented"
        return [
            Item(id: "CPU", icon: "cpu", hue: Palette.blue, source: "macOS processor counters", now: now(snapshot?.cpu) { Format.percent($0.total) }),
            Item(id: "Load average", icon: "chart.line.uptrend.xyaxis", hue: Palette.blue, source: "macOS load average", now: now(snapshot?.load) { Format.decimal($0.one, places: 2) }),
            Item(id: "Memory", icon: "memorychip", hue: Palette.teal, source: "macOS memory statistics", now: now(snapshot?.memory) { Format.gigabytes($0.used) }),
            Item(id: "Swap", icon: "arrow.left.arrow.right", hue: Palette.indigo, source: "macOS swap counter", now: now(snapshot?.swapUsed, Format.gigabytes)),
            Item(id: "Memory pressure", icon: "gauge.with.dots.needle.50percent", hue: Palette.cyan, source: "macOS memory pressure level", now: now(snapshot?.pressure, \.label)),
            Item(id: "Thermal state", icon: "thermometer.medium", hue: Palette.red, source: "macOS thermal state", now: now(snapshot?.thermal, \.label)),
            Item(id: "Temperature", icon: "thermometer.medium", hue: Palette.red, source: smc, now: now(latest[.chip]) { Format.degrees($0, inFahrenheit: preferences.usesFahrenheit) }),
            Item(id: "Fan", icon: "fan", hue: Palette.cyan, source: smc, now: now(latest[.fan], Format.rpm)),
            Item(id: "GPU power", icon: "bolt", hue: Palette.yellow, source: "macOS energy counters (IOReport), undocumented", now: now(latest[.power], Format.watts)),
            Item(id: "CPU power", icon: "bolt.slash", hue: Palette.yellow, source: "macOS energy counters (IOReport), undocumented", now: .unavailable("Not shown: macOS 27 stopped updating it")),
            Item(id: "Network speed", icon: "network", hue: Palette.indigo, source: "macOS counters of the active connection", now: now(latest[.download]) { Format.speedText($0, inBits: preferences.usesBits) }),
            Item(id: "Wi-Fi", icon: "wifi", hue: Palette.teal, source: "macOS Wi-Fi (CoreWLAN)", now: whileOpen(.network)),
            Item(id: "Addresses", icon: "number", hue: Palette.indigo, source: "macOS network settings", now: whileOpen(.network)),
            Item(id: "Public address", icon: "globe", hue: Palette.green, source: "icanhazip.com, the only outside request", now: whileOpen(.network)),
            Item(id: "App traffic", icon: "square.stack.3d.up", hue: Palette.indigo, source: "nettop, a macOS tool", now: whileOpen(.network)),
            Item(id: "App CPU, memory", icon: "square.stack.3d.up", hue: Palette.blue, source: "macOS process counters", now: .value("Noted every 30 seconds")),
            Item(id: "Disk space", icon: "internaldrive", hue: Palette.orange, source: "macOS file system", now: whileOpen(.disk)),
            Item(id: "Battery", icon: "battery.75percent", hue: Palette.green, source: "macOS battery service (AppleSmartBattery)", now: whileOpen(.battery)),
            Item(id: "Ports", icon: "terminal", hue: Palette.indigo, source: "macOS list of open connections", now: whileOpen(.dev)),
            Item(id: "Time since start", icon: "clock", hue: Palette.green, source: "macOS start time", now: now(snapshot?.uptime, Format.uptime)),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            row(Text("Reading"), Text("Where it comes from"), Text("Now"))
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.dim).accessibilityHidden(true)
            ForEach(items) { item in
                Palette.line.frame(height: 1)
                row(HStack(spacing: 8) { RowIcon(name: item.icon, color: Palette.color(item.hue)); Text(item.id) },
                    Text(item.source).foregroundStyle(Palette.dim),
                    Text(item.now.value ?? item.now.reason ?? "—").foregroundStyle(item.now.value == nil ? Palette.dim : Palette.ink))
                    .accessibilityElement(children: .combine)
            }
        }
    }

    private func row(_ name: some View, _ source: some View, _ now: some View) -> some View {
        HStack(spacing: 0) {
            name.frame(width: 170, alignment: .leading)
            source.frame(width: 330, alignment: .leading)
            now
            Spacer(minLength: 0)
        }
        // 21 rows just fit the window.
        .frame(height: 24)
    }
}
