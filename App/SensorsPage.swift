import MonitorCore
import SwiftUI

struct SensorsPage: View {
    let store: Store
    let machine: Machine
    @State private var showsAll = false

    private static let chip = Palette.wired, gpu = Palette.compressed

    private func reading<T>(_ path: KeyPath<SensorReadings, Reading<T>>) -> Reading<T> {
        store.sensors?[keyPath: path] ?? .unavailable("Waiting for the first reading")
    }

    var body: some View {
        VStack(spacing: 0) {
            PanelSection { temperatures }
            Palette.line.frame(height: 1)
            PanelSection { fans }
            Palette.line.frame(height: 1)
            PanelSection { power }
            Palette.line.frame(height: 1)
            PanelSection { all(reading(\.temperatures)) }
        }
    }

    // MARK: Temperature

    @ViewBuilder private var temperatures: some View {
        let chipPeak = store.sensorHistory.compactMap(\.temperatures?.chip).max()
        let gpuPeak = store.sensorHistory.compactMap(\.temperatures?.gpu).max()
        HStack(spacing: 0) {
            temperature("Chip", icon: "cpu", color: Self.chip, reading(\.chip), peak: chipPeak)
            temperature("GPU", icon: "square.3.layers.3d", color: Self.gpu, reading(\.gpu), peak: gpuPeak)
        }
        LastMinuteGraph(
            history: store.sensorHistory,
            series: [.init(color: Self.chip) { $0.temperatures?.chip }, .init(color: Self.gpu) { $0.temperatures?.gpu }],
            fullScale: 110, // The highest reading we accept.
            label: "Temperature, last minute",
            summary: chipPeak.map { "Chip peak \(degrees($0)), GPU peak \(gpuPeak.map(degrees) ?? "unavailable")" } ?? "No readings yet"
        )
        .padding(.top, 10)
    }

    private func degrees(_ celsius: Double) -> String { Format.degrees(celsius, inFahrenheit: store.preferences.usesFahrenheit) }

    private func temperature(_ title: String, icon: String, color: Color, _ reading: Reading<Double>, peak: Double?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(color).accessibilityHidden(true)
                ReadingView(reading: reading) { Text(degrees($0)).font(.system(size: 26, weight: .semibold)) }
                Text(title).foregroundStyle(Palette.dim)
            }
            .frame(height: 31)
            Text("Peak \(peak.map(degrees) ?? "—")").font(.system(size: 11)).foregroundStyle(Palette.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Fans

    @ViewBuilder private var fans: some View {
        switch reading(\.fans) {
        case .unavailable(let reason): Row("Fan", icon: "fan", iconColor: Palette.color(Palette.cyan)) { ReadingView(reading: Reading<String>.unavailable(reason)) { Text($0) } }
        case .value(let fans) where fans.isEmpty: Row("Fan", icon: "fan", iconColor: Palette.color(Palette.cyan)) { Text("None in this Mac").foregroundStyle(Palette.dim) }
        case .value(let fans):
            ForEach(Array(fans.enumerated()), id: \.offset) { index, fan in
                Row(fans.count == 1 ? "Fan" : "Fan \(index + 1)", icon: "fan", iconColor: Palette.color(Palette.cyan)) {
                    Text(Format.rpm(fan.rpm))
                    Text("max \(Format.decimal(fan.maximum, places: 0))\(fan.rpm < 1 ? " rpm" : "")").foregroundStyle(Palette.dim)
                }
            }
        }
    }

    // MARK: Power

    @ViewBuilder private var power: some View {
        HStack(spacing: 8) {
            RowIcon(name: "bolt", color: Palette.color(Palette.yellow))
            Text("Power").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
        }
        .frame(height: 22)
        watts("Whole Mac", icon: "laptopcomputer", color: Palette.app, \.macPower)
        watts("Chip", icon: "cpu", color: Self.chip, \.chipPower).help("Includes the CPU and the GPU")
        watts("GPU", icon: "square.3.layers.3d", color: Self.gpu, \.gpuPower)
    }

    private func watts(_ title: String, icon: String, color: Color, _ path: KeyPath<SensorReadings, Reading<Double>>) -> some View {
        Row(title, icon: icon, iconColor: color) { ReadingView(reading: reading(path)) { Text(Format.watts($0)) } }
    }

    // MARK: All sensors

    @ViewBuilder private func all(_ reading: Reading<[TemperatureSensor]>) -> some View {
        Button { showsAll.toggle() } label: {
            Row("All sensors", icon: "list.bullet", iconColor: Palette.color(Palette.indigo)) {
                ReadingView(reading: reading) { Text("\($0.count)").foregroundStyle(Palette.dim) }
                Image(systemName: showsAll ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.dim).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(showsAll ? "Hides the list" : "Shows the list")
        if showsAll {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups(reading.value ?? []), id: \.name) { group in
                        Text(group.name).font(.system(size: 12, weight: .semibold)).frame(height: 20).accessibilityAddTraits(.isHeader)
                        ForEach(group.sensors, id: \.code) { sensor in
                            HStack {
                                Text(sensor.code).font(.system(size: 12)).foregroundStyle(Palette.dim)
                                Spacer()
                                Text(Format.degrees(sensor.celsius, inFahrenheit: store.preferences.usesFahrenheit, places: 1))
                            }
                            .frame(height: 20)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .padding(.leading, 26)
                .padding(.trailing, 14) // Keeps the values clear of the scroll bar.
            }
            .frame(height: 180)
            .padding(.top, 4)
        }
    }

    /// Apple doesn't document the codes, so only the groups seen following their part of the chip get a name.
    private func groups(_ sensors: [TemperatureSensor]) -> [(name: String, sensors: [TemperatureSensor])] {
        let names = machine.coreGroups.map(\.name)
        let known = [("Tp", names.count == 2 ? "\(names[1]) cores" : "Fast cores"), ("Te", "Efficiency cores"), ("Tg", "GPU")]
        let named = known.map { prefix, name in (name, sensors.filter { $0.code.hasPrefix(prefix) }) }
        let other = sensors.filter { sensor in !known.contains { sensor.code.hasPrefix($0.0) } }
        return (named + [("Other", other)]).filter { !$0.1.isEmpty }.map { (name: $0.0, sensors: $0.1) }
    }
}
