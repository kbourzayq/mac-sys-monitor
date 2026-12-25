import AppKit
import MonitorCore
import SwiftUI

@MainActor
final class StatusItemController: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = Store()
    private let machine = Machine()
    private var item: NSStatusItem?
    private var popover: NSPopover?
    private var popoverClosedAt = 0.0
    private let layer = CALayer()
    private var drawn: MenuBarGlyph?
    private var appearanceObservation: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(
            withLength: MenuBarGlyph.size(groups: machine.coreGroups).width + 12)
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
        store.onSample = { [weak self] _ in self?.redraw() }
        store.start()
    }

    private func redraw() {
        guard let button = item?.button, let snapshot = store.snapshot else { return }
        let scale = button.window?.backingScaleFactor ?? 2
        let glyph = MenuBarGlyph(
            snapshot: snapshot, groups: machine.coreGroups, scale: scale,
            isDark: button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        guard glyph != drawn else { return }
        drawn = glyph
        let size = MenuBarGlyph.size(groups: machine.coreGroups)
        layer.contentsScale = scale
        layer.frame = CGRect(x: ((button.bounds.width - size.width) / 2 * scale).rounded() / scale,
                             y: ((button.bounds.height - size.height) / 2 * scale).rounded() / scale,
                             width: size.width, height: size.height)
        layer.contents = glyph.image()
        button.setAccessibilityValue(Self.spokenSummary(snapshot))
    }

    private static func spokenSummary(_ snapshot: SystemSnapshot) -> String {
        let cpu = snapshot.cpu.value.map { Format.percent($0.total) } ?? "unavailable"
        let memory = snapshot.memory.value.map { Format.percent($0.usedFraction) } ?? "unavailable"
        let pressure = snapshot.pressure.value.map { $0 == .normal ? "" : ", memory pressure \($0.label)" } ?? ""
        return "CPU \(cpu), memory \(memory)\(pressure)"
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
        menu.addItem(withTitle: "Open Activity Monitor", action: #selector(openActivityMonitor), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Mac Sys Monitor", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        // Attached only while open: a permanent menu would also take the left click.
        item?.menu = menu
        item?.button?.performClick(nil)
        item?.menu = nil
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
        let panel = NSHostingController(rootView: PanelView(store: store, machine: machine))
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
    }
}
