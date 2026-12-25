import MonitorCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var store: Store
    let machine: Machine

    var body: some View {
        Form {
            Section("Menu bar") {
                MenuBarPreview(store: store, machine: machine)
                ForEach(MenuBarItem.allCases, id: \.self) { row($0) }
                Toggle(isOn: $store.preferences.hasColorfulIcons) { SettingLabel("Colourful icons", icon: "paintpalette", tile: 0xB8408F) }
            }
            Section("General") {
                LaunchAtLogin()
                Picker(selection: $store.preferences.refresh) {
                    ForEach(Preferences.refreshChoices, id: \.self) { Text("\($0) s").accessibilityLabel("\($0) seconds") }
                } label: { SettingLabel("Refresh every", icon: "arrow.clockwise", tile: Palette.blue.light) }
                Picker(selection: $store.preferences.usesFahrenheit) {
                    Text("°C").tag(false)
                    Text("°F").tag(true)
                } label: { SettingLabel("Temperature", icon: "thermometer.snowflake", tile: Palette.red.light) }
                Picker(selection: $store.preferences.usesBits) {
                    Text("KB/s").tag(false)
                    Text("Mbps").tag(true)
                } label: { SettingLabel("Network speed", icon: "speedometer", tile: Palette.indigo.light) }
                Picker(selection: $store.preferences.appearance) {
                    ForEach(Preferences.Appearance.allCases, id: \.self) { Text($0.rawValue.capitalized) }
                } label: { SettingLabel("Appearance", icon: "circle.lefthalf.filled", tile: 0x5F6570) }
            }
            .pickerStyle(.segmented)
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .controlSize(.small)
        .font(.system(size: 13))
        .scrollDisabled(true)
        .frame(width: 440)
        .fixedSize()
    }

    private func row(_ item: MenuBarItem) -> some View {
        let isShown = store.preferences.menuBar.contains(item)
        let isLast = store.preferences.menuBar == [item]
        return HStack {
            SettingLabel(item.title, icon: item.icon, tile: item.hue.light)
            Spacer()
            Group {
                switch item {
                case .cpu: style("CPU style", "Core bars", $store.preferences.showsCoreBars)
                case .memory: style("Memory style", "Pie", $store.preferences.showsMemoryPie)
                default: EmptyView()
                }
            }
            .disabled(!isShown)
            Toggle(item.title, isOn: Binding { isShown } set: { store.preferences.show(item, $0) })
                .labelsHidden()
                .disabled(isLast)
                .help(isLast ? "The menu bar needs at least one item" : "")
        }
    }

    private func style(_ title: String, _ chart: String, _ showsChart: Binding<Bool>) -> some View {
        Picker(title, selection: showsChart) {
            Text("Percentage").tag(false)
            Text(chart).tag(true)
        }
        .labelsHidden().fixedSize()
    }
}

/// The very picture the menu bar gets, with live readings.
/// A view of its own, so a new reading redraws only this and not the whole window.
private struct MenuBarPreview: View {
    let store: Store
    let machine: Machine
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let snapshot = store.snapshot {
            let glyph = MenuBarGlyph(snapshot: snapshot, sensors: store.menuBarSensors, alerts: store.alerts, preferences: store.preferences,
                                     coreGroups: machine.coreGroups, scale: displayScale, isDark: colorScheme == .dark)
            if let image = glyph.image() {
                Image(image, scale: displayScale, label: Text("Preview: \(glyph.spoken.joined(separator: ", "))"))
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
        }
    }
}

/// White on a coloured tile, like the rows of System Settings.
private struct SettingLabel: View {
    let title: String
    let icon: String
    let tile: Int

    init(_ title: String, icon: String, tile: Int) {
        (self.title, self.icon, self.tile) = (title, icon, tile)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color(nsColor: NSColor(hex: tile)), in: RoundedRectangle(cornerRadius: 5.5))
                .accessibilityHidden(true)
            Text(title)
        }
    }
}

private struct LaunchAtLogin: View {
    @State private var status = SMAppService.mainApp.status
    @State private var problem: String?

    /// macOS would remember this exact copy, so one in a build folder would break later.
    private static let isInstalled = Bundle.main.bundleURL.deletingLastPathComponent().lastPathComponent == "Applications"

    private var note: String? {
        if !Self.isInstalled { return "Move the app to the Applications folder first" }
        return status == .requiresApproval ? "Allow it in System Settings, Login Items" : problem
    }

    var body: some View {
        Toggle(isOn: Binding { status == .enabled } set: { set($0) }) {
            VStack(alignment: .leading, spacing: 2) {
                SettingLabel("Launch at login", icon: "power", tile: Palette.green.light)
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 32) }
            }
        }
        .disabled(!Self.isInstalled)
    }

    private func set(_ isOn: Bool) {
        problem = nil
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { problem = "macOS refused: \(error.localizedDescription)" }
        status = SMAppService.mainApp.status
    }
}
