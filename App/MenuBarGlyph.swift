import AppKit
import MonitorCore

/// What the menu bar item shows. Equal pictures aren't redrawn.
struct MenuBarGlyph: Equatable {
    private enum Part: Equatable {
        case text(String, item: MenuBarItem, widest: String, isWarning: Bool)
        case bars([[Double]], isWarning: Bool)
        case pie(Double, isWarning: Bool)
        case speeds(up: String, down: String)
    }

    private struct Symbol: Hashable {
        let name: String, size: Double, weight: CGFloat, colors: [NSColor]
    }

    /// Building them was most of the app's cost at rest.
    @MainActor private static var symbols: [Symbol: NSImage] = [:]

    private static let height = 18.0, gap = 9.0, badgePadding = 6.0, chartHeight = 14.0
    private static var font: NSFont { .monospacedDigitSystemFont(ofSize: 12, weight: .medium) }

    private let parts: [Part]
    /// The same readings in words, for VoiceOver.
    let spoken: [String]
    private let alerts: [SystemAlert]
    private let isColorful: Bool
    private let scale: CGFloat
    private let isDark: Bool

    init(snapshot: SystemSnapshot, sensors: SensorReadings?, alerts: [SystemAlert], preferences: Preferences,
         coreGroups: [CoreGroup], scale: CGFloat, isDark: Bool) {
        var parts: [Part] = [], spoken: [String] = []
        for item in MenuBarItem.allCases where preferences.menuBar.contains(item) {
            func text(_ value: String?, widest: String, isWarning: Bool = false) {
                parts.append(.text(value ?? "—", item: item, widest: widest, isWarning: isWarning))
                spoken.append("\(item.title) \(value ?? "unavailable")")
            }
            switch item {
            case .cpu:
                let isWarning = alerts.contains(.cpuBusy)
                // Room for two digits, so the item doesn't shift between 9% and 10%.
                text(snapshot.cpu.value.map { Format.percent($0.total) }, widest: "88%", isWarning: isWarning)
                if preferences.showsCoreBars, let cores = snapshot.cpu.value?.cores {
                    // Whole pixels, so a change too small to see isn't redrawn.
                    let steps = Self.chartHeight * scale
                    parts[parts.count - 1] = .bars(coreGroups.map { $0.cores.map { (cores[$0] * steps).rounded() / steps } }, isWarning: isWarning)
                }
            case .memory:
                let isWarning = alerts.contains(.memory)
                text(snapshot.memory.value.map { Format.percent($0.usedFraction) }, widest: "88%", isWarning: isWarning)
                if preferences.showsMemoryPie, let used = snapshot.memory.value?.usedFraction {
                    parts[parts.count - 1] = .pie((used * 100).rounded() / 100, isWarning: isWarning)
                }
            case .network:
                let up = snapshot.network.value.map { Format.speedText($0.up, inBits: preferences.usesBits) }
                let down = snapshot.network.value.map { Format.speedText($0.down, inBits: preferences.usesBits) }
                parts.append(.speeds(up: up ?? "—", down: down ?? "—"))
                spoken.append("download \(down ?? "unavailable"), upload \(up ?? "unavailable")")
            case .temperature:
                text(sensors?.chip.value.map { Format.degrees($0, inFahrenheit: preferences.usesFahrenheit) },
                     widest: preferences.usesFahrenheit ? "188°" : "88°")
            case .fan:
                let fan = sensors?.fan.value?.rpm
                text(fan.map { $0 < 1 ? "Off" : Format.decimal($0, places: 0) }, widest: "Off")
            case .power: text(sensors?.gpuPower.value.map(Format.watts), widest: Format.watts(0.88))
            }
        }
        self.parts = parts
        self.spoken = spoken
        self.alerts = alerts
        self.scale = scale
        self.isDark = isDark
        isColorful = preferences.hasColorfulIcons
    }

