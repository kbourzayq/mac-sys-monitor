import MonitorCore
import SwiftUI

/// What starts by itself, who signed it and whether it runs.
struct StartupTable: View {
    let list: StartupList?
    let search: String
    let showsApple: Bool
    let menu: ProcessMenu
    @State private var selection: StartupItem.ID?
    @State private var order = [KeyPathComparator(\Line.name, comparator: .localizedStandard)]

    struct Line: Identifiable {
        let item: StartupItem
        /// Nil when it isn't running.
        let row: ProcessRow?
        var id: String { item.id }
        var name: String { item.name }
        var starts: String { item.starts }
        var user: String { item.user }

        var now: String {
            switch item.now {
            case .running, .notRunning: row == nil ? "Not running" : "Running"
            case .missing: "Program missing"
            case .unknown(let reason): "— \(reason)"
            }
        }

        var signer: String {
            switch item.signer {
            case .unavailable(let reason): "— \(reason)"
            case .value(.apple): "Apple"
            case .value(.appStore): "App Store"
            case .value(.developer(let name)): name
            case .value(.unknown(let name)): "“\(name)”, not known to Apple"
            case .value(.nobody): "Nobody. Normal for tools built on a Mac"
            case .value(.mismatch): "Doesn’t match its signature"
            }
        }
    }

    /// Before the search.
    static func shown(_ list: StartupList?, showsApple: Bool) -> [StartupItem] { (list?.items ?? []).filter { showsApple || !$0.isApple } }

    static func lines(_ list: StartupList?, showsApple: Bool, search: String, _ rows: [ProcessRow]) -> [Line] {
        let rows = Dictionary(rows.filter { $0.change != .ended }.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        return shown(list, showsApple: showsApple).map { item in
            if case .running(let pid) = item.now { Line(item: item, row: rows[pid]) } else { Line(item: item, row: nil) }
        }.filter { search.isEmpty || $0.name.localizedStandardContains(search) || $0.signer.localizedStandardContains(search) }
    }

    var body: some View {
        let lines = Self.lines(list, showsApple: showsApple, search: search, menu.rows)
        Table(lines.sorted(using: order), selection: $selection, sortOrder: $order) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { line in
                ProcessName(name: line.name, path: line.item.file, icon: ProcessIcons.shared.icon(path: line.item.program))
            }.width(min: 150, ideal: 220, max: 300)
            TableColumn("Starts", value: \.starts) { line in Text(line.starts).help(line.starts) }.width(min: 150, ideal: 200, max: 280)
            TableColumn("Now", value: \.now) { line in
                switch line.item.now {
                // Apple has files for hardware this Mac lacks.
                case .missing where !line.item.isApple: StateText(text: line.now, isWarning: true).help(line.item.program)
                default: Text(line.row == nil ? line.now : "● \(line.now)").foregroundStyle(line.row == nil ? Palette.dim : Palette.ink).help(line.now).accessibilityLabel(line.now)
                }
            }.width(min: 120, ideal: 130, max: 170)
            TableColumn("Signed by", value: \.signer) { line in
                Group {
                    if line.item.signer == .value(.mismatch) { StateText(text: line.signer, isWarning: true) }
                    else { Text(line.signer).foregroundStyle(line.item.signer.value == nil ? Palette.dim : Palette.ink) }
                }.help(line.signer)
            }.width(min: 180, ideal: 270)
            TableColumn("Runs as", value: \.user) { line in Text(line.user).foregroundStyle(Palette.dim) }.width(min: 60, ideal: 90, max: 140)
        }
        .processTable()
        .contextMenu(forSelectionType: String.self) { ids in menu.items(row(ids, lines), none: "It isn’t running") } primaryAction: { menu.open(row($0, lines)) }
        .overlay {
            if list == nil {
                TableMessage("Reading what starts by itself…", "")
            } else if lines.isEmpty {
                search.isEmpty ? TableMessage("Nothing of yours starts by itself", "Turn on “Show Apple’s own” to see what macOS starts.")
                    : TableMessage("Nothing matches", "Searches names and who signed them.")
            }
        }
    }

    private func row(_ ids: Set<String>, _ lines: [Line]) -> ProcessRow? { lines.first { ids.contains($0.id) }?.row }
}
