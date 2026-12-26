import AppKit
import MonitorCore
import SwiftUI
import UniformTypeIdentifiers

/// AppKit's own table: with a thousand rows, SwiftUI's takes twice the memory.
struct ProcessTable: NSViewRepresentable {
    let tree: ProcessTree
    let isSearching: Bool
    @Binding var sort: ProcessSort
    @Binding var selection: ProcessRow.ID?
    let actions: ProcessActions

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.documentView = context.coordinator.outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        actions.view = context.coordinator.outline
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) { context.coordinator.update(self) }

    /// The outline view recognises rows by object, so each process keeps its own.
    private final class Item: NSObject {
        var row: ProcessRow
        var children: [Item] = []
        init(_ row: ProcessRow) { self.row = row }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
        let outline = NSOutlineView()
        private var table: ProcessTable
        private var top: [Item] = []
        private var items: [Int32: Item] = [:]
        /// By the user. Everything starts open.
        private var closed: Set<ProcessRow.ID> = []
        private var isUpdating = false
        /// By app. Nil for one without an icon of its own.
        private var icons: [String: NSImage?] = [:]
        private let blank = NSWorkspace.shared.icon(for: .applicationBundle).pixels

        init(_ table: ProcessTable) {
            self.table = table
            super.init()
            for item in ProcessSort.Column.allCases {
                let column = NSTableColumn(identifier: .init(item.rawValue))
                column.title = item.rawValue
                column.width = item.width
                column.minWidth = item == .name ? 160 : item.width
                column.headerCell.alignment = item.alignment
                column.headerToolTip = item.help
                column.sortDescriptorPrototype = NSSortDescriptor(key: item.rawValue, ascending: item.startsAscending)
                outline.addTableColumn(column)
                if item == .name { outline.outlineTableColumn = column }
            }
            outline.sortDescriptors = [NSSortDescriptor(key: table.sort.column.rawValue, ascending: table.sort.isAscending)]
            outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
            outline.style = .fullWidth
            outline.rowHeight = 24
            outline.intercellSpacing = NSSize(width: 12, height: 0)
            outline.indentationPerLevel = 18
            outline.backgroundColor = .clear
            outline.allowsColumnReordering = false
            outline.dataSource = self
            outline.delegate = self
            outline.menu = NSMenu()
            outline.menu?.delegate = self
            outline.menu?.autoenablesItems = false
            outline.setAccessibilityLabel("Processes")
        }

        func update(_ new: ProcessTable) {
            table = new
            isUpdating = true
            defer { isUpdating = false }
            let old = items
            items = new.tree.rows.mapValues { row in
                guard let item = old[row.pid], item.row.id == row.id else { return Item(row) }
                item.row = row
                return item
            }
            for (pid, item) in items { item.children = (new.tree.children[pid] ?? []).compactMap { items[$0] } }
            top = new.tree.top.compactMap { items[$0] }
            closed.formIntersection(new.tree.rows.values.map(\.id))
            outline.reloadData()
            open(top)
            // The table remembers a row's place, not its process.
            let index = new.selection.flatMap { id in items[id.pid].flatMap { $0.row.id == id ? outline.row(forItem: $0) : nil } } ?? -1
            outline.selectRowIndexes(index < 0 ? [] : [index], byExtendingSelection: false)
        }

        private func open(_ items: [Item]) {
            for item in items where !item.children.isEmpty {
                // A search shows what it found, also in a closed group.
                let isOpen = table.isSearching || !closed.contains(item.row.id)
                if outline.isItemExpanded(item) != isOpen { isOpen ? outline.expandItem(item) : outline.collapseItem(item) }
                if isOpen { open(item.children) }
            }
        }

        // MARK: Rows

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { item.map { ($0 as? Item)?.children.count ?? 0 } ?? top.count }
        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { ((item as? Item)?.children ?? top)[index] }
        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? Item)?.children.isEmpty == false }

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("row")
            let view = outline.makeView(withIdentifier: id, owner: nil) as? ProcessRowView ?? ProcessRowView()
            view.identifier = id
            view.change = (item as? Item)?.row.change
            return view
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let id = tableColumn?.identifier, let column = ProcessSort.Column(rawValue: id.rawValue), let row = (item as? Item)?.row else { return nil }
            let cell = outline.makeView(withIdentifier: id, owner: nil) as? ProcessCell ?? ProcessCell(column)
            cell.show(row, icon: column == .name ? icon(row) : nil)
            return cell
        }

        /// Nil for command-line tools and services of macOS itself.
        private func icon(_ row: ProcessRow) -> NSImage? {
            if let icon = row.appPath.flatMap(icon) { return icon }
            guard row.isService else { return nil }
            // The nearest app above it.
            var above = outline.parent(forItem: items[row.pid]) as? Item
            while let item = above {
                if let icon = item.row.appPath.flatMap(icon) { return icon }
                above = outline.parent(forItem: item) as? Item
            }
            return nil
        }

        private func icon(_ path: String) -> NSImage? {
            if let known = icons[path] { return known }
            let icon = NSWorkspace.shared.icon(forFile: path)
            // macOS gives a blank square to an app that has none.
            let own = icon.pixels == blank ? nil : icon
            icons[path] = .some(own)
            return own
        }

        // MARK: What the user does

        func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let first = outline.sortDescriptors.first, let column = first.key.flatMap(ProcessSort.Column.init) else { return }
            table.sort = ProcessSort(column, isAscending: first.ascending)
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating else { return }
            table.selection = (outline.item(atRow: outline.selectedRow) as? Item)?.row.id
        }

        func outlineViewItemDidCollapse(_ notification: Notification) { note(notification) { closed.insert($0) } }
        func outlineViewItemDidExpand(_ notification: Notification) { note(notification) { closed.remove($0) } }

        private func note(_ notification: Notification, _ change: (ProcessRow.ID) -> Void) {
            guard !isUpdating, !table.isSearching, let item = notification.userInfo?["NSObject"] as? Item else { return }
            change(item.row.id)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let row = (outline.item(atRow: outline.clickedRow) as? Item)?.row, row.change != .ended else { return }
            let quitBlock = ProcessControl.quitBlock(row), pauseBlock = ProcessControl.pauseBlock(row)
            func add(_ title: String, _ action: ProcessActions.Action, _ block: ProcessControl.Block?) {
                let item = ActionItem(title) { [table] in table.actions.run(action, on: row, in: table.tree) }
                item.isEnabled = block == nil
                menu.addItem(item)
            }
            add("Quit…", .quit, quitBlock)
            add("Force quit…", .forceQuit, quitBlock)
            row.isPaused ? add("Resume", .resume, quitBlock) : add("Pause…", .pause, pauseBlock)
            if let block = quitBlock ?? (row.isPaused ? nil : pauseBlock) {
                menu.addItem(.separator())
                for text in [block.title, block.reason] {
                    menu.addItem(withTitle: text, action: nil, keyEquivalent: "").isEnabled = false
                }
            }
        }
    }
}

