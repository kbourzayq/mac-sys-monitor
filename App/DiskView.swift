import AppKit
import MonitorCore
import SwiftUI

/// The analysis window. Only its Clean up tab can move a file.
struct DiskView: View {
    let store: Store
    @State private var page = Page.folders
    /// Nil until the user goes somewhere: then it is the home folder.
    @State private var folder: [String]?

    private enum Page: String, CaseIterable {
        case folders = "Folders", large = "Large files", old = "Old files", duplicates = "Duplicates", cleanup = "Clean up"

        var icon: (name: String, hue: Palette.Hue) {
            switch self {
            case .folders: ("folder", Palette.orange)
            case .large: ("doc", Palette.orange)
            case .old: ("clock", Palette.orange)
            case .duplicates: ("doc.on.doc", Palette.orange)
            case .cleanup: ("sparkles", Palette.orange)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Segments(selection: $page, icon: \.icon, isOneLine: true)
            switch store.diskAnalysis {
            case .value(let analysis):
                if analysis.blockedFolders > 0, page != .cleanup { blocked(analysis) }
                switch page {
                case .folders: folders(analysis)
                case .large:
                    note("The biggest files. What is inside apps and photo libraries is not listed.")
                    files(analysis.largeFiles, none: "No files over 10 MB") { analysis.place($0.path) }
                case .old:
                    note("Over 100 MB, and neither opened nor changed for a year, as far as macOS knows.")
                    files(analysis.oldFiles, none: "No old files") { "Last used \(Self.month($0.lastUsed)), in \(analysis.place($0.path))" }
                case .duplicates: duplicates(analysis)
                case .cleanup: CleanupView(store: store, analysis: analysis)
                }
            case .unavailable(let reason): empty(reason)
            case nil: empty("Not analysed yet")
            }
            if page != .cleanup || store.diskAnalysis?.value == nil {
                HStack {
                    Text("Nothing is removed here. Use Clean up for that.")
                    Spacer()
                    if store.diskProgress != nil {
                        AnalysisProgress(store: store)
                        Button("Stop", action: store.stopAnalysis)
                    } else {
                        if let date = store.diskAnalysis?.value?.date { AnalysisAge(date: date) }
                        Button("Analyse again", action: store.analyseDisk).disabled(store.isCleaning)
                    }
                }
                .font(.system(size: 11)).foregroundStyle(Palette.dim)
            }
        }
        .padding(16)
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .font(.system(size: 13))
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        .background(Palette.background)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Palette.dim)
    }

