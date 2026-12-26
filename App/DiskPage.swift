import MonitorCore
import SwiftUI

struct DiskPage: View {
    let store: Store
    let openAnalysis: () -> Void

    var body: some View {
        let space = store.diskSpace ?? .unavailable("Waiting for the first reading"), analysis = store.diskAnalysis?.value
        PanelSection {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                RowIcon(name: "internaldrive", color: Palette.wired).font(.system(size: 15, weight: .medium))
                ReadingView(reading: space) { space in
                    Text(Format.diskSize(space.free, places: 0)).font(.system(size: 26, weight: .semibold))
                    Text("free of \(Format.diskSize(space.total, places: 0))").foregroundStyle(Palette.dim)
                }
            }
            .accessibilityElement(children: .combine)
            .help("Finder can show more: it also counts space that macOS can free when needed")
            if let space = space.value {
                HStack(spacing: 2) {
                    if let analysis {
                        ForEach(DiskKind.allCases, id: \.self) { kind in
                            kind.color.frame(width: contentWidth * Double(analysis.kinds[kind]?.value ?? 0) / Double(space.total))
                        }
                    } else {
                        Palette.cached.frame(width: contentWidth * Double(space.used) / Double(space.total))
                    }
                }
                .frame(width: contentWidth, height: 14, alignment: .leading)
                .background(Palette.track)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .padding(.vertical, 8)
                .accessibilityHidden(true)
            }
            if let analysis {
                ForEach(DiskKind.allCases, id: \.self) { kind in
                    Row(kind.rawValue, icon: kind.icon, iconColor: kind.color) {
                        ReadingView(reading: analysis.kinds[kind] ?? .unavailable("Not measured")) { Text(Format.diskSize($0)) }
                    }
                    .help(kind == .other ? "Everything else that is in use, including what the app could not read" : "")
                }
                Palette.line.frame(height: 1).padding(.vertical, 10)
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if store.diskProgress != nil {
                        AnalysisProgress(store: store)
                    } else if let analysis {
                        AnalysisAge(date: analysis.date)
                        if analysis.blockedFolders > 0 {
                            Text(analysis.blockedText).foregroundStyle(Palette.warning)
                        }
                    } else if let reason = store.diskAnalysis?.reason {
                        Text(reason).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true)
                    } else {
                        ReadingView(reading: space) { Text("\(Format.diskSize($0.used, places: 0)) used") }
                    }
                }
                .font(.system(size: 12)).foregroundStyle(Palette.dim)
                Spacer()
                if store.diskProgress != nil {
                    Button("Stop", action: store.stopAnalysis)
                } else if analysis != nil {
                    Button("Open analysis", action: openAnalysis)
                } else {
                    Button("Analyse disk", action: store.analyseDisk).buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

/// Views of their own, so a new count redraws only the text.
struct AnalysisProgress: View {
    let store: Store

    var body: some View {
        if let progress = store.diskProgress {
            Text(progress.isComparing ? "Looking for duplicates…" : "Looking at files… \(progress.files.formatted())")
        }
    }
}

struct AnalysisAge: View {
    let date: Date

    var body: some View {
        TimelineView(.periodic(from: date, by: 60)) { Text("Analysed \(Format.ago($0.date.timeIntervalSince(date)))") }
    }
}

extension DiskAnalysis {
    var blockedText: String { blockedFolders == 1 ? "1 folder could not be read" : "\(blockedFolders) folders could not be read" }
}

private extension DiskKind {
    var icon: String {
        switch self {
        case .apps: "square.grid.2x2"
        case .files: "folder"
        case .developer: "hammer"
        case .appData: "shippingbox"
        case .other: "laptopcomputer"
        }
    }

    var color: Color {
        switch self {
        case .apps: Palette.cpu
        case .files: Palette.app
        case .developer: Palette.color(Palette.indigo)
        case .appData: Palette.wired
        case .other: Palette.cached
        }
    }
}
