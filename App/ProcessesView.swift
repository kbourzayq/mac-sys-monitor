import AppKit
import MonitorCore
import SwiftUI

struct ProcessesView: View {
    let store: Store
    let openDetails: (ProcessRow) -> Void
    @State private var layout = Layout.tree
    @State private var search = ""
    @State private var sort = ProcessSort()
    @State private var selection: ProcessRow.ID?
    @State private var actions = ProcessActions()

    private enum Layout: String, CaseIterable { case tree = "Tree", list = "List" }

    var body: some View {
        let rows = store.processes?.value ?? []
        let tree = ProcessTree(rows, isTree: layout == .tree, search: search, sort: sort)
        let selected = rows.first { $0.id == selection && $0.change != .ended }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Segments(selection: $layout).frame(width: 154)
                TextField("Name, ID or user", text: $search).textFieldStyle(.roundedBorder).frame(width: 240).accessibilityLabel("Search processes")
                Spacer()
                Group {
                    Button(selected?.isPaused == true ? "Resume" : "Pause…") {
                        if let selected { actions.run(selected.isPaused ? .resume : .pause, on: selected, in: tree) }
                    }
                    Button("Quit…") { if let selected { actions.run(.quit, on: selected, in: tree) } }
                }
                .disabled(selected == nil)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            ProcessTable(tree: tree, isSearching: !search.isEmpty, sort: $sort, selection: $selection, actions: actions, openDetails: openDetails)
                .overlay { message(tree) }
            Palette.line.frame(height: 1)
            HStack {
                Text(count(rows, tree))
                Spacer()
                Text("“—” and “≈”: macOS hides these from normal users. Memory with ≈ is measured another way.")
            }
            .font(.system(size: 12)).foregroundStyle(Palette.dim).lineLimit(1)
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .frame(minWidth: 860, minHeight: 360)
        .font(.system(size: 13))
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        .background(Palette.background)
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
            _ = await ask(block.title, block.reason, ["OK"])
            return
        }
        let outcome: ProcessControl.Outcome
        switch action {
        case .quit:
            guard await ask("Quit “\(row.name)”?", "Asks it to close, so it can finish what it is doing.", ["Quit", "Cancel"]) == 0 else { return }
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
            guard await ask("Force quit “\(row.name)”?", "Ends it at once, and unsaved work is lost." + others, ["Cancel", "Force quit"]) == 1 else { return }
            outcome = await ProcessControl.forceQuit(row)
        case .pause:
            guard await ask("Pause “\(row.name)”?", "It freezes until you resume it: its windows stop answering, and its memory stays in use.", ["Pause", "Cancel"]) == 0 else { return }
            outcome = ProcessControl.pause(row)
        case .resume: outcome = ProcessControl.resume(row)
        }
        await report(outcome, row)
    }

    private func report(_ outcome: ProcessControl.Outcome, _ row: ProcessRow) async {
        switch outcome {
        case .done: break
        case .alreadyEnded: _ = await ask("“\(row.name)” had already ended", "Nothing was stopped.", ["OK"])
        case .stillRunning: _ = await ask("“\(row.name)” is still running", "macOS could not end it.", ["OK"])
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
