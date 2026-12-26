import AppKit
import MonitorCore
import ServiceManagement
import SwiftUI

struct ProcessesView: View {
    let store: Store
    let openDetails: (ProcessRow) -> Void
    @State private var layout = Layout.tree
    @State private var search = ""
    @State private var sort = ProcessSort()
    @State private var selection: ProcessRow.ID?
    @State private var actions = ProcessActions()

    /// What was looked for last, and what it gave.
    @State private var target = ""
    @State private var found = UseTable.Search.none
    @State private var looking = 0
    @State private var startupItems: StartupList?
    @State private var startupSearch = ""
    @State private var showsApple = false

    private enum Layout: String, CaseIterable { case tree = "Tree", list = "List", timeline = "Timeline", uses = "Who uses it?", startup = "Startup" }

    var body: some View {
        let rows = store.processes?.value ?? []
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Segments(selection: $layout).frame(width: 390)
                if layout == .uses { useControls } else if layout == .startup { startupControls } else {
                    TextField("Name, ID or user", text: $search).textFieldStyle(.roundedBorder).frame(width: 240).accessibilityLabel("Search processes")
                    Spacer()
                    if layout == .timeline { Button("Clear") { store.clearTimeline() }.disabled(store.timeline.isEmpty) } else { controls(rows) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(ActionAnchor(actions: actions))
            switch layout {
            case .tree, .list: processes(rows)
            case .timeline: timeline(rows)
            case .uses: uses(rows)
            case .startup: startup(rows)
            }
        }
        .frame(minWidth: 900, minHeight: 360)
        .font(.system(size: 13))
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        .background(Palette.background)
        .task(id: looking) { if looking > 0 { await look() } }
        // What was found before is no longer the whole answer.
        .onChange(of: Admin.shared.state == .unlocked) { if case .found = found { looking += 1 } }
    }

    private func controls(_ rows: [ProcessRow]) -> some View {
        let selected = rows.first { $0.id == selection && $0.change != .ended }
        return Group {
            Button(selected?.isPaused == true ? "Resume" : "Pause…") { if let selected { run(selected.isPaused ? .resume : .pause, selected, rows) } }
            Button("Quit…") { if let selected { run(.quit, selected, rows) } }
        }
        .disabled(selected == nil)
    }

    private func run(_ action: ProcessActions.Action, _ row: ProcessRow, _ rows: [ProcessRow]) {
        actions.run(action, on: row, in: ProcessTree(rows, isTree: layout == .tree, search: search, sort: sort))
    }

    @ViewBuilder private func processes(_ rows: [ProcessRow]) -> some View {
        let tree = ProcessTree(rows, isTree: layout == .tree, search: search, sort: sort)
        ProcessTable(tree: tree, isSearching: !search.isEmpty, sort: $sort, selection: $selection, actions: actions, openDetails: openDetails)
            .overlay { message(tree) }
        switch Admin.shared.state {
        case .unlocked: foot(count(rows, tree), "You can now quit system processes too. Each one asks first.")
        case .ended: foot("⚠ Admin mode ended unexpectedly. Unlock again to go on.", count(rows, tree), isWarning: true)
        case .failed(let reason): foot("⚠ \(reason). Everything else works as before.", count(rows, tree), isWarning: true)
        case .locked, .unlocking: foot(count(rows, tree), "“—” and “≈”: macOS hides these from normal users. Unlock to read them.")
        }
    }

    @ViewBuilder private func foot(_ left: String, _ right: String, isWarning: Bool = false) -> some View {
        Palette.line.frame(height: 1)
        HStack {
            Text(left).fontWeight(isWarning ? .semibold : .regular).foregroundStyle(isWarning ? Palette.warning : Palette.dim)
            Spacer()
            Text(right)
        }
        .font(.system(size: 12)).foregroundStyle(Palette.dim).lineLimit(1)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func menu(_ rows: [ProcessRow]) -> ProcessMenu { ProcessMenu(rows: rows, actions: actions, openDetails: openDetails) }

    // MARK: Timeline

    @ViewBuilder private func timeline(_ rows: [ProcessRow]) -> some View {
        let search = search.trimmingCharacters(in: .whitespaces)
        let events = search.isEmpty ? store.timeline : store.timeline.filter {
            $0.name.localizedStandardContains(search) || $0.user.localizedStandardContains(search) || String($0.pid).hasPrefix(search)
        }
        TimelineTable(events: events, isSearching: !search.isEmpty, menu: menu(rows))
        foot("Recorded while a Processes window is open, then forgotten.", "The briefest processes can be missed. System ones show at the next refresh.")
    }

    // MARK: Who uses it

    @ViewBuilder private var useControls: some View {
        TextField("File, folder or port", text: $target).textFieldStyle(.roundedBorder).frame(width: 260).onSubmit { looking += 1 }
        Button("Choose…", action: choose)
        Spacer()
        Button("Look again") { looking += 1 }.disabled(target.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    @ViewBuilder private func uses(_ rows: [ProcessRow]) -> some View {
        UseTable(search: found, menu: menu(rows))
        if case .found(let lines, let isPort) = found {
            let count = Set(lines.map(\.row.pid)).count
            foot(count == 1 ? "1 process" : "\(count.formatted()) processes",
                 isPort ? "For ports, macOS names system processes too." : Admin.shared.state == .unlocked ? "System processes are included." : "Files of system processes are hidden, so one of them may use it too.")
        }
    }

    // MARK: Startup

    @ViewBuilder private var startupControls: some View {
        TextField("Name or signer", text: $startupSearch).textFieldStyle(.roundedBorder).frame(width: 170).accessibilityLabel("Search startup items")
        Toggle("Show Apple’s own", isOn: $showsApple)
        Spacer()
        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }.help("Opens System Settings, where you can switch items off")
    }

    @ViewBuilder private func startup(_ rows: [ProcessRow]) -> some View {
        let search = startupSearch.trimmingCharacters(in: .whitespaces), all = StartupTable.shown(startupItems, showsApple: showsApple).count
        let lines = StartupTable.lines(startupItems, showsApple: showsApple, search: search, rows), running = lines.count { $0.row != nil }
        StartupTable(list: startupItems, search: search, showsApple: showsApple, menu: menu(rows))
            .task {
                // Kept while this view is open, so signatures are checked once.
                let reader = StartupReader()
                while !Task.isCancelled {
                    startupItems = await reader.read()
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        let count = search.isEmpty ? "\(all.formatted()) \(all == 1 ? "item" : "items"), \(running) running" : "\(lines.count.formatted()) of \(all.formatted()) items"
        if let problem = startupItems?.problems.first {
            foot("⚠ \(problem)", count, isWarning: true)
        } else {
            foot(startupItems == nil ? "" : count, "To switch one off, open Login Items.")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        target = (url.path as NSString).abbreviatingWithTildeInPath
        looking += 1
    }

    private func look() async {
        let text = target.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return found = .none }
        let what = UseFinder.Target(text)
        if what == .missing { return found = .missing(text) }
        found = .looking
        let result = await UseFinder.find(what)
        guard !Task.isCancelled else { return }
        switch result {
        case .unavailable(let reason): found = .failed(reason)
        case .value(let uses):
            let rows = Dictionary((store.processes?.value ?? []).filter { $0.change != .ended }.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
            let isPort = if case .port = what { true } else { false }
            found = .found(uses.compactMap { use in
                rows[use.pid].map { UseTable.Line(use: use, row: $0, icon: ProcessIcons.shared.icon($0, in: rows)) }
            }, isPort: isPort)
        }
    }

    private func count(_ rows: [ProcessRow], _ tree: ProcessTree) -> String {
        guard store.processes?.value != nil else { return "" }
        let running = rows.filter { $0.change != .ended }
        return search.isEmpty ? "\(running.count.formatted()) processes, \(running.count { $0.uid == getuid() }.formatted()) yours"
            : "\(tree.matches.formatted()) of \(running.count.formatted()) processes"
    }

    @ViewBuilder private func message(_ tree: ProcessTree) -> some View {
        switch store.processes {
        case nil: empty { Text("Reading the processes…").foregroundStyle(Palette.dim) }
        case .unavailable(let reason):
            empty {
                Label(reason, systemImage: "exclamationmark.triangle").fontWeight(.semibold).foregroundStyle(Palette.warning)
                Text("Trying again at every refresh.").foregroundStyle(Palette.dim)
            }
        case .value where tree.top.isEmpty:
            empty {
                Text("No process matches “\(search)”").fontWeight(.semibold)
                Text("Searches names, IDs and users.").foregroundStyle(Palette.dim)
            }
        case .value: EmptyView()
        }
    }

    private func empty(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 4, content: content).frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.background)
    }
}

/// Asks first, then quits or pauses, and says when it didn't work.
@MainActor
final class ProcessActions {
    enum Action { case quit, forceQuit, pause, resume }

    /// Where the questions appear.
    weak var view: NSView?

    func run(_ action: Action, on row: ProcessRow, in tree: ProcessTree) {
        Task { await perform(action, on: row, below: tree.countBelow(row.pid)) }
    }

    private func perform(_ action: Action, on row: ProcessRow, below: Int) async {
        if let block = action == .pause ? ProcessControl.pauseBlock(row) : ProcessControl.quitBlock(row) {
            let answer = await ask(block.title, block.reason, block.needsAdmin ? ["OK", "Unlock…"] : ["OK"])
            if answer == 1 { await Admin.shared.unlock() }
            return
        }
        let outcome: ProcessControl.Outcome, isYours = row.uid == getuid()
        let how = isYours ? "" : " as administrator"
        let warning = ProcessControl.isPartOfMacOS(row.path) ? "It is part of macOS. Something may stop working until you restart the Mac."
            : "It runs for the whole Mac, not only for you. macOS may start it again at once."
        switch action {
        case .quit:
            // For a part of macOS, Return cancels.
            let isRisky = !isYours && ProcessControl.isPartOfMacOS(row.path)
            let isSure = await ask("Quit “\(row.name)”\(how)?", isYours ? "Asks it to close, so it can finish what it is doing." : warning, isRisky ? ["Cancel", "Quit"] : ["Quit", "Cancel"]) == (isRisky ? 1 : 0)
            guard isSure else { return }
            // Apps are asked as the Dock would, so they can offer to save.
            let app = NSRunningApplication(processIdentifier: row.pid).flatMap { $0.activationPolicy == .prohibited ? nil : $0 }
            let terminate: (@MainActor @Sendable () -> Bool)? = if let app { { app.terminate() } } else { nil }
            let answer = await ProcessControl.quit(row, ask: terminate)
            if answer == .stillRunning {
                let reason = (app == nil ? "It did not close after 3 seconds." : "It did not close after 3 seconds. It may be asking you to save something.")
                    + " Force quitting ends it at once, and unsaved work is lost."
                guard await ask("“\(row.name)” is still running", reason, ["Leave it", "Force quit"]) == 1 else { return }
                outcome = await ProcessControl.forceQuit(row)
            } else {
                outcome = answer
            }
        case .forceQuit:
            let others = below == 0 ? "" : below == 1 ? " The process under it normally closes with it." : " The \(below) processes under it normally close with it."
            guard await ask("Force quit “\(row.name)”\(how)?", (isYours ? "Ends it at once, and unsaved work is lost." : warning) + others, ["Cancel", "Force quit"]) == 1 else { return }
            outcome = await ProcessControl.forceQuit(row)
        case .pause:
            guard await ask("Pause “\(row.name)”\(how)?", isYours ? "It freezes until you resume it: its windows stop answering, and its memory stays in use." : "It runs for the whole Mac, and freezes until you resume it.", ["Pause", "Cancel"]) == 0 else { return }
            outcome = await ProcessControl.pause(row)
        case .resume: outcome = await ProcessControl.resume(row)
        }
        await report(outcome, row)
    }

    private func report(_ outcome: ProcessControl.Outcome, _ row: ProcessRow) async {
        switch outcome {
        case .done: break
        case .alreadyEnded: _ = await ask("“\(row.name)” had already ended", "Nothing was stopped.", ["OK"])
        case .stillRunning: _ = await ask("“\(row.name)” is still running", "macOS could not end it.", ["OK"])
        case .noAnswer: _ = await ask("Admin mode did not answer", "Look in the list whether “\(row.name)” is still running.", ["OK"])
        case .refused where row.uid != getuid(): _ = await ask("macOS did not allow it", "It protects some of its programs, even from administrators. “\(row.name)” was left as it was.", ["OK"])
        case .refused: _ = await ask("macOS refused", "“\(row.name)” was left as it was.", ["OK"])
        }
    }

    /// The first button is the one Return presses. Nil if the window has closed.
    private func ask(_ title: String, _ text: String, _ buttons: [String]) async -> Int? {
        guard let window = view?.window, window.isVisible else { return nil }
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = (title, text)
        for title in buttons {
            let button = alert.addButton(withTitle: title)
            button.hasDestructiveAction = title == "Force quit"
        }
        return await alert.beginSheetModal(for: window).rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}
