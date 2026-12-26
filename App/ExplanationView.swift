import AppKit
import MonitorCore
import SwiftUI

/// A click on a chart. It keeps its answer, so new readings don't change it while it's read.
struct PickedMoment {
    let time: Date
    /// What the chart showed, such as "Memory 24.1 GB".
    let value: String
    let explanation: Explanation
}

struct ExplanationView: View {
    let moment: PickedMoment

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(moment.time, format: .dateTime.hour().minute()).foregroundStyle(Palette.dim)
                Spacer()
                Text(moment.value).fontWeight(.semibold).lineLimit(1)
            }
            .font(.system(size: 12))
            Text(moment.explanation.headline).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if !moment.explanation.rows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(moment.explanation.rows.indices, id: \.self) { index in
                        let row = moment.explanation.rows[index]
                        NotedAppRow(app: row.app) { Text(row.value).fontWeight(.medium) }
                    }
                }
            }
            if let detail = moment.explanation.detail {
                Text(detail).font(.system(size: 11)).foregroundStyle(Palette.dim)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .font(.system(size: 13))
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }
}

/// Nil stands for all that macOS doesn't show per app.
struct NotedAppRow<Value: View>: View {
    let app: AppNote.App?
    var others = "macOS and others"
    @ViewBuilder let value: Value

    var body: some View {
        HStack(spacing: 8) {
            if let bundle = app?.bundle, FileManager.default.fileExists(atPath: bundle) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: bundle)).resizable().frame(width: 18, height: 18).accessibilityHidden(true)
            } else {
                RowIcon(name: app == nil ? "laptopcomputer" : "gearshape", color: Palette.dim)
            }
            Text(app?.name ?? others).lineLimit(1)
            Spacer()
            value
        }
        .foregroundStyle(app == nil ? Palette.dim : Palette.ink)
        .frame(height: 24)
        .accessibilityElement(children: .combine)
    }
}

/// "Why is my Mac slow?", then its answer in the same place.
struct SlowView: View {
    let store: Store

    var body: some View {
        if let answer = store.slowAnswer {
            let text = answer.text { AppLabel.name($0.pid, $0.name) }, (icon, color) = answer.look
            HStack(alignment: .top, spacing: 8) {
                RowIcon(name: icon, color: color).font(.system(size: 15, weight: .medium))
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.title).fontWeight(.semibold)
                    Text(text.body).font(.system(size: 12)).foregroundStyle(Palette.dim)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
            .onAppear { AccessibilityNotification.Announcement("\(text.title). \(text.body)").post() }
        } else if store.isFindingSlowness {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking for 3 seconds…").foregroundStyle(Palette.dim)
            }
            .frame(maxWidth: .infinity, minHeight: 32)
        } else {
            Button(action: store.findSlowness) {
                HStack(spacing: 6) {
                    Image(systemName: "questionmark.circle").foregroundStyle(Palette.cpu).accessibilityHidden(true)
                    Text("Why is my Mac slow?").fontWeight(.medium)
                }
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(Palette.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

private extension SlowAnswer {
    var look: (icon: String, color: Color) {
        switch self {
        case .hot: ("thermometer.high", Palette.warning)
        case .memory: ("memorychip", Palette.warning)
        case .busy, .busyWithoutApp: ("cpu", Palette.warning)
        case .disk: ("internaldrive", Palette.warning)
        case .nothing(unread: []): ("checkmark.circle", Palette.color(Palette.green))
        case .nothing: ("questionmark.circle", Palette.dim)
        }
    }
}
