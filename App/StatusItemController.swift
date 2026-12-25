import AppKit
import MonitorCore
import SwiftUI

@MainActor
final class StatusItemController: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private static let padding = 6.0
    private let store = Store()
    private let machine = Machine()
    private var item: NSStatusItem?
    private var popover: NSPopover?
    private var settings: NSWindow?
    private var popoverClosedAt = 0.0
    private let layer = CALayer()
    private var drawn: MenuBarGlyph?
    private var appearanceObservation: NSKeyValueObservation?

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
        store.onSample = { [weak self] _ in
            self?.applyAppearance()
            self?.redraw()
        }
        applyAppearance()
        store.start()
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
        guard let button = item?.button, let snapshot = store.snapshot else { return }
        let scale = button.window?.backingScaleFactor ?? 2
        let alerts = store.alerts
        let glyph = MenuBarGlyph(
            snapshot: snapshot, sensors: store.menuBarSensors, alerts: alerts, preferences: store.preferences,
            coreGroups: machine.coreGroups, scale: scale,
            isDark: button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        guard glyph != drawn, let image = glyph.image() else { return }
        drawn = glyph
        let size = CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
        if item?.length != size.width + Self.padding * 2 { item?.length = size.width + Self.padding * 2 }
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

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Open Activity Monitor", action: #selector(openActivityMonitor), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Mac Sys Monitor", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        // Attached only while open: a permanent menu would also take the left click.
        item?.menu = menu
        item?.button?.performClick(nil)
        item?.menu = nil
    }

    @objc private func showSettings() {
        popover?.performClose(nil)
        if settings == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: store, machine: machine)))
            window.title = "Mac Sys Monitor Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        settings = nil // Drops the views, like the panel's.
    }

    @objc private func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func togglePanel() {
        if let popover { return popover.performClose(nil) }
        // The click that dismissed the panel also arrives here and must not reopen it.
        guard let button = item?.button, ProcessInfo.processInfo.systemUptime - popoverClosedAt > 0.2 else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false // Clicks are lost during the half-second closing animation.
        popover.hasFullSizeContent = true
        // Follow the system theme, not the menu bar's wallpaper tint.
        popover.appearance = NSApp.effectiveAppearance
        popover.delegate = self
        let panel = NSHostingController(rootView: PanelView(store: store, machine: machine) { [weak self] in self?.showSettings() })
        panel.sizingOptions = .preferredContentSize
        popover.contentViewController = panel
        // Without a size up front the panel opens empty, then grows upwards off the screen.
        popover.contentSize = panel.view.fittingSize
        self.popover = popover
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        popoverClosedAt = ProcessInfo.processInfo.systemUptime
        popover = nil // Drops the views, so a closed panel costs nothing.
        store.open(nil)
    }
}
