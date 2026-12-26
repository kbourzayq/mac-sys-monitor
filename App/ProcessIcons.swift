import AppKit
import MonitorCore
import UniformTypeIdentifiers

@MainActor
final class ProcessIcons {
    static let shared = ProcessIcons()
    /// By app. Nil for one without an icon of its own.
    private var icons: [String: NSImage?] = [:]
    private let blank = NSWorkspace.shared.icon(for: .applicationBundle).pixels

    /// Nil for command-line tools and services of macOS itself.
    func icon(_ row: ProcessRow, in rows: [Int32: ProcessRow]) -> NSImage? {
        row.appPaths(in: rows).lazy.compactMap { self.icon($0) }.first
    }

    /// For one that may be gone: only the app its file is in.
    func icon(path: String) -> NSImage? { path.range(of: ".app/").flatMap { icon(String(path[..<$0.upperBound].dropLast())) } }

    private func icon(_ path: String) -> NSImage? {
        if let known = icons[path] { return known }
        let icon = NSWorkspace.shared.icon(forFile: path)
        // macOS gives a blank square to an app that has none.
        let own = icon.pixels == blank ? nil : icon
        icons[path] = .some(own)
        return own
    }
}

private extension NSImage {
    /// As shown in a row, to tell two icons apart.
    var pixels: Data? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        draw(in: NSRect(x: 0, y: 0, width: 16, height: 16))
        return bitmap.bitmapData.map { Data(bytes: $0, count: bitmap.bytesPerRow * 16) }
    }
}
