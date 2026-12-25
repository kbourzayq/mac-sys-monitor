import AppKit
import MonitorCore

/// What the menu bar item shows. Equal pictures aren't redrawn.
struct MenuBarGlyph: Equatable {
    private static let height = 18.0, gap = 9.0, badgePadding = 6.0
    private static var font: NSFont { .monospacedDigitSystemFont(ofSize: 12, weight: .medium) }

    let cpu, memory: String
    let alerts: [SystemAlert]
    let scale: CGFloat
    let isDark: Bool

    init(snapshot: SystemSnapshot, alerts: [SystemAlert], scale: CGFloat, isDark: Bool) {
        cpu = snapshot.cpu.value.map { Format.percent($0.total) } ?? "—"
        memory = snapshot.memory.value.map { Format.percent($0.usedFraction) } ?? "—"
        self.alerts = alerts
        self.scale = scale
        self.isDark = isDark
    }

    func image() -> CGImage? {
        // The first pass only measures.
        guard let measuring = Self.context(width: 1, scale: 1) else { return nil }
        guard let context = Self.context(width: draw(in: measuring), scale: scale) else { return nil }
        _ = draw(in: context)
        return context.makeImage()
    }

    private static func context(width: Double, scale: CGFloat) -> CGContext? {
        let context = CGContext(
            data: nil, width: Int((width * scale).rounded(.up)), height: Int(height * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.scaleBy(x: scale, y: scale)
        return context
    }

    /// Draws from left to right and returns the width used.
    private func draw(in context: CGContext) -> Double {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let ink = isDark ? NSColor.white : .black
        let warning = NSColor(hex: isDark ? 0xFFB35C : 0x8F4700)
        var x = 0.0

        func symbol(_ name: String, size: Double, weight: NSFont.Weight, colors: [NSColor]) {
            let style = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: colors))
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(style) else { return }
            image.draw(in: CGRect(x: x, y: (Self.height - image.size.height) / 2, width: image.size.width, height: image.size.height))
            x += image.size.width
        }
        func text(_ text: String, font: NSFont, color: NSColor, reserving widest: String = "") {
            let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            line.draw(at: CGPoint(x: x, y: (Self.height - line.size().height) / 2))
            x += max(line.size().width, NSAttributedString(string: widest, attributes: [.font: font]).size().width)
        }
        func reading(_ value: String, icon: String, isWarning: Bool) {
            let color = isWarning ? warning : ink
            symbol(icon, size: 12, weight: .medium, colors: [color])
            x += 4
            // Room for two digits, so the item doesn't shift between 9% and 10%.
            text(value, font: Self.font, color: color, reserving: "88%")
        }

        if let alert = alerts.first {
            let font = NSFont.systemFont(ofSize: 11, weight: .semibold), color = isDark ? NSColor.black : .white
            let iconWidth = NSImage(systemSymbolName: alert.badgeIcon, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .bold))?.size.width ?? 0
            let width = Self.badgePadding * 2 + iconWidth + 3 + NSAttributedString(string: alert.badge, attributes: [.font: font]).size().width
            warning.setFill()
            NSBezierPath(roundedRect: CGRect(x: 0, y: 0.5, width: width, height: 17), xRadius: 8.5, yRadius: 8.5).fill()
            x = Self.badgePadding
            // The triangle's mark is its first colour, the triangle its second. The thermometer has only one.
            symbol(alert.badgeIcon, size: 11, weight: .bold, colors: alert == .hot ? [color] : [warning, color])
            x += 3
            text(alert.badge, font: font, color: color)
            x = width + Self.gap
        }
        reading(cpu, icon: "cpu", isWarning: alerts.contains(.cpuBusy))
        x += Self.gap
        reading(memory, icon: "memorychip", isWarning: alerts.contains(.memory))
        return x
    }
}

extension SystemAlert {
    var badge: String {
        switch self {
        case .hot: "Hot"
        case .memory: "Memory"
        case .cpuBusy: "CPU busy"
        }
    }

    var badgeIcon: String { self == .hot ? "thermometer.high" : "exclamationmark.triangle.fill" }

    var icon: String {
        switch self {
        case .hot: "thermometer.high"
        case .memory: "memorychip"
        case .cpuBusy: "cpu"
        }
    }

    var title: String {
        switch self {
        case .hot: "Your Mac is too hot"
        case .memory: "Memory is running low"
        case .cpuBusy: "The CPU is very busy"
        }
    }

    var advice: String {
        switch self {
        case .hot: "It may slow down. Close heavy apps and keep it off soft surfaces."
        case .memory: "Close apps or browser tabs you don't need."
        case .cpuBusy: "Above 90% for a minute. Activity Monitor shows which app is behind it."
        }
    }
}

extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
