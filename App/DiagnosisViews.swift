import AppKit
import MonitorCore
import SwiftUI

/// What started and ended while a Processes window was open.
struct TimelineTable: View {
    let events: [ProcessEvent]
    let isSearching: Bool
    let menu: ProcessMenu
    @State private var selection: ProcessEvent.ID?

    var body: some View {
        Table(events, selection: $selection) {
            TableColumn("Time") { event in Text(event.time, format: .dateTime.hour().minute().second()).foregroundStyle(Palette.dim) }.width(70)
            TableColumn("What") { event in
                Text(event.isStart ? "＋ Started" : "− Ended").fontWeight(.semibold)
                    .foregroundStyle(Palette.color(event.isStart ? Palette.green : Palette.red))
                    .accessibilityLabel(event.isStart ? "Started" : "Ended")
            }.width(76)
            TableColumn("Name") { event in ProcessName(name: event.name, path: event.path, icon: ProcessIcons.shared.icon(path: event.path)) }.width(min: 140, ideal: 200, max: 260)
            TableColumn("ID") { event in Text(String(event.pid)).foregroundStyle(Palette.dim) }.width(52)
            TableColumn("User") { event in Text(event.user).foregroundStyle(Palette.dim) }.width(min: 70, ideal: 104, max: 140)
            TableColumn("Details") { event in StateText(text: event.details, isWarning: event.isWarning).help(event.details) }.width(min: 240, ideal: 400)
        }
        .processTable()
        .contextMenu(forSelectionType: ProcessEvent.ID.self) { menu.items(running($0)) } primaryAction: { menu.open(running($0)) }
        .overlay {
            if events.isEmpty {
                isSearching ? TableMessage("Nothing matches", "Searches names, IDs and users.")
                    : TableMessage("Nothing has started or ended yet", "New lines appear here by themselves.")
            }
        }
    }

    private func running(_ ids: Set<ProcessEvent.ID>) -> ProcessRow? {
        events.first { ids.contains($0.id) }.flatMap { event in menu.row(event.pid).flatMap { $0.path == event.path ? $0 : nil } }
    }
}

/// Who uses a file, folder or port.
struct UseTable: View {
    struct Line: Identifiable {
        let use: ProcessUse
        let row: ProcessRow
        let icon: NSImage?
        var id: Int { use.id }
    }

    enum Search {
        case none, looking
        case missing(String)
        case failed(String)
        case found([Line], isPort: Bool)
    }

    let search: Search
    let menu: ProcessMenu
    @State private var selection: Int?

    private var lines: [Line] { if case .found(let lines, _) = search { lines } else { [] } }

    var body: some View {
        Table(lines, selection: $selection) {
            TableColumn("Name") { line in ProcessName(name: line.row.name, path: line.row.path, icon: line.icon) }.width(min: 140, ideal: 200, max: 260)
            TableColumn("ID") { line in Text(String(line.row.pid)).foregroundStyle(Palette.dim) }.width(52)
            TableColumn("User") { line in Text(line.row.user).foregroundStyle(Palette.dim) }.width(min: 70, ideal: 104, max: 140)
            TableColumn("How") { line in
                let text = menu.row(line.row.pid)?.id == line.row.id ? line.use.how : "Ended since you looked"
                Text(text).help(text)
            }.width(min: 280, ideal: 480)
        }
        .processTable()
        .contextMenu(forSelectionType: Int.self) { menu.items(running($0)) } primaryAction: { menu.open(running($0)) }
        .overlay { message }
    }

    @ViewBuilder private var message: some View {
        switch search {
        case .none: TableMessage("Who uses it?", "Type a file, folder, disk or port, then press Return.")
        case .looking: TableMessage("Looking…", "")
        case .missing(let text): TableMessage("There is no “\(text)”", "Check the name, or press Choose…")
        case .failed(let reason): TableMessage("⚠ \(reason)", "Press Look again.", isWarning: true)
        case .found(let lines, let isPort) where lines.isEmpty:
            isPort || Admin.shared.state == .unlocked ? TableMessage(isPort ? "Nobody uses this port" : "Nobody uses it", "") : TableMessage("Nobody you can see uses it", "None of your processes does. A system process still may.")
        case .found: EmptyView()
        }
    }

