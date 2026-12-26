import MonitorCore
import SwiftUI

struct DevPage: View {
    let store: Store
    /// The server whose Stop button was clicked. Asked in its row: a separate window would close the panel.
    @State private var asking: Int32?

    var body: some View {
        // Equal readings don't redraw the page, so the ages need a clock of their own.
        TimelineView(.periodic(from: .now, by: 10)) { page(now: $0.date) }
    }

    private func page(now: Date) -> some View {
        let programs = store.portPrograms ?? .unavailable("Waiting for the first reading")
        return VStack(spacing: 0) {
            PanelSection {
                title("Dev servers", icon: "terminal")
                list(programs, isDev: true, empty: "No dev server is running.", now: now)
            }
            Palette.line.frame(height: 1)
            PanelSection {
                title("Apps and macOS", icon: "square.grid.2x2")
                list(programs, isDev: false, empty: "No app has an open port.", now: now)
                Text("Programs of the system or other users can't be shown.").font(.system(size: 11)).foregroundStyle(Palette.dim).padding(.top, 4)
            }
        }
    }

    private func title(_ text: String, icon: String) -> some View {
        HStack(spacing: 8) {
            RowIcon(name: icon, color: Palette.color(Palette.indigo)).font(.system(size: 15, weight: .medium))
            Text(text).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
        }
        .frame(height: 24)
        .padding(.bottom, 4)
    }

    @ViewBuilder private func list(_ programs: Reading<[PortProgram]>, isDev: Bool, empty: String, now: Date) -> some View {
        ReadingView(reading: programs.map { $0.filter { $0.isDevServer == isDev } }) { rows in
            if rows.isEmpty {
                Text(empty).foregroundStyle(Palette.dim)
            } else if rows.count > 5 {
                // Half a row more shows that the list goes on.
                ScrollView { self.rows(rows, now: now) }.frame(height: 5.5 * PortRow.height)
            } else {
                self.rows(rows, now: now)
            }
        }
        .frame(maxWidth: .infinity, minHeight: PortRow.height, alignment: .leading)
    }

    private func rows(_ rows: [PortProgram], now: Date) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.pid) { program in
                if asking == program.pid {
                    question(program)
                } else {
                    PortRow(program: program, now: now, isStopping: store.stopping.contains(program.pid), hasNotStopped: store.notStopped.contains(program.pid)) {
                        asking = program.pid
                    }
                }
            }
        }
    }

    private func question(_ program: PortProgram) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Stop \(program.name) on port \(String(program.ports.first ?? 0))?").fontWeight(.semibold)
            Text("\(program.project.map { "Project: \($0). " } ?? "")Unsaved work in it may be lost.").foregroundStyle(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                answer("Cancel", text: Palette.ink, fill: Palette.line) { asking = nil }
                    .keyboardShortcut(.cancelAction)
                answer("Stop it", text: Palette.background, fill: Palette.color(Palette.red)) {
                    asking = nil
                    store.stop(program)
                }
            }
            .padding(.top, 8)
        }
        .font(.system(size: 12))
        .padding(10)
        .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .padding(.vertical, 4)
    }

    private func answer(_ title: String, text: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fontWeight(.medium).foregroundStyle(text)
                .padding(.horizontal, 12).frame(height: 28)
                .background(fill, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct PortRow: View {
    static let height: CGFloat = 42
    let program: PortProgram
    let now: Date
    let isStopping: Bool
    let hasNotStopped: Bool
    let stop: () -> Void

    var body: some View {
        let port = String(program.ports.first ?? 0), red = Palette.color(Palette.red)
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(port).fontWeight(.semibold).frame(width: 44, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 4) {
                        Image(systemName: state.icon).foregroundStyle(state.color).frame(width: 14).accessibilityHidden(true)
                        Text(([state.text] + details).joined(separator: " · ")).foregroundStyle(state.isWarning ? Palette.warning : Palette.dim).lineLimit(1)
                    }
                    .font(.system(size: 11))
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .help(help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Port \(port), \(name)")
            .accessibilityValue(([state.isWarning ? "Warning: \(state.text)" : state.text] + details).joined(separator: ", "))
            if program.isDevServer {
                Button(action: stop) {
                    Image(systemName: "stop.fill").font(.system(size: 11)).foregroundStyle(red)
                        .frame(width: 28, height: 28)
                        .background(red.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isStopping)
                .help("Stop \(program.name)")
                .accessibilityLabel("Stop \(program.name) on port \(port)")
            }
        }
        .frame(height: Self.height)
    }

    private var name: String {
        program.isDevServer ? [program.name, program.project].compactMap { $0 }.joined(separator: " · ") : AppLabel.name(program.pid, program.name)
    }

    private var state: (text: String, icon: String, color: Color, isWarning: Bool) {
        if isStopping { return ("Stopping…", "hourglass", Palette.dim, false) }
        if hasNotStopped { return ("Did not stop. It may still be closing.", "exclamationmark.triangle", Palette.warning, true) }
        if program.looksForgotten { return ("Looks forgotten", "exclamationmark.triangle", Palette.warning, true) }
        return program.isOpenToNetwork ? (reach, "globe", Palette.color(Palette.cyan), false) : (reach, "lock", Palette.color(Palette.green), false)
    }

    private var reach: String { program.isOpenToNetwork ? "Open to your network" : "This Mac only" }

    private var details: [String] {
        if isStopping || hasNotStopped { return [] }
        let others = program.ports.dropFirst().map { String($0) }
        let also = others.isEmpty ? nil : others.count > 2 ? "\(others.count) more ports" : "also \(others.joined(separator: ", "))"
        return [also, program.isDevServer ? age : nil].compactMap { $0 }
    }

    private var age: String {
        let minutes = Int(max(0, now.timeIntervalSince(program.started)) / 60)
        return switch minutes {
        case 0: "<1 min"
        case ..<1_440: Format.duration(minutes)
        case ..<2_880: "1 day"
        default: "\(minutes / 1_440) days"
        }
    }

    private var help: String {
        [program.looksForgotten ? "What started it has closed, but it is still running." : nil, "\(reach).",
         program.ports.count > 1 ? "Ports: \(program.ports.map { String($0) }.joined(separator: ", "))" : nil,
         program.folder.map { ($0 as NSString).abbreviatingWithTildeInPath }].compactMap { $0 }.joined(separator: "\n")
    }
}

private extension PortProgram {
    var project: String? { folder.map { ($0 as NSString).lastPathComponent } }
}
