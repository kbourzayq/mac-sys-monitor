import AppKit
import MonitorCore
import SwiftUI

struct NetworkPage: View {
    let store: Store
    @State private var copied: String?

    private static let download = Palette.cpu, upload = Palette.wired
    private static let waiting = "Waiting for the first reading"

    private func detail<T>(_ path: KeyPath<NetworkDetails, Reading<T>>) -> Reading<T> {
        store.networkDetails?[keyPath: path] ?? .unavailable(Self.waiting)
    }

    private func speedText(_ bytesPerSecond: Double) -> String { Format.speedText(bytesPerSecond, inBits: store.preferences.usesBits) }

    var body: some View {
        VStack(spacing: 0) {
            PanelSection { speeds }
            Palette.line.frame(height: 1)
            PanelSection { wifi(detail(\.wifi)) }
            Palette.line.frame(height: 1)
            PanelSection { addresses }
            Palette.line.frame(height: 1)
            PanelSection { topApps(store.topApps ?? .unavailable(Self.waiting)) }
        }
    }

    // MARK: Speed

    @ViewBuilder private var speeds: some View {
        let rate = store.snapshot?.network ?? .unavailable(Self.waiting)
        let peakDown = store.history.compactMap(\.network?.down).max()
        let peakUp = store.history.compactMap(\.network?.up).max()
        HStack(spacing: 0) {
            speed("Download", icon: "arrow.down", color: Self.download, rate: rate, value: \.down, peak: peakDown)
            speed("Upload", icon: "arrow.up", color: Self.upload, rate: rate, value: \.up, peak: peakUp)
        }
        LastMinuteGraph(
            history: store.history,
            series: [.init(color: Self.download, isFilled: true) { $0.network?.down }, .init(color: Self.upload) { $0.network?.up }],
            // A floor keeps background chatter from filling the graph.
            fullScale: max(16_000, peakDown ?? 0, peakUp ?? 0),
            label: "Network speed, last minute",
            summary: peakDown.map { "Download peak \(speedText($0)), upload peak \(speedText(peakUp ?? 0))" } ?? "No readings yet"
        )
        .padding(.top, 10)
    }

    private func speed(_ title: String, icon: String, color: Color, rate: Reading<NetworkRate>,
                       value: KeyPath<NetworkRate, Double>, peak: Double?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: icon).font(.system(size: 14, weight: .bold)).foregroundStyle(color).accessibilityLabel(title)
                ReadingView(reading: rate) { rate in
                    let text = Format.speed(rate[keyPath: value], inBits: store.preferences.usesBits)
                    Text(text.number).font(.system(size: 26, weight: .semibold))
                    Text(text.unit).foregroundStyle(Palette.dim)
                }
            }
            .frame(height: 31)
            Text("Peak \(peak.map(speedText) ?? "—")").font(.system(size: 11)).foregroundStyle(Palette.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Wi-Fi

    @ViewBuilder private func wifi(_ wifi: Reading<WiFiInfo>) -> some View {
        SectionHeader("Wi-Fi", icon: "wifi", color: Palette.app) {
            ReadingView(reading: wifi) { info in
                Text(Calculator.signalQuality(info.signal)).fontWeight(.semibold)
                Text("\(info.signal) dBm").foregroundStyle(Palette.dim)
            }
        }
        .padding(.bottom, 6)
        Row("Link speed", icon: "speedometer", iconColor: Palette.cpu) { ReadingView(reading: wifi) { Text("\(Int($0.linkSpeed.rounded())) Mbit/s") } }
        Row("Channel", icon: "antenna.radiowaves.left.and.right", iconColor: Palette.color(Palette.indigo)) {
            ReadingView(reading: wifi) { ReadingView(reading: $0.channel) { Text($0) } }
        }
        Row("Security", icon: "lock", iconColor: Palette.color(Palette.green)) { ReadingView(reading: wifi) { ReadingView(reading: $0.security) { Text($0) } } }
    }

    // MARK: Addresses

    @ViewBuilder private var addresses: some View {
        SectionHeader("Addresses", icon: "number", color: Palette.compressed) {}.padding(.bottom, 6)
        address("Local", detail(\.local), icon: "laptopcomputer", color: Palette.blue)
        address("Router", detail(\.router), icon: "wifi.router", color: Palette.cyan)
        switch detail(\.dns) {
        case .value(let servers):
            ForEach(Array(servers.enumerated()), id: \.offset) { index, server in
                address(index == 0 ? "DNS" : "DNS \(index + 1)", .value(server), icon: "text.magnifyingglass", color: Palette.yellow)
            }
        case .unavailable(let reason): address("DNS", .unavailable(reason), icon: "text.magnifyingglass", color: Palette.yellow)
        }
        address("Public", store.publicIP ?? .unavailable(Self.waiting), icon: "globe", color: Palette.indigo)
        ForEach(detail(\.others).value ?? [], id: \.name) { other in
            address(other.name, .value(other.address), icon: other.isVPN ? "lock.shield" : "cable.connector", color: Palette.green)
        }
    }

    @ViewBuilder private func address(_ title: String, _ reading: Reading<String>, icon: String, color: Palette.Hue) -> some View {
        switch reading {
        case .unavailable: Row(title, icon: icon, iconColor: Palette.color(color)) { ReadingView(reading: reading) { Text($0) } }
        case .value(let text):
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = title
            } label: {
                Row(title, icon: icon, iconColor: Palette.color(color)) {
                    HStack(spacing: 6) {
                        Text(text).lineLimit(1).truncationMode(.middle)
                        Image(systemName: copied == title ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10)).foregroundStyle(copied == title ? Palette.app : Palette.dim).frame(width: 12)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy \(text)")
            .accessibilityLabel("\(title) address, \(text)")
            .accessibilityHint(copied == title ? "Copied" : "Copies the address")
            .task(id: copied) {
                guard copied == title, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
                copied = nil
            }
        }
    }

    // MARK: Top apps

    @ViewBuilder private func topApps(_ apps: Reading<[AppTraffic]>) -> some View {
        let rows = apps.value ?? []
        SectionHeader("Top apps", icon: "square.stack.3d.up", color: Self.download) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down").foregroundStyle(Self.download)
                Image(systemName: "arrow.up").foregroundStyle(Self.upload).frame(width: 72, alignment: .trailing)
            }
            .accessibilityHidden(true)
        }
        .padding(.bottom, 4)
        // Always five rows high, so the panel doesn't jump as apps come and go.
        ForEach(0..<5, id: \.self) { index in
            Group {
                if index < rows.count {
                    app(rows[index])
                } else if index == 0 {
                    if let reason = apps.reason {
                        ReadingView(reading: Reading<String>.unavailable(reason)) { Text($0) }
                    } else {
                        Text("No app is using the network").foregroundStyle(Palette.dim)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24, alignment: .leading)
        }
    }

    private func app(_ traffic: AppTraffic) -> some View {
        HStack(spacing: 8) {
            AppLabel(pid: traffic.pid, name: traffic.name)
            Spacer(minLength: 0)
            Text(speedText(traffic.rate.down))
            Text(speedText(traffic.rate.up)).foregroundStyle(Palette.dim).frame(width: 72, alignment: .trailing)
        }
        .accessibilityElement()
        .accessibilityLabel(AppLabel.name(traffic.pid, traffic.name))
        .accessibilityValue("Download \(speedText(traffic.rate.down)), upload \(speedText(traffic.rate.up))")
    }
}
