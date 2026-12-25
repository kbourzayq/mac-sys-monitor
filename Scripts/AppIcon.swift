// Draws the app icon in every size. Run from the project folder: swift Scripts/AppIcon.swift
import AppKit
import SwiftUI

func color(_ hex: Int) -> Color {
    Color(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
}

func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius, style: .continuous)
}

/// Five glass tubes, placed like the letter M, each with its level.
let tubes: [(top: Double, height: Double, level: Double, color: Color)] = [
    (272, 480, 0.72, color(0x4DA3FF)), (322, 220, 0.55, color(0x1FE0C4)), (446, 220, 0.8, color(0xFFD23F)),
    (322, 220, 0.45, color(0xFF6B6B)), (272, 480, 0.6, color(0xA48BFF)),
]

struct Icon: View {
    let pixels: CGFloat
    /// For the smallest sizes: thicker lines, and no levels or glow, which would only blur.
    let isSimple: Bool

    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: pixels / 1024, y: pixels / 1024) // Drawn on Apple's 1024-point grid.
            let tile = box(100, 100, 824, 824, 186)
            func vertical(_ colors: [Color], _ top: Double, _ bottom: Double) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom))
            }
            context.fill(tile, with: vertical([color(0x20263F), color(0x080A14)], 100, 924))
            context.fill(tile, with: .radialGradient(Gradient(colors: [color(0x3B5BDB).opacity(0.45), color(0x3B5BDB).opacity(0)]),
                                                     center: CGPoint(x: 512, y: 430), startRadius: 0, endRadius: 470))
            context.stroke(box(106, 106, 812, 812, 180), with: vertical([.white.opacity(0.5), .white.opacity(0.1)], 100, 924), lineWidth: 12)
            for (index, tube) in tubes.enumerated() {
                let x = 212 + Double(index) * 126
                let outline = box(x, tube.top, 96, tube.height, 34)
                if isSimple {
                    context.fill(outline, with: .color(tube.color.opacity(0.16)))
                    context.stroke(outline, with: .color(tube.color), lineWidth: 27)
                    continue
                }
                for (extra, opacity) in [(64.0, 0.05), (44, 0.08), (26, 0.12), (12, 0.2)] {
                    context.stroke(outline, with: .color(tube.color.opacity(opacity)), lineWidth: 16 + extra)
                }
                context.stroke(outline, with: .color(tube.color), lineWidth: 16)
                let bottom = tube.top + tube.height - 24, height = (tube.height - 48) * tube.level
                context.fill(box(x + 24, bottom - height, 48, height, 18), with: vertical([.white, tube.color], bottom - height, bottom - height * 0.4))
            }
        }
        .frame(width: pixels, height: pixels)
    }
}

MainActor.assumeIsolated {
    let folder = URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset")
    var images: [String] = []
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = "icon-\(points)@\(scale)x.png"
            let renderer = ImageRenderer(content: Icon(pixels: CGFloat(points * scale), isSimple: points <= 32))
            try! NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
            images.append(#"    { "filename": "\#(name)", "idiom": "mac", "scale": "\#(scale)x", "size": "\#(points)x\#(points)" }"#)
        }
    }
    let contents = "{\n  \"images\": [\n\(images.joined(separator: ",\n"))\n  ],\n  \"info\": { \"author\": \"xcode\", \"version\": 1 }\n}\n"
    try! contents.write(to: folder.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
}
