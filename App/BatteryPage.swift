import MonitorCore
import SwiftUI

struct BatteryPage: View {
    let store: Store

    private static let green = Palette.color(Palette.green)

    var body: some View {
        let battery = store.battery ?? .unavailable("Waiting for the first reading")
        VStack(spacing: 0) {
            PanelSection { charge(battery) }
            Palette.line.frame(height: 1)
            PanelSection { health(battery) }
            Palette.line.frame(height: 1)
            PanelSection { energy }
        }
    }

    // MARK: Charge

    @ViewBuilder private func charge(_ reading: Reading<Battery>) -> some View {
        let battery = reading.value
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ReadingView(reading: reading) { battery in
                Text(Format.percent(battery.charge)).font(.system(size: 26, weight: .semibold))
                Text(battery.state.title).fontWeight(.medium)
                Spacer(minLength: 0)
                Text(battery.note).foregroundStyle(Palette.dim)
            }
        }
        .frame(height: 31)
        .accessibilityElement(children: .combine)
        Palette.track
            .overlay(alignment: .leading) { Self.green.frame(width: contentWidth * (battery?.charge ?? 0)) }
            .frame(width: contentWidth, height: 14)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .padding(.top, 8).padding(.bottom, 10)
            .accessibilityHidden(true)
        Row("The Mac uses", icon: "laptopcomputer", iconColor: Palette.cpu) {
            ReadingView(reading: store.macPower ?? .unavailable("Waiting for the first reading")) { Text(Format.watts($0)) }
        }
        if battery?.state == .charging {
            Row("Into the battery", icon: "bolt", iconColor: Palette.color(Palette.yellow)) {
                ReadingView(reading: value(battery?.chargingWatts, or: "The battery hasn't reported it yet")) { Text(Format.watts($0)) }
            }
        }
        if let battery, battery.state != .discharging {
            Row("Charger", icon: "powerplug", iconColor: Palette.wired) {
                ReadingView(reading: value(battery.chargerWatts, or: "The charger doesn't say how much it can give")) { Text("up to \($0) W") }
            }
        }
    }

    private func value<T: Sendable>(_ value: T?, or reason: String) -> Reading<T> { value.map { .value($0) } ?? .unavailable(reason) }

    private func title(_ text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            RowIcon(name: icon, color: color)
            Text(text).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
        }
        .frame(height: 24)
    }

    // MARK: Health

    @ViewBuilder private func health(_ battery: Reading<Battery>) -> some View {
        let health = store.batteryHealth ?? .unavailable("Waiting for the first reading"), isWorn = health.value?.isNormal == false
        title("Health", icon: "heart", color: Palette.color(Palette.red))
        Row("Condition", icon: "checkmark.seal", iconColor: isWorn ? Palette.warning : Self.green) {
            ReadingView(reading: health) { StateText(text: $0.isNormal ? "Normal" : "Service recommended", isWarning: !$0.isNormal) }
        }
        Row("Maximum capacity", icon: "battery.100percent", iconColor: Self.green) {
            let capacity: Reading<Double> = switch health {
            case .value(let health): health.capacity
            case .unavailable(let reason): .unavailable(reason)
            }
            ReadingView(reading: capacity) { Text(Format.percent($0)) }
            if let capacity = battery.value?.capacity { Text("\(capacity.formatted()) mAh").foregroundStyle(Palette.dim) }
        }
        .help("Compared with a new battery, as in System Settings")
        Row("Charge cycles", icon: "arrow.triangle.2.circlepath", iconColor: Palette.app) {
            ReadingView(reading: battery.map(\.cycles)) { cycles in
                ReadingView(reading: value(cycles, or: "The battery doesn't count them")) { Text($0.formatted()) }
            }
            if let rated = battery.value?.ratedCycles { Text("of \(rated.formatted())").foregroundStyle(Palette.dim) }
        }
        .help("One cycle is a full charge used, even over several days")
    }

    // MARK: Energy

    @ViewBuilder private var energy: some View {
        let use = store.energyUse
        HStack(spacing: 0) {
            title("What uses the energy", icon: "square.stack.3d.up", color: Palette.color(Palette.indigo))
            Spacer()
            if let use {
                Text("Last \(use.minutes >= 59 ? "hour" : "\(max(1, use.minutes)) min"), average").font(.system(size: 12)).foregroundStyle(Palette.dim)
            }
        }
        // Always as high, so the panel doesn't jump when the first note arrives.
        VStack(alignment: .leading, spacing: 0) {
            if let use {
                ForEach(use.rows, id: \.app.path) { row in
                    NotedAppRow(app: row.app) { Text(Format.watts(row.watts)).fontWeight(.medium) }
                }
                NotedAppRow(app: nil, others: "Screen, macOS and others") { ReadingView(reading: use.others) { Text(Format.watts($0)) } }
            } else {
                Text("The first note comes about a minute after the app starts.").font(.system(size: 12)).foregroundStyle(Palette.dim).frame(height: 24)
            }
        }
        .frame(minHeight: 96, alignment: .top)
        Text("For apps, macOS only gives the processor's part.").font(.system(size: 11)).foregroundStyle(Palette.dim).padding(.top, 4)
    }
}

private extension Battery.State {
    var title: String {
        switch self {
        case .discharging: "On battery"
        case .charging: "Charging"
        case .full: "Fully charged"
        case .held: "On power"
        }
    }
}

private extension Battery {
    var note: String {
        switch state {
        case .discharging: minutes.map { "about \(Format.duration($0)) left" } ?? "working out the time left"
        case .charging: minutes.map { "full in \(Format.duration($0))" } ?? "working out the time"
        case .full: "on power"
        case .held: "not charging"
        }
    }
}