    private func running(_ ids: Set<Int>) -> ProcessRow? {
        lines.first { ids.contains($0.id) }.flatMap { line in menu.row(line.row.pid).flatMap { $0.id == line.row.id ? $0 : nil } }
    }
}

/// The same right-click menu as in the tree.
struct ProcessMenu {
    let rows: [ProcessRow]
    let actions: ProcessActions
    let openDetails: (ProcessRow) -> Void

    func row(_ pid: Int32) -> ProcessRow? { rows.first { $0.pid == pid && $0.change != .ended } }
    @MainActor func open(_ row: ProcessRow?) { if let row { openDetails(row) } }

    @MainActor @ViewBuilder func items(_ row: ProcessRow?, none: String = "It has ended") -> some View {
        if let row {
            let quitBlock = ProcessControl.quitBlock(row), pauseBlock = ProcessControl.pauseBlock(row)
            Button("Details") { openDetails(row) }
            Divider()
            Button("Quit…") { run(.quit, row) }.disabled(quitBlock?.needsAdmin == false)
            Button("Force quit…") { run(.forceQuit, row) }.disabled(quitBlock?.needsAdmin == false)
            if row.isPaused {
                Button("Resume") { run(.resume, row) }.disabled(quitBlock?.needsAdmin == false)
            } else {
                Button("Pause…") { run(.pause, row) }.disabled(pauseBlock?.needsAdmin == false)
            }
            if let block = quitBlock ?? (row.isPaused ? nil : pauseBlock) {
                Divider()
                Text(block.title)
                Text(block.reason)
            }
        } else {
            Text(none)
        }
    }

    @MainActor private func run(_ action: ProcessActions.Action, _ row: ProcessRow) { actions.run(action, on: row, in: ProcessTree(rows, isTree: true)) }
}

struct ProcessName: View {
    let name, path: String
    let icon: NSImage?

    var body: some View {
        HStack(spacing: 7) {
            Group {
                if let icon { Image(nsImage: icon).resizable() } else { Image(systemName: "gearshape").foregroundStyle(Palette.dim) }
            }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
            Text(name).truncationMode(.middle)
        }
        .help(path.isEmpty ? name : path)
    }
}

struct TableMessage: View {
    let title, text: String
    let isWarning: Bool

    init(_ title: String, _ text: String, isWarning: Bool = false) { (self.title, self.text, self.isWarning) = (title, text, isWarning) }

    var body: some View {
        VStack(spacing: 4) {
            Text(title).fontWeight(.semibold).foregroundStyle(isWarning ? Palette.warning : Palette.ink)
            Text(text).foregroundStyle(Palette.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.background)
    }
}

extension View {
    func processTable() -> some View {
        tableStyle(.inset(alternatesRowBackgrounds: false)).scrollContentBackground(.hidden).lineLimit(1)
    }
}

// MARK: Activity

/// What one process is doing: recorded when asked, never by itself.
struct ActivityView: View {
    let name: String
    let state: ActivityRecorder.State
    let isHidden, hasEnded: Bool
    let record: () -> Void
    let cancel: () -> Void

    var body: some View {
        switch state {
        case .done(let report, let date): ScrollView { answer(report, date) }
        case _ where isHidden: message("macOS doesn’t let us record this process", "Only administrators can.") { UnlockButton() }
        case .recording, .naming:
            message(state == .recording ? "Recording…" : "Working out the names…", state == .recording ? "" : "Large apps can take 10 seconds or more.") {
                ProgressView().controlSize(.small)
                Button("Cancel", action: cancel)
            }
        case .failed(let reason):
            message("⚠ \(reason)", "", isWarning: true) { if !hasEnded { Button("Record again", action: record) } }
        case .ready where hasEnded: message("Nothing was recorded", "It has ended.")
        case .ready:
            message("What is \(name) doing?", "Records it for \(ActivityRecorder.seconds) seconds, then shows where it spends its time.\nIt may run a little slower meanwhile.") {
                Button("Record", action: record).buttonStyle(.borderedProminent)
            }
        }
    }