/// The table may reload while the menu is open, so each item keeps its own process.
private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(chosen), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func chosen() { run() }
}

private final class ProcessRowView: NSTableRowView {
    var change: ProcessRow.Change? {
        didSet { if change != oldValue { needsDisplay = true } }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard let change else { return }
        NSColor(Palette.color(change == .new ? Palette.green : Palette.red)).withAlphaComponent(0.23).setFill()
        bounds.fill()
    }
}

private final class ProcessCell: NSTableCellView {
    private static let ink = NSColor(Palette.ink), dim = NSColor(Palette.dim)
    private static let gear = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
    private let column: ProcessSort.Column
    private let label = NSTextField(labelWithString: "")
    private let picture = NSImageView()
    private let badge = NSTextField(labelWithString: "")
    private var isDim = false

    init(_ column: ProcessSort.Column) {
        self.column = column
        super.init(frame: .zero)
        identifier = .init(column.rawValue)
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.alignment = column.alignment
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        textField = label
        guard column == .name else { return }
        badge.font = .systemFont(ofSize: 11, weight: .semibold)
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.borderWidth = 1
        badge.layer?.cornerRadius = 4
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.setAccessibilityElement(false) // Decorative.
        addSubview(picture)
        addSubview(badge)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ row: ProcessRow, icon: NSImage?) {
        let (text, reason) = column.text(row)
        if label.stringValue != text { label.stringValue = text }
        toolTip = reason ?? (column == .name ? (row.path.isEmpty ? row.name : row.path) : column == .user ? text : nil)
        label.setAccessibilityLabel(reason.map { text == "—" ? "Unavailable. \($0)" : "About \(text.dropFirst(2)). \($0)" })
        isDim = text == "—" || column == .id || column == .user
        if column == .name {
            let image = icon ?? Self.gear
            if picture.image !== image { picture.image = image }
            badge.stringValue = row.change == .ended ? "Ended" : row.isPaused ? "Paused" : row.change == .new ? "New" : ""
            badge.isHidden = badge.stringValue.isEmpty
        }
        color()
        needsLayout = true
    }