    private func empty(_ text: String) -> some View {
        Text(text).foregroundStyle(Palette.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func blocked(_ analysis: DiskAnalysis) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lock").foregroundStyle(Palette.warning).accessibilityHidden(true)
            Text("\(analysis.blockedText), so what is inside is missing here").font(.system(size: 12))
            Spacer()
            Button("Give access…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
            }
            .help("Opens System Settings. Turn on Full Disk Access for Mac Sys Monitor there, then analyse again.")
        }
        .padding(8)
        .background(Palette.warning.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Folders

    @ViewBuilder private func folders(_ analysis: DiskAnalysis) -> some View {
        let wanted = folder ?? analysis.home
        // A folder can be gone after a new analysis.
        let path = analysis.root.child(wanted[...]) == nil ? [] : wanted
        let item = analysis.root.child(path[...]) ?? analysis.root
        HStack(spacing: 5) {
            ForEach(crumbs(path, home: analysis.home), id: \.path) { crumb in
                if !crumb.path.isEmpty { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).accessibilityHidden(true) }
                Button(crumb.name) { folder = crumb.path }
                    .buttonStyle(.plain).lineLimit(1).truncationMode(.middle)
                    .fontWeight(crumb.path == path ? .semibold : .regular)
                    .foregroundStyle(crumb.path == path ? Palette.ink : Palette.dim)
            }
            Spacer()
            Text(Format.diskSize(item.bytes)).fixedSize()
        }
        .font(.system(size: 12)).foregroundStyle(Palette.dim)
        let largest = max(item.children.first?.bytes ?? 0, item.smaller, 1)
        list {
            ForEach(item.children, id: \.name) { child in
                ItemRow(name: child.name, icon: child.isFolder ? "folder" : "doc", bytes: child.bytes, largest: largest, opensFolder: child.isFolder) {
                    if child.isFolder { folder = path + [child.name] } else { Self.reveal(["/" + (path + [child.name]).joined(separator: "/")]) }
                }
            }
            if item.smaller > 0 {
                ItemRow(name: item.children.isEmpty ? "Files and folders under 10 MB" : "Everything smaller", icon: "ellipsis", color: Palette.dim,
                        bytes: item.smaller, largest: largest) { Self.reveal(["/" + path.joined(separator: "/")]) }
            }
        }
        .id(path) // Starts at the top of each folder.
    }

    private func crumbs(_ path: [String], home: [String]) -> [(name: String, path: [String])] {
        let isInHome = path.starts(with: home)
        let steps = (0...path.count).filter { !isInHome || $0 == 0 || $0 >= home.count }
        return steps.map { count in
            let name = count == 0 ? FileManager.default.displayName(atPath: "/") : isInHome && count == home.count ? "Home" : path[count - 1]
            return (name, Array(path.prefix(count)))
        }
    }

    // MARK: Files

    @ViewBuilder private func files(_ files: [DiskFile], none: String, note: @escaping (DiskFile) -> String) -> some View {
        if files.isEmpty { empty(none) } else {
            list {
                ForEach(files, id: \.path) { file in
                    ItemRow(name: file.path.lastComponent, note: note(file), icon: "doc", bytes: file.bytes, largest: files[0].bytes) { Self.reveal([file.path]) }
                }
            }
        }
    }

    @ViewBuilder private func duplicates(_ analysis: DiskAnalysis) -> some View {
        let groups = analysis.duplicates
        if groups.isEmpty { empty("No duplicates over 1 MB among your files") } else {
            note("Your files with the same content. Keeping one of each would free \(Format.diskSize(groups.reduce(0) { $0 + $1.savings })).")
            list {
                ForEach(groups, id: \.paths) { group in
                    let places = Set(group.paths.map(analysis.place)).sorted().joined(separator: ", ")
                    ItemRow(name: group.paths[0].lastComponent, note: "\(group.paths.count) copies: \(places)", icon: "doc.on.doc",
                            bytes: group.savings, largest: groups[0].savings) { Self.reveal(group.paths) }
                }
            }
        }
    }

    private func list(@ViewBuilder _ rows: () -> some View) -> some View {
        ScrollView { LazyVStack(spacing: 0) { rows() } }.frame(maxHeight: .infinity)
    }

    static func month(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "en")))
    }

    private static func reveal(_ paths: [String]) {
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }
}

private struct ItemRow: View {
    let name: String
    var note: String?
    let icon: String
    var color = Palette.wired
    let bytes, largest: UInt64
    /// Otherwise a click shows it in Finder.
    var opensFolder = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                RowIcon(name: icon, color: color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).lineLimit(1).truncationMode(.middle)
                    if let note { Text(note).font(.system(size: 11)).foregroundStyle(Palette.dim).lineLimit(1).truncationMode(.middle) }
                }
                .help(note.map { "\(name)\n\($0)" } ?? name)
                Spacer(minLength: 0)
                Capsule().fill(Palette.track)
                    .overlay(alignment: .leading) { Capsule().fill(color).frame(width: 260 * Double(bytes) / Double(largest)) }
                    .frame(width: 260, height: 8)
                Text(Format.diskSize(bytes)).frame(width: 68, alignment: .trailing)
                Image(systemName: opensFolder ? "chevron.right" : "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.dim).frame(width: 14)
                    .help(opensFolder ? "Open" : "Show in Finder")
            }
            .frame(height: note == nil ? 30 : 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel([name, note, Format.diskSize(bytes)].compactMap(\.self).joined(separator: ", "))
        .accessibilityHint(opensFolder ? "Opens the folder" : "Shows it in Finder")
        .accessibilityAction(.default, action)
    }
}

private extension String {
    var lastComponent: String { split(separator: "/").last.map(String.init) ?? self }
}

extension DiskAnalysis {
    /// The folder a file is in, as seen from the home folder.
    func place(_ path: String) -> String {
        let folder = path.split(separator: "/").dropLast().map(String.init)
        guard folder.starts(with: home) else { return "/" + folder.joined(separator: "/") }
        return folder.count == home.count ? "Home" : folder.dropFirst(home.count).joined(separator: "/")
    }
}
