import AppKit
import MonitorCore

/// What the menu bar item shows, rounded to what is visible so equal pictures aren't redrawn.
struct MenuBarGlyph: Equatable {
    private static let barWidth = 2.5, barStep = 3.5, groupGap = 2.0, pieRadius = 6.5, height = 16.0, barHeight = 14.0
    private static let pieSteps = 60.0

    let groupSizes: [Int]
    let bars: [Double]? // Points, in half-point steps.
    let pie: Double? // Whole steps.
    let warning: Bool
    let scale: CGFloat
    let isDark: Bool

    init(snapshot: SystemSnapshot, groups: [CoreGroup], scale: CGFloat, isDark: Bool) {
        groupSizes = groups.map(\.cores.count)
        bars = snapshot.cpu.value.map { cpu in
            groups.flatMap(\.cores).map { max(1, (cpu.cores[$0] * Self.barHeight * 2).rounded() / 2) }
        }
        pie = snapshot.memory.value.map { ($0.usedFraction * Self.pieSteps).rounded() }
        warning = snapshot.pressure.value.map { $0 != .normal } ?? false
        self.scale = scale
        self.isDark = isDark
    }

    private static func barsWidth(_ groupSizes: [Int]) -> Double {
        Double(groupSizes.reduce(0, +)) * barStep + Double(max(0, groupSizes.count - 1)) * groupGap
    }

    static func size(groups: [CoreGroup]) -> CGSize {
        CGSize(width: barsWidth(groups.map(\.cores.count)) + 4 + pieRadius * 2 + 1, height: height)
    }

    func image() -> CGImage? {
        let barsWidth = Self.barsWidth(groupSizes)
        let width = barsWidth + 4 + Self.pieRadius * 2 + 1
        guard let context = CGContext(
            data: nil, width: Int((width * scale).rounded(.up)), height: Int(Self.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let ink = isDark ? CGColor.white : CGColor.black
        let faint = ink.copy(alpha: 0.22)!

        func bar(x: Double, height: Double, color: CGColor) {
            context.setFillColor(color)
            context.addPath(CGPath(roundedRect: CGRect(x: x, y: 1, width: Self.barWidth, height: height),
                                   cornerWidth: min(0.8, height / 2), cornerHeight: min(0.8, height / 2), transform: nil))
            context.fillPath()
        }
        func dash(centerX: Double) {
            context.setFillColor(ink)
            context.fill(CGRect(x: centerX - 4, y: Self.height / 2 - 0.75, width: 8, height: 1.5))
        }

        if let bars {
            var x = 0.0, index = 0
            for size in groupSizes {
                for _ in 0..<size {
                    bar(x: x, height: Self.barHeight, color: faint)
                    bar(x: x, height: bars[index], color: ink)
                    x += Self.barStep
                    index += 1
                }
                x += Self.groupGap
            }
        } else {
            dash(centerX: barsWidth / 2)
        }

        let center = CGPoint(x: barsWidth + 4 + Self.pieRadius, y: Self.height / 2)
        if let pie {
            let color = warning ? NSColor(hex: isDark ? 0xFFB35C : 0x8F4700).cgColor : ink
            context.setFillColor(color.copy(alpha: 0.22)!)
            context.fillEllipse(in: CGRect(x: center.x - Self.pieRadius, y: center.y - Self.pieRadius,
                                           width: Self.pieRadius * 2, height: Self.pieRadius * 2))
            context.setFillColor(color)
            context.move(to: center)
            context.addArc(center: center, radius: Self.pieRadius, startAngle: .pi / 2,
                           endAngle: .pi / 2 - pie / Self.pieSteps * 2 * .pi, clockwise: true)
            context.fillPath()
        } else {
            dash(centerX: center.x)
        }
        return context.makeImage()
    }
}

extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
