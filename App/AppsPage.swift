import AppKit
import MonitorCore
import SwiftUI

struct AppsPage: View {
    let store: Store
    @State private var column = Column.cpu

    private enum Column: String, CaseIterable {
        case cpu = "CPU", memory = "Memory", power = "Power"

        var width: CGFloat {
            switch self {
            case .cpu: 46
            case .memory: 68
            case .power: 58
            }
        }

        func text(_ app: AppUsage) -> String {
            switch self {
            case .cpu: Format.appPercent(app.cpu)
            case .memory: Format.gigabytes(app.memory)
            case .power: Format.watts(app.watts)
            }
        }

        func top(_ apps: [AppUsage]) -> [AppUsage] {
            switch self {
            case .cpu: Calculator.top(apps, by: \.cpu)
            case .memory: Calculator.top(apps, by: \.memory)
            case .power: Calculator.top(apps, by: \.watts)
            }
        }

        var help: String {
            switch self {
            case .cpu: "100% is one full core"
            case .memory: "Memory of the app and its helpers"
            case .power: "Estimated by macOS"
            }
        }
    }

    var body: some View {
        let apps = store.apps ?? .unavailable("Waiting for the first reading")
        let rows = column.top(apps.value ?? [])
        PanelSection {
            HStack(spacing: 0) {
                RowIcon(name: "square.stack.3d.up", color: Palette.cpu).font(.system(size: 15, weight: .medium))
                Text("Top apps").fontWeight(.semibold).accessibilityAddTraits(.isHeader).padding(.leading, 8)
                Spacer(minLength: 0)
                ForEach(Column.allCases, id: \.self) { header($0) }
            }
            .padding(.bottom, 6)
            // Always five rows high, so the panel doesn't jump while it measures.
            ForEach(0..<5, id: \.self) { index in
                Group {
                    if index < rows.count {
                        row(rows[index])
                    } else if index == 0 {
                        ReadingView(reading: apps) { _ in EmptyView() }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24, alignment: .leading)
            }
        }
    }

    private func header(_ item: Column) -> some View {
        Button { column = item } label: {
            HStack(spacing: 2) {
                Text(item.rawValue).fontWeight(item == column ? .semibold : .regular)
                if item == column { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
            }
            .font(.system(size: 12))
            .foregroundStyle(item == column ? Palette.ink : Palette.dim)
            .fixedSize()
            .frame(width: item.width, height: 22, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.help)
        .accessibilityLabel("Sort by \(item.rawValue)")
        .accessibilityAddTraits(item == column ? .isSelected : [])
    }

    private func row(_ app: AppUsage) -> some View {
        HStack(spacing: 0) {
            AppLabel(pid: app.pid, name: app.name)
            Spacer(minLength: 0)
            ForEach(Column.allCases, id: \.self) { item in
                Text(item.text(app))
                    .fontWeight(item == column ? .semibold : .regular)
                    .foregroundStyle(item == column ? Palette.ink : Palette.dim)
                    .fixedSize()
                    .frame(width: item.width, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppLabel.name(app.pid, app.name))
        .accessibilityValue(Column.allCases.map { "\($0.rawValue) \($0.text(app))" }.joined(separator: ", "))
    }
}

struct AppLabel: View {
    let pid: Int32
    let name: String

    static func name(_ pid: Int32, _ name: String) -> String {
        NSRunningApplication(processIdentifier: pid)?.localizedName ?? name
    }

    var body: some View {
        let name = Self.name(pid, name)
        HStack(spacing: 8) {
            if let icon = NSRunningApplication(processIdentifier: pid)?.icon {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            } else {
                RowIcon(name: "gearshape", color: Palette.dim)
            }
            Text(name).lineLimit(1).help(name)
        }
    }
}
