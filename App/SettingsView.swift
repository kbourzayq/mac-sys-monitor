import MonitorCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var store: Store
    let machine: Machine
    let notifier: Notifier
    @State private var page = Page.general

    private enum Page: String, CaseIterable {
        case general = "General", tabs = "Tabs", alerts = "Alerts"

        var icon: (name: String, hue: Palette.Hue) {
            switch self {
            case .general: ("gearshape", Palette.blue)
            case .tabs: ("menubar.rectangle", Palette.teal)
            case .alerts: ("bell.badge", Palette.red)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Segments(selection: $page, icon: \.icon, isOneLine: true).padding(.horizontal, 20).padding(.top, 12)
            switch page {
            case .general: general
            case .tabs: tabs
            case .alerts: AlertSettings(preferences: $store.preferences, notifier: notifier)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .controlSize(.small)
        .font(.system(size: 13))
        .scrollDisabled(true)
        .scrollContentBackground(.hidden)
        .frame(width: 440)
        .fixedSize()
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var general: some View {
        Form {
            Section("Menu bar") {
                MenuBarPreview(store: store, machine: machine)
                ForEach(MenuBarItem.allCases, id: \.self) { row($0) }
                Toggle(isOn: $store.preferences.hasColorfulIcons) { SettingLabel("Colourful icons", icon: "paintpalette", tile: 0xB8408F) }
            }
            Section("General") {
                LaunchAtLogin()
                Picker(selection: $store.preferences.place) {
                    ForEach(Preferences.Place.allCases, id: \.self) { Text($0.rawValue) }
                } label: { SettingLabel("Show in", note: hasNotch ? nil : "The notch needs a screen that has one", icon: "macbook", tile: Palette.blue.light) }
                .disabled(!hasNotch)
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
    }

    private var tabs: some View {
        Form {
            ForEach(machine.pages, id: \.self) { page in
                HStack {
                    SettingLabel(page.rawValue, note: page == .system ? "Always shown" : nil, icon: page.icon.name, tile: page.icon.hue.light)
                    Spacer()
                    Toggle("Show \(page.rawValue)", isOn: Binding { !store.preferences.hiddenPages.contains(page) } set: { store.preferences.show(page, $0) })
                        .labelsHidden()
                        .disabled(page == .system)
                }
            }
        }
    }

    private var hasNotch: Bool { NotchController.screen != nil }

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

private struct AlertSettings: View {
    @Binding var preferences: Preferences
    let notifier: Notifier

    var body: some View {
        Form {
            if notifier.isBlocked, !preferences.notices.isEmpty {
                HStack {
                    Label("macOS is blocking notifications", systemImage: "bell.slash").foregroundStyle(Palette.warning)
                    Spacer()
                    Button("Open System Settings", action: notifier.openSystemSettings)
                }
            }
            Section {
                row(.temperature, "High temperature", "Chip above this for a minute", icon: "thermometer.high", tile: Palette.red.light) {
                    Picker("Limit", selection: $preferences.temperatureLimit) {
                        ForEach(Preferences.temperatureChoices, id: \.self) {
                            Text(Format.degreesWithUnit(Double($0), inFahrenheit: preferences.usesFahrenheit))
                        }
                    }
                }
                row(.overheating, "Mac overheating", "When macOS slows your Mac down to cool it", icon: "flame", tile: 0xC2570C) {}
                row(.memory, "Memory pressure", "When macOS says memory is running low", icon: "memorychip", tile: Palette.teal.light) {}
                row(.cpu, "CPU busy for too long", "Above 90% for this long", icon: "cpu", tile: Palette.blue.light) {
                    Picker("Time", selection: $preferences.busyMinutes) {
                        ForEach(Preferences.busyChoices, id: \.self) { Text("\($0) min").accessibilityLabel("\($0) minutes") }
                    }
                }
                row(.disk, "Disk almost full", "When less than this is free", icon: "internaldrive", tile: Palette.indigo.light) {
                    Picker("Free space", selection: $preferences.diskLimit) {
                        ForEach(Preferences.diskChoices, id: \.self) { Text("\($0) GB") }
                    }
                }
            } footer: {
                Text("Each alert comes once, then waits until the problem has passed.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task { await check() }
        // The user may have just changed it in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await check() } }
    }

    private func check() async {
        if !preferences.notices.isEmpty { await notifier.checkPermission() }
    }

    private func row(_ notice: Notice, _ title: String, _ note: String, icon: String, tile: Int, @ViewBuilder choice: () -> some View) -> some View {
        let isOn = preferences.notices.contains(notice)
        return HStack {
            SettingLabel(title, note: note, icon: icon, tile: tile)
            Spacer()
            choice().labelsHidden().fixedSize().disabled(!isOn)
            Toggle(title, isOn: Binding { isOn } set: { set(notice, $0) }).labelsHidden().accessibilityHint(note)
        }
    }

    private func set(_ notice: Notice, _ isOn: Bool) {
        if isOn {
            preferences.notices.insert(notice)
            Task { await notifier.requestPermission() }
        } else {
            preferences.notices.remove(notice)
        }
    }
}

/// White on a coloured tile, like the rows of System Settings.
private struct SettingLabel: View {
    let title: String
    let note: String?
    let icon: String
    let tile: Int

    init(_ title: String, note: String? = nil, icon: String, tile: Int) {
        (self.title, self.note, self.icon, self.tile) = (title, note, icon, tile)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color(nsColor: NSColor(hex: tile)), in: RoundedRectangle(cornerRadius: 5.5))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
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
            SettingLabel("Launch at login", note: note, icon: "power", tile: Palette.green.light)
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