    override var backgroundStyle: NSView.BackgroundStyle { didSet { color() } }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        color()
    }

    private func color() {
        let isSelected = backgroundStyle == .emphasized
        label.textColor = isSelected ? .alternateSelectedControlTextColor : isDim ? Self.dim : Self.ink
        guard column == .name else { return }
        badge.textColor = isSelected ? .alternateSelectedControlTextColor : Self.ink
        picture.contentTintColor = isSelected ? .alternateSelectedControlTextColor : Self.dim
        effectiveAppearance.performAsCurrentDrawingAppearance { badge.layer?.borderColor = badge.textColor?.cgColor }
    }

    override func layout() {
        super.layout()
        let height = ceil(label.intrinsicContentSize.height), y = (bounds.height - height) / 2
        guard column == .name else { return label.frame = NSRect(x: 0, y: y, width: bounds.width, height: height) }
        picture.frame = NSRect(x: 0, y: (bounds.height - 16) / 2, width: 16, height: 16)
        let badgeWidth = badge.isHidden ? 0 : ceil(badge.intrinsicContentSize.width) + 10
        let room = max(0, bounds.width - 23 - (badgeWidth > 0 ? badgeWidth + 8 : 0)), width = badgeWidth == 0 ? room : min(room, ceil(label.attributedStringValue.size().width) + 6)
        label.frame = NSRect(x: 23, y: y, width: width, height: height)
        let badgeHeight = ceil(badge.intrinsicContentSize.height)
        badge.frame = NSRect(x: label.frame.maxX + 8, y: (bounds.height - badgeHeight) / 2, width: badgeWidth, height: badgeHeight)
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

private extension ProcessSort.Column {
    var width: CGFloat {
        switch self {
        case .name: 300
        case .id: 52
        case .user: 104
        case .cpu: 62
        case .memory: 84
        case .read, .written: 76
        case .watts: 66
        case .threads: 60
        }
    }

    var alignment: NSTextAlignment { self == .name || self == .user ? .left : .right }

    var help: String? {
        switch self {
        case .id: "The number macOS gives the process"
        case .cpu: "100% is one full core"
        case .read, .written: "To and from the disk"
        case .watts: "Estimated by macOS, for the processor only"
        case .name, .user, .memory, .threads: nil
        }
    }

    /// The reason explains "—" and "≈".
    func text(_ row: ProcessRow) -> (text: String, reason: String?) {
        func text<Value>(_ reading: Reading<Value>, _ format: (Value) -> String) -> (String, String?) {
            switch reading {
            case .value(let value): (format(value), nil)
            case .unavailable(let reason): ("—", reason)
            }
        }
        func speed(_ value: Double) -> String { value > 0 ? Format.speedText(value) : "0" }
        switch self {
        case .name: return (row.name, nil)
        case .id: return (String(row.pid), nil)
        case .user: return (row.user, nil)
        case .cpu: return text(row.cpu, Format.processPercent)
        case .memory:
            let (memory, reason) = text(row.memory, Format.processMemory)
            return row.isMemoryApproximate ? ("≈ \(memory)", "Measured another way than for your own processes") : (memory, reason)
        case .read: return text(row.read, speed)
        case .written: return text(row.written, speed)
        case .watts: return text(row.watts, Format.watts)
        case .threads: return text(row.threads) { String($0) }
        }
    }
}
