import AppKit
import MonitorCore
import SwiftUI

struct ProcessDetailsView: View {
    let store: Store
    let icon: NSImage?
    let openDetails: (ProcessRow) -> Void
    @State private var watch: ProcessWatch
    @State private var page = Page.overview
    @State private var showsWholeCommand = false
    @State private var recorder = ActivityRecorder()
    /// Changes with each recording. Nil stops it.
    @State private var recording: UUID?

    private enum Page: String, CaseIterable { case overview = "Overview", files = "Files", connections = "Connections", activity = "Activity" }

    init(_ row: ProcessRow, store: Store, icon: NSImage?, openDetails: @escaping (ProcessRow) -> Void) {
        (self.store, self.icon, self.openDetails) = (store, icon, openDetails)
        _watch = State(initialValue: ProcessWatch(row))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Segments(selection: $page, title: title)
            if let date = watch.endedAt {
                Text("It ended at \(date, format: .dateTime.hour().minute()). These are its last known details.").foregroundStyle(Palette.dim)
            }
            switch page {
            case .overview: overview
            case .files: files
            case .connections: connections
            case .activity:
                ActivityView(name: watch.row.name, state: recorder.state, isHidden: watch.row.uid != getuid() && Admin.shared.state != .unlocked, hasEnded: watch.endedAt != nil,
                             record: { recording = UUID() }, cancel: { recording = nil })
            }
        }
        .padding(16)
        .frame(minWidth: 480, idealWidth: 560, maxWidth: .infinity, minHeight: 380, idealHeight: 500, maxHeight: .infinity, alignment: .topLeading)
        .font(.system(size: 13))
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        .background(Palette.background)
        .task { await watch.follow(store) }
        // Here, so another tab doesn't stop it, but closing the window does.
        .task(id: recording) { if recording != nil { await recorder.record(watch.row) } }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Group {
                if let icon { Image(nsImage: icon).resizable() } else { Image(systemName: "gearshape").font(.system(size: 26)).foregroundStyle(Palette.dim) }
            }
            .frame(width: 36, height: 36)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(watch.row.name).font(.system(size: 17, weight: .semibold)).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                    if watch.endedAt != nil { badge("Ended") } else if watch.row.isPaused { badge("Paused") }
                }
                Text("ID \(String(watch.row.pid))").foregroundStyle(Palette.dim)
            }
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Palette.ink))
    }

    private func title(_ page: Page) -> String {
        let count: Int? = switch page {
        case .overview, .activity: nil
        case .files: watch.details?.files.value?.files.count
        case .connections: watch.details?.connections.value?.count
        }
        return page.rawValue + (count.map { " (\($0.formatted()))" } ?? "")
    }

    // MARK: Overview

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    graph("CPU", watch.row.cpu, color: Palette.cpu, least: 0.1, format: Format.processPercent, value: \.cpu)
                    graph("Memory", watch.row.memory.map { Double($0) }, color: Palette.app, least: 1_048_576, prefix: watch.row.isMemoryApproximate ? "≈ " : "",
                          format: { Format.processMemory(UInt64($0)) }, value: \.memory)
                }
                if watch.endedAt == nil, watch.history.count < 3 {
                    Text("The graphs fill while the Processes window is open.").foregroundStyle(Palette.dim)
                }
                Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 7) {
                    line("Command") { reading(watch.details?.command) { command($0) } }
                    line("Program") { path(watch.row.path.isEmpty ? .unavailable("macOS did not give the path") : .value(watch.row.path)) }
                    line("Folder") { path(watch.details?.folder) }
                    line("Started by") { launcher }
                    line("Started") { reading(watch.details?.started) { started($0) } }
                    line("User") { Text(watch.row.user) }
                    line("Signed by") { reading(watch.signer) { signer($0) } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func graph(_ title: String, _ now: Reading<Double>, color: Color, least: Double, prefix: String = "", format: @escaping (Double) -> String,
                       value: @escaping (HistoryPoint) -> Double?) -> some View {
        let peak = watch.history.compactMap(value).max()
        return VStack(spacing: 5) {
            HStack {
                Text(title).foregroundStyle(Palette.dim)
                Spacer()
                ReadingView(reading: watch.endedAt == nil ? now : .unavailable("It has ended")) { Text(prefix + format($0)).fontWeight(.semibold) }
            }
            LastMinuteGraph(history: watch.history, series: [.init(color: color, isFilled: true, value: value)], fullScale: max(peak ?? 0, least) * 1.1,
                            label: "\(title), last minute", summary: peak.map { "Peak \(format($0))" } ?? "No readings yet")
                .help(peak.map { "Highest in the last minute: \(format($0))" } ?? "")
        }
    }

    private func line(_ title: String, @ViewBuilder _ value: () -> some View) -> some View {
        GridRow {
            Text(title).foregroundStyle(Palette.dim).fixedSize()
            value().frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// The reason is written out, as there is room for it.
    @ViewBuilder private func reading<Value: Sendable>(_ reading: Reading<Value>?, @ViewBuilder _ content: (Value) -> some View) -> some View {
        switch reading {
        case nil: Text("Reading…").foregroundStyle(Palette.dim)
        case .value(let value): content(value)
        case .unavailable(let reason): Text("— \(reason)").foregroundStyle(Palette.dim).accessibilityLabel("Unavailable. \(reason)")
        }
    }

    private func command(_ text: String) -> some View {
        let isLong = text.count > 240
        return VStack(alignment: .leading, spacing: 4) {
            code(isLong && !showsWholeCommand ? text.prefix(240) + "…" : text)
            if isLong { Button(showsWholeCommand ? "Show less" : "Show all") { showsWholeCommand.toggle() }.controlSize(.small) }
        }
    }

    private func path(_ path: Reading<String>?) -> some View { reading(path) { code(Self.short($0)) } }

    private func code(_ text: String) -> some View {
        Text(text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private static func short(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    @ViewBuilder private var launcher: some View {
        if let row = watch.launcher {
            let name = "\(row.name) (\(String(row.pid)))"
            if store.processes?.value?.contains(where: { $0.id == row.id && $0.change != .ended }) == true {
                Button(name) { openDetails(row) }.buttonStyle(.plain).foregroundStyle(Palette.cpu).help("Show its details")
            } else {
                Text(name)
            }
        } else {
            let reason = watch.row.launcher == 0 ? "It starts with the Mac" : "What started it is not running"
            reading(watch.details == nil ? nil : Reading<String>.unavailable(reason)) { Text($0) }
        }
    }

    private func started(_ date: Date) -> some View {
        let day = Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "en_GB")))
        let time = date.formatted(.dateTime.hour().minute())
        return Text("\(day) at \(time)" + (watch.endedAt == nil ? ", \(Format.ago(-date.timeIntervalSinceNow))" : ""))
    }

    @ViewBuilder private func signer(_ signer: Signer) -> some View {
        switch signer {
        case .apple: Text("Apple")
        case .appStore: Text("App Store")
        case .developer(let name): Text("\(name), a developer known to Apple")
        case .unknown(let name): Text("“\(name)”, not known to Apple")
        case .nobody: Text("Nobody. Normal for tools built on a Mac")
        case .mismatch: StateText(text: "The program doesn’t match its signature. It may have been changed.", isWarning: true)
        }
    }

    // MARK: Files and connections

    @ViewBuilder private var files: some View {
        switch watch.details?.files {
        case nil: message("Reading…")
        case .unavailable: hidden("open files")
        case .value(let open) where open.files.isEmpty: message("No open files", Self.withoutPath(open.withoutPath))
        case .value(let open):
            list(open.files, id: \.path, foot: "Files open right now. Ones opened and closed in between are missed. \(Self.withoutPath(open.withoutPath))") {
                Text("File").frame(maxWidth: .infinity, alignment: .leading)
                Text("Open for").frame(width: 76, alignment: .leading)
            } row: { file in
                Text(Self.short(file.path)).truncationMode(.middle).help(file.path).frame(maxWidth: .infinity, alignment: .leading)
                Text(file.isRead && file.isWritten ? "Read, write" : file.isWritten ? "Write" : "Read").foregroundStyle(Palette.dim).frame(width: 76, alignment: .leading)
            }
        }
    }

    private static func withoutPath(_ count: Int) -> String { count == 0 ? "" : count == 1 ? "1 more has no path." : "\(count) more have no path." }

    @ViewBuilder private var connections: some View {
        switch watch.details?.connections {
        case nil: message("Reading…")
        case .unavailable: hidden("connections")
        case .value(let found) where found.isEmpty: message("No connections", "It isn’t using the network right now.")
        case .value(let found):
            list(found, id: \.self, foot: "Addresses only: looking up names would ask a server on the internet.") {
                Text("Type").frame(width: 40, alignment: .leading)
                Text("This Mac").frame(maxWidth: .infinity, alignment: .leading)
                Text("Other end").frame(maxWidth: .infinity, alignment: .leading)
                Text("State").frame(width: 78, alignment: .leading)
            } row: { connection in
                Text(connection.isTCP ? "TCP" : "UDP").foregroundStyle(Palette.dim).frame(width: 40, alignment: .leading)
                Text(connection.local).truncationMode(.middle).help(connection.local).frame(maxWidth: .infinity, alignment: .leading)
                Text(connection.remote).truncationMode(.middle).help(connection.remote).frame(maxWidth: .infinity, alignment: .leading)
                Text(connection.state ?? "").frame(width: 78, alignment: .leading)
            }
        }
    }

    private func list<Item, ID: Hashable>(_ items: [Item], id: KeyPath<Item, ID>, foot: String, @ViewBuilder head: () -> some View,
                                          @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8, content: head).font(.system(size: 12)).foregroundStyle(Palette.dim).frame(height: 24)
            Palette.line.frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items, id: id) { item in
                        HStack(spacing: 8) { row(item) }.lineLimit(1).frame(height: 24).accessibilityElement(children: .combine)
                        Palette.track.frame(height: 1)
                    }
                }
            }
            Text(foot).font(.system(size: 12)).foregroundStyle(Palette.dim).padding(.top, 10)
        }
    }

    @ViewBuilder private func hidden(_ what: String) -> some View {
        if Admin.shared.state == .unlocked {
            message("macOS did not give the \(what)", "Admin mode is on, but this process stays hidden.")
        } else {
            message("macOS hides the \(what) of this process", "Only administrators can see them.") { UnlockButton().padding(.top, 8) }
        }
    }

    private func message(_ title: String, _ text: String = "", @ViewBuilder _ controls: () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 4) {
            Text(title).fontWeight(.semibold)
            Text(text).foregroundStyle(Palette.dim)
            controls()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
