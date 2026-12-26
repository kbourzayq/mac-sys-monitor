import AppKit
import MonitorCore
import SwiftUI

/// The Clean up tab. Nothing is ticked in advance, and nothing moves without a confirmation.
struct CleanupView: View {
    let store: Store
    let analysis: DiskAnalysis
    @State private var ticked: Set<String> = []
    @State private var isAsking = false
    @State private var running = Self.runningApps()

    private var isBusy: Bool { store.isCleaning || store.diskProgress != nil }
    /// An app may have been opened since its cache was ticked.
    private var chosen: [CleanupItem] { store.cleanup.filter { ticked.contains($0.id) && !$0.isInUse(by: running) } }

    var body: some View {
        let chosen = chosen, size = Format.diskSize(chosen.reduce(0) { $0 + $1.bytes })
        VStack(alignment: .leading, spacing: 12) {
            if !store.trashed.isEmpty { done }
            if !store.cleanupProblems.isEmpty { problems }
            if store.cleanup.isEmpty {
                Text("Nothing to suggest").foregroundStyle(Palette.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        section("Can be rebuilt", "Apps make or download these again", store.cleanup.filter { !$0.isUserFile })
                        if Set(store.cleanup.map(\.isUserFile)).count == 2 { Palette.line.frame(height: 1).padding(.vertical, 8) }
                        section("Your own files", "Only you know if you still need these", store.cleanup.filter(\.isUserFile))
                    }
                }
                .frame(maxHeight: .infinity)
            }
            HStack {
                Text(chosen.isEmpty ? "Nothing ticked" : "\(chosen.count) ticked, \(size)").foregroundStyle(Palette.dim)
                Spacer()
                if store.diskProgress != nil { AnalysisProgress(store: store).foregroundStyle(Palette.dim) }
                Button("Move to Trash…") { isAsking = true }.buttonStyle(.borderedProminent).disabled(chosen.isEmpty || isBusy)
            }
        }
        .alert("Move \(chosen.count == 1 ? "1 item" : "\(chosen.count) items") to the Trash?", isPresented: $isAsking) {
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash") { move(chosen) }
        } message: {
            Text("\(names(chosen)). \(size) in all. You can put them back until you empty the Trash.")
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in running = Self.runningApps() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in running = Self.runningApps() }
    }

    private func move(_ items: [CleanupItem]) {
        ticked = []
        Task { await store.moveToTrash(Set(items.map(\.id)), running: Self.runningApps()) }
    }

    private static func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.map { RunningApp(id: $0.bundleIdentifier ?? "", name: $0.localizedName ?? "") }
    }

    // MARK: After a cleanup

    private var done: some View {
        let items = store.trashed.map(\.item)
        return HStack(spacing: 8) {
            Image(systemName: "checkmark.circle").foregroundStyle(Palette.app).accessibilityHidden(true)
            Text("\(items.count == 1 ? "1 item" : "\(items.count) items"), \(Format.diskSize(items.reduce(0) { $0 + $1.bytes })), moved to the Trash. Empty it to free the space.")
            Spacer()
            Button("Undo") { Task { await store.undoCleanup() } }.disabled(isBusy)
            Button("Open Trash") {
                if let trash = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first { NSWorkspace.shared.open(trash) }
            }
        }
        .font(.system(size: 12))
        .padding(8)
        .background(Palette.app.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
    }

    private var problems: some View {
        let problems = store.cleanupProblems
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(problems.prefix(4), id: \.item.id) { Text("Left alone: \(name($0.item)), because \($0.reason)") }
            if problems.count > 4 { Text("And \(problems.count - 4) more") }
        }
        .font(.system(size: 12))
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warning.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: The list

    @ViewBuilder private func section(_ title: String, _ note: String, _ items: [CleanupItem]) -> some View {
        if !items.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Text(note).font(.system(size: 12)).foregroundStyle(Palette.dim)
                Spacer()
                Text(Format.diskSize(items.reduce(0) { $0 + $1.bytes })).fontWeight(.semibold)
            }
            .padding(.top, 6).padding(.trailing, 24)
            ForEach(items) { row($0) }
        }
    }

    private func row(_ item: CleanupItem) -> some View {
        let isInUse = item.isInUse(by: running), name = name(item)
        let note = note(item) + (isInUse ? ". Quit the app first" : "")
        let isTicked = Binding { ticked.contains(item.id) && !isInUse } set: { if $0 { ticked.insert(item.id) } else { ticked.remove(item.id) } }
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Toggle("\(name), \(note), \(Format.diskSize(item.bytes))", isOn: isTicked).toggleStyle(.checkbox).labelsHidden()
                HStack(spacing: 10) {
                    RowIcon(name: icon(item), color: isInUse ? Palette.dim : color(item))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).lineLimit(1).truncationMode(.middle)
                        Text(note).font(.system(size: 11)).foregroundStyle(Palette.dim).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    Text(Format.diskSize(item.bytes))
                }
                .foregroundStyle(isInUse ? Palette.dim : Palette.ink)
                .contentShape(Rectangle())
                .onTapGesture { isTicked.wrappedValue.toggle() }
                .accessibilityHidden(true) // The checkbox says it all.
            }
            .disabled(isInUse || isBusy)
            Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.dim).frame(width: 14, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Show in Finder").accessibilityLabel("Show \(name) in Finder")
        }
        .frame(height: 38)
        .help(item.path)
    }

    private func name(_ item: CleanupItem) -> String {
        if let title = item.title { return title }
        let last = item.url.lastPathComponent
        if case .oldProject = item.reason { return "\(item.url.deletingLastPathComponent().lastPathComponent), \(last)" }
        guard let owner = item.owner, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: owner) else { return last }
        return app.deletingPathExtension().lastPathComponent
    }

    private func names(_ items: [CleanupItem]) -> String {
        items.prefix(3).map(name).joined(separator: "; ") + (items.count > 3 ? "; and \(items.count - 3) more" : "")
    }

    private func note(_ item: CleanupItem) -> String {
        switch item.reason {
        case .appCache: return "App cache"
        case .download: return "Downloaded again when needed"
        case .buildFiles: return "The next build takes longer"
        case .oldProject(let lastUsed): return "Not used for \(Int(Date.now.timeIntervalSince(lastUsed) / 86_400 / 30)) months, in \(analysis.place(item.path))"
        case .oldFile(let lastUsed): return "Last used \(DiskView.month(lastUsed)), in \(analysis.place(item.path))"
        case .extraCopy(let kept): return "Extra copy, in \(analysis.place(item.path)). One stays in \(analysis.place(kept))"
        }
    }

    private func color(_ item: CleanupItem) -> Color {
        switch item.reason {
        case .appCache, .download: Palette.wired
        case .buildFiles, .oldProject: Palette.color(Palette.indigo)
        case .oldFile, .extraCopy: Palette.app
        }
    }

    private func icon(_ item: CleanupItem) -> String {
        switch item.reason {
        case .appCache: "app.dashed"
        case .download: "shippingbox"
        case .buildFiles, .oldProject: "hammer"
        case .oldFile: "doc"
        case .extraCopy: "doc.on.doc"
        }
    }
}
