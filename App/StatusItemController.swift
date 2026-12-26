import AppKit
import MonitorCore
import SwiftUI

@MainActor
final class StatusItemController: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private static let padding = 6.0
    private let store = Store()
    private let machine = Machine()
    private let notifier = Notifier()
    private var item: NSStatusItem?
    private var popover: NSPopover?
    private var settings: NSWindow?
    private var dashboard: NSWindow?
    private var analysis: NSWindow?
    private var processes: NSWindow?
    private var details: [ProcessRow.ID: NSWindow] = [:]
    private var notch: NotchController?
    private var popoverClosedAt = 0.0
    private let layer = CALayer()
    private var drawn: MenuBarGlyph?
    private var appearanceObservation: NSKeyValueObservation?
    private var appliedPlace: Preferences.Place?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: 100) // Set to fit with the first reading.
        self.item = item
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityLabel("Mac Sys Monitor")
            // Replacing button.image on every sample is costly, so a layer is updated instead.
            button.wantsLayer = true
            layer.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull()]
            button.layer?.addSublayer(layer)
            appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.redraw() }
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(windowMoved), name: NSWindow.didMoveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applyPlace), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        store.onAnalysis = { [weak self] in self?.analysisEnded() }
        store.onSample = { [weak self] _ in
            if self?.store.preferences.place != self?.appliedPlace { self?.applyPlace() }
            self?.applyAppearance()
            self?.redraw()
        }
        store.onNotice = { [weak self] notice in
            guard let self else { return }
            if !sayInNotch(notice) { notifier.send(notice, store.preferences) }
        }
        notifier.onClick = { [weak self] in
            guard let self, popover == nil else { return }
            // In a full-screen app there is neither.
            if item.isVisible { showPanel() } else if notch?.isVisible == true { notch?.open() } else { showDashboard() }
        }
        // Also connects the notifier, since a click on an old notification can be what opened the app.
        if !store.preferences.notices.isEmpty { Task { await notifier.checkPermission() } }
        applyAppearance()
        applyPlace()
        store.start()
    }

    /// Also when a screen comes or goes: the menu bar item is the way in when there is no notch.
    @objc private func applyPlace() {
        let place = store.preferences.place, usesNotch = place != .menuBar && NotchController.screen != nil
        appliedPlace = place
        item?.isVisible = place != .notch || !usesNotch
        if usesNotch, notch == nil {
            notch = NotchController(store: store, menu: { [weak self] in self?.menu() ?? NSMenu() }, content: panelView(isInNotch: true))
            notch?.onOpen = { [weak self] in self?.popover?.performClose(nil) }
        }
        notch?.show(usesNotch)
        if !usesNotch { notch = nil }
        redraw()
    }

    private func sayInNotch(_ due: DueNotice) -> Bool {
        guard let notch else { return false }
        let app = due.busiestApp.map { AppLabel.name($0.pid, $0.name) }, text = due.text(store.preferences, appName: nil)
        return notch.say(NotchMessage(title: text.title, body: app.map { "Busiest app: \($0)" } ?? text.body, icon: due.notice.icon, isWarning: true) { [weak notch] in notch?.open() })
    }

    private func analysisEnded() {
        guard let notch, analysis?.isVisible != true else { return }
        let bytes = store.cleanup.filter { !$0.isUserFile }.reduce(0) { $0 + $1.bytes }
        let body = store.diskAnalysis?.reason ?? (bytes > 0 ? "\(Format.diskSize(bytes)) can be cleaned up" : "Click to see what fills your disk")
        _ = notch.say(NotchMessage(title: "Disk analysis finished", body: body, icon: "sparkles", isWarning: false) { [weak self] in self?.showAnalysis() })
    }

    /// For the panel and Settings. The menu bar keeps following macOS, or its text could become unreadable.
    private func applyAppearance() {
        let name: NSAppearance.Name? = switch store.preferences.appearance {
        case .system: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
        guard NSApp.appearance?.name != name else { return }
        NSApp.appearance = name.flatMap(NSAppearance.init(named:))
    }

    private func redraw() {
        guard let item, item.isVisible, let button = item.button, let snapshot = store.snapshot else { return }
        let scale = button.window?.backingScaleFactor ?? 2
        let alerts = store.alerts
        let glyph = MenuBarGlyph(
            snapshot: snapshot, sensors: store.menuBarSensors, alerts: alerts, preferences: store.preferences,
            coreGroups: machine.coreGroups, scale: scale,
            isDark: button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        guard glyph != drawn, let image = glyph.image() else { return }
        drawn = glyph
        let size = CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
        if item.length != size.width + Self.padding * 2 { item.length = size.width + Self.padding * 2 }
        layer.contentsScale = scale
        layer.frame = CGRect(x: Self.padding, y: ((button.bounds.height - size.height) / 2 * scale).rounded() / scale,
                             width: size.width, height: size.height)
        layer.contents = image
        button.setAccessibilityValue((alerts.map(\.title) + glyph.spoken).joined(separator: ", "))
    }

    /// macOS moves the item a moment after its width changes, and an open panel doesn't follow by itself.
    @objc private func windowMoved(_ notification: Notification) {
        guard let button = item?.button, notification.object as? NSWindow === button.window else { return }
        popover?.positioningRect = button.bounds
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            togglePanel()
        }
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Processes", action: #selector(showProcesses), keyEquivalent: "p").target = self
        menu.addItem(withTitle: "Dashboard", action: #selector(showDashboard), keyEquivalent: "d").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Open Activity Monitor", action: #selector(openActivityMonitor), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Mac Sys Monitor", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        return menu
    }

    private func showMenu() {
        // Attached only while open: a permanent menu would also take the left click.
        item?.menu = menu()
        item?.button?.performClick(nil)
        item?.menu = nil
    }

    @objc private func showSettings() {
        let window = settings ?? window("Mac Sys Monitor Settings", SettingsView(store: store, machine: machine, notifier: notifier))
        settings = window
        show(window)
    }

    @objc private func showDashboard() {
        let window = dashboard ?? window("Mac Sys Monitor Dashboard", DashboardView(store: store))
        window.styleMask.insert(.miniaturizable)
        dashboard = window
        store.isDashboardOpen = true
        show(window)
    }

    @objc private func showProcesses() {
        if processes == nil {
            let window = window("Processes", ProcessesView(store: store, openDetails: { [weak self] in self?.showDetails($0) }))
            window.styleMask.formUnion([.resizable, .miniaturizable])
            window.addTitlebarAccessoryViewController(AdminBar.accessory())
            window.setContentSize(NSSize(width: 1000, height: 640))
            window.center()
            processes = window
            store.isProcessesOpen = true
        }
        if let processes { show(processes) }
    }

    private func showDetails(_ row: ProcessRow) {
        if let known = details[row.id] { return show(known) }
        let rows = Dictionary((store.processes?.value ?? []).map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let window = window(row.name, ProcessDetailsView(row, store: store, icon: ProcessIcons.shared.icon(row, in: rows),
                                                         openDetails: { [weak self] in self?.showDetails($0) }))
        window.styleMask.formUnion([.resizable, .miniaturizable])
        window.addTitlebarAccessoryViewController(AdminBar.accessory())
        window.setContentSize(NSSize(width: 560, height: 500))
        // Beside the one it was opened from, not on top of it.
        if let front = NSApp.keyWindow { window.setFrameTopLeftPoint(NSPoint(x: front.frame.minX + 28, y: front.frame.maxY - 28)) }
        details[row.id] = window
        show(window)
    }

    private func showAnalysis() {
        if analysis == nil {
            let window = window("Disk Analysis", DiskView(store: store))
            window.styleMask.formUnion([.resizable, .miniaturizable])
            window.setContentSize(NSSize(width: 900, height: 680))
            window.center()
            analysis = window
        }
        if let analysis { show(analysis) }
    }

    private func window(_ title: String, _ view: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        // Without a size up front it would be centred while still empty, then grow off the screen.
        window.setContentSize(window.contentView?.fittingSize ?? .zero)
        window.center()
        return window
    }

    private func show(_ window: NSWindow) {
        popover?.performClose(nil)
        notch?.close()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Drops the views, like the panel's.
    func windowWillClose(_ notification: Notification) {
        switch notification.object as? NSWindow {
        case settings: settings = nil
        case analysis: analysis = nil
        case processes:
            processes = nil
            store.isProcessesOpen = !details.isEmpty
        case dashboard:
            dashboard = nil
            store.isDashboardOpen = false
        case let window:
            details = details.filter { $0.value !== window }
            store.isProcessesOpen = processes != nil || !details.isEmpty
        }
    }

    @objc private func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func togglePanel() {
        if let popover { return popover.performClose(nil) }
        // The click that dismissed the panel also arrives here and must not reopen it.
        guard ProcessInfo.processInfo.systemUptime - popoverClosedAt > 0.2 else { return }
        showPanel()
    }

    private func showPanel() {
        guard let button = item?.button else { return }
        notch?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false // Clicks are lost during the half-second closing animation.
        popover.hasFullSizeContent = true
        // Follow the system theme, not the menu bar's wallpaper tint.
        popover.appearance = NSApp.effectiveAppearance
        popover.delegate = self
        let panel = NSHostingController(rootView: panelView(isInNotch: false))
        panel.sizingOptions = .preferredContentSize
        popover.contentViewController = panel
        // Without a size up front the panel opens empty, then grows upwards off the screen.
        popover.contentSize = panel.view.fittingSize
        self.popover = popover
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func panelView(isInNotch: Bool) -> PanelView {
        PanelView(store: store, machine: machine,
                  openDashboard: { [weak self] in self?.showDashboard() }, openSettings: { [weak self] in self?.showSettings() },
                  openAnalysis: { [weak self] in self?.showAnalysis() },
                  openProcesses: { [weak self] in self?.showProcesses() }, isInNotch: isInNotch)
    }

    func popoverDidClose(_ notification: Notification) {
        popoverClosedAt = ProcessInfo.processInfo.systemUptime
        popover = nil // Drops the views, so a closed panel costs nothing.
        store.open(nil)
    }
}

private extension Notice {
    var icon: String {
        switch self {
        case .temperature: "thermometer.high"
        case .overheating: "flame"
        case .memory: "memorychip"
        case .cpu: "cpu"
        case .disk: "internaldrive"
        }
    }
}