    @MainActor func image() -> CGImage? {
        // The first pass only measures.
        guard let measuring = Self.context(width: 1, scale: 1) else { return nil }
        guard let context = Self.context(width: draw(in: measuring, isMeasuring: true), scale: scale) else { return nil }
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
    @MainActor private func draw(in context: CGContext, isMeasuring: Bool = false) -> Double {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let ink = isDark ? NSColor.white : .black
        let warning = NSColor(hex: isDark ? 0xFFB35C : 0x8F4700)
        var x = 0.0

        func color(_ item: MenuBarItem, _ isWarning: Bool) -> NSColor {
            isWarning ? warning : isColorful ? NSColor(hex: isDark ? item.hue.dark : item.hue.light) : ink
        }
        func symbol(_ name: String, size: Double, weight: NSFont.Weight, colors: [NSColor]) {
            let key = Symbol(name: name, size: size, weight: weight.rawValue, colors: colors)
            let style = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: colors))
            guard let image = Self.symbols[key] ?? NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(style) else { return }
            Self.symbols[key] = image
            if !isMeasuring { image.draw(in: CGRect(x: x, y: (Self.height - image.size.height) / 2, width: image.size.width, height: image.size.height)) }
            x += image.size.width
        }
        func text(_ text: String, font: NSFont, color: NSColor, reserving widest: String = "") {
            let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            line.draw(at: CGPoint(x: x, y: (Self.height - line.size().height) / 2))
            x += max(line.size().width, NSAttributedString(string: widest, attributes: [.font: font]).size().width)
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
        for (index, part) in parts.enumerated() {
            if index > 0 { x += Self.gap }
            switch part {
            case .text(let value, let item, let widest, let isWarning):
                symbol(item.icon, size: 12, weight: .medium, colors: [color(item, isWarning)])
                x += 4
                text(value, font: Self.font, color: isWarning ? warning : ink, reserving: widest)
            case .bars(let groups, let isWarning):
                for (index, group) in groups.enumerated() {
                    if index > 0 { x += 3 }
                    for (core, fraction) in group.enumerated() {
                        if core > 0 { x += 1.5 }
                        let bar = CGRect(x: x, y: (Self.height - Self.chartHeight) / 2, width: 3, height: Self.chartHeight)
                        context.saveGState()
                        NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).addClip()
                        ink.withAlphaComponent(0.25).setFill()
                        bar.fill()
                        color(.cpu, isWarning).setFill()
                        CGRect(x: x, y: bar.minY, width: 3, height: bar.height * fraction).fill()
                        context.restoreGState()
                        x += 3
                    }
                }
            case .pie(let fraction, let isWarning):
                let circle = CGRect(x: x, y: (Self.height - Self.chartHeight) / 2, width: Self.chartHeight, height: Self.chartHeight)
                ink.withAlphaComponent(0.25).setFill()
                NSBezierPath(ovalIn: circle).fill()
                let slice = NSBezierPath()
                slice.move(to: CGPoint(x: circle.midX, y: circle.midY))
                slice.appendArc(withCenter: CGPoint(x: circle.midX, y: circle.midY), radius: circle.width / 2,
                                startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
                color(.memory, isWarning).setFill()
                slice.fill()
                x += Self.chartHeight
            case .speeds(let up, let down):
                let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
                func line(_ text: String) -> NSAttributedString {
                    NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink])
                }
                let lines = [(line("\(up) ↑"), 8.0), (line("\(down) ↓"), -1.0)]
                // Fixed room for most speeds, so the item rarely changes width.
                let width = ([line("888 KB/s ↓")] + lines.map(\.0)).map { $0.size().width }.max() ?? 0
                for (line, y) in lines { line.draw(at: CGPoint(x: x + width - line.size().width, y: y)) }
                x += width
            }
        }
        return x
    }
}

extension MenuBarItem {
    var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: "Memory"
        case .network: "Network speeds"
        case .temperature: "Chip temperature"
        case .fan: "Fan speed"
        case .power: "GPU power"
        }
    }

    var icon: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .network: "network"
        case .temperature: "thermometer.medium"
        case .fan: "fan"
        case .power: "bolt"
        }
    }

    /// Orange is missing on purpose: it means a warning.
    var hue: Palette.Hue {
        switch self {
        case .cpu: Palette.blue
        case .memory: Palette.teal
        case .network: Palette.indigo
        case .temperature: Palette.red
        case .fan: Palette.cyan
        case .power: Palette.yellow
        }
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