    private func message(_ title: String, _ text: String, isWarning: Bool = false, @ViewBuilder _ controls: () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 8) {
            Text(title).fontWeight(.semibold).foregroundStyle(isWarning ? Palette.warning : Palette.ink)
            if !text.isEmpty { Text(text).foregroundStyle(Palette.dim).multilineTextAlignment(.center) }
            controls()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func answer(_ report: ActivityReport, _ date: Date) -> some View {
        let isIdle = report.busy < 0.005, threads = report.threads.filter { $0.share >= 0.005 }
        return VStack(alignment: .leading, spacing: 0) {
            Text(isIdle ? "Waiting the whole time" : "Busy \(Format.percent(report.busy)) of the time").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(sentence(report, isIdle)).foregroundStyle(Palette.dim)
            if isIdle {
                heading("What it waited for")
                ForEach(report.waits, id: \.wait) { bar($0.wait.rawValue, $0.threads == 1 ? "1 thread" : "\($0.threads) threads", $0.share) }
            } else {
                heading("Where the time went")
                ForEach(Array(report.functions.filter { $0.share >= 0.005 }.prefix(8).enumerated()), id: \.offset) { bar($0.element.name, $0.element.library, $0.element.share) }
                heading("Threads")
                ForEach(Array(threads.prefix(5).enumerated()), id: \.offset) { bar($0.element.name, "", $0.element.share) }
                if report.threadCount > min(threads.count, 5) {
                    let others = report.threadCount - min(threads.count, 5)
                    Text(threads.count > 5 ? "\(others) more were less busy, or only waited." : others == 1 ? "1 more only waited." : "\(others) more only waited.")
                        .foregroundStyle(Palette.dim).padding(.top, 6)
                }
            }
            HStack {
                Text("Recorded at \(date, format: .dateTime.hour().minute()) for \(ActivityRecorder.seconds) seconds. 100% is one thread that never stops.").font(.system(size: 12)).foregroundStyle(Palette.dim)
                Spacer()
                if !hasEnded { Button("Record again", action: record) }
            }
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sentence(_ report: ActivityReport, _ isIdle: Bool) -> String {
        if isIdle { return report.threadCount == 1 ? "Its only thread did next to nothing while it was recorded." : "None of its \(report.threadCount) threads did any real work while it was recorded." }
        let thread = report.isMainBusiest ? "Its main thread" : "“\(report.threads[0].name)”, its busiest thread,"
        guard report.busy >= 0.9 else { return "\(thread) waited for the rest of it." }
        return "\(thread) hardly ever waited" + (report.isMainBusiest ? ", so it may be slow to react." : ".")
    }

    private func heading(_ text: String) -> some View { Text(text).fontWeight(.semibold).padding(.top, 16).padding(.bottom, 2).accessibilityAddTraits(.isHeader) }

    private func bar(_ name: String, _ detail: String, _ share: Double) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(name).truncationMode(.middle).help(name).frame(maxWidth: .infinity, alignment: .leading)
                Text(detail).foregroundStyle(Palette.dim).truncationMode(.middle).help(detail).frame(width: 130, alignment: .leading)
                Capsule().fill(Palette.track).frame(width: 120, height: 8)
                    .overlay(alignment: .leading) { Capsule().fill(Palette.cpu).frame(width: 120 * min(1, share)) }
                    .clipShape(Capsule())
                    .accessibilityHidden(true)
                Text(Format.percent(share)).frame(width: 44, alignment: .trailing)
            }
            .lineLimit(1).frame(height: 25)
            Palette.track.frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Gives the questions a window to appear on, whichever view is shown.
struct ActionAnchor: NSViewRepresentable {
    let actions: ProcessActions

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        actions.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
