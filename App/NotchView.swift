import MonitorCore
import SwiftUI

struct NotchView: View {
    static let lineHeight: CGFloat = 31, messageHeight: CGFloat = 54

    let store: Store
    let model: NotchModel
    let open: () -> Void
    let content: AnyView
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What is in the drawer. It stays there while the drawer closes.
    @State private var drawer = NotchModel.State.rest
    @State private var drawerHeight: CGFloat = 0
    /// How far the drawer is out.
    @State private var shownHeight: CGFloat = 0
    @State private var isOpen = false
    /// Once out, a longer or shorter page grows from the top instead of sliding.
    @State private var isSliding = true

    private var radius: CGFloat { isOpen ? 24 : shownHeight > 0 ? 16 : 10 }

    var body: some View {
        VStack(spacing: 0) {
            NotchNumbers(store: store).padding(.horizontal, 19).opacity(isOpen ? 0 : 1).accessibilityHidden(isOpen)
                .frame(width: model.restWidth, height: model.notch.height)
            VStack(spacing: 0) { drawerContent }
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                    drawerHeight = height
                    move()
                }
                // A reading that arrives during the slide moves with the rest.
                .geometryGroup()
                // Its lower edge leads, so it comes out from under the notch.
                .frame(height: shownHeight, alignment: isSliding ? .bottom : .top)
                .clipped()
        }
        .frame(width: isOpen ? NotchModel.openWidth : model.restWidth)
        .background(.black)
        .clipShape(NotchShape(radius: radius))
        .contentShape(NotchShape(radius: radius))
        .accessibilityElement(children: isOpen ? .contain : .combine)
        .accessibilityAddTraits(isOpen ? [] : .isButton)
        .accessibilityAction { if !isOpen { open() } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        .onChange(of: model.state) {
            isSliding = true
            if model.state != .rest { drawer = model.state }
            move()
        }
    }

    private func move() {
        let state = model.state
        withAnimation(reduceMotion ? nil : .smooth(duration: NotchModel.slide)) {
            shownHeight = state == .rest ? 0 : drawerHeight
            isOpen = state == .open
        } completion: {
            guard model.state == state else { return }
            if state == .rest { drawer = .rest } else { isSliding = false }
        }
    }

    @ViewBuilder private var drawerContent: some View {
        switch drawer {
        case .rest: EmptyView()
        case .hover: NotchGlance(store: store).padding(.horizontal, 19).frame(width: model.restWidth, height: Self.lineHeight, alignment: .top)
        case .message(let message): messageView(message).frame(width: model.restWidth)
        case .open: content.frame(width: NotchModel.openWidth)
        }
    }

    private func messageView(_ message: NotchMessage) -> some View {
        HStack(spacing: 10) {
            Image(systemName: message.icon).font(.system(size: 20, weight: .medium))
                .foregroundStyle(message.isWarning ? Palette.warning : Palette.app).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(message.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(message.body).font(.system(size: 11)).foregroundStyle(Palette.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 19).padding(.bottom, 8)
        .frame(height: Self.messageHeight)
    }
}

/// Views of their own, so a new reading redraws only the numbers.
private struct NotchNumbers: View {
    let store: Store

    var body: some View {
        let alerts = store.alerts, waiting = "Waiting for the first reading"
        HStack {
            NotchValue(icon: alerts.contains(.hot) ? SystemAlert.hot.icon : "cpu", color: Palette.cpu, title: "CPU",
                       reading: (store.snapshot?.cpu ?? .unavailable(waiting)).map { Format.percent($0.total) },
                       isWarning: alerts.contains(.hot) || alerts.contains(.cpuBusy))
            Spacer()
            NotchValue(icon: "memorychip", color: Palette.app, title: "Memory",
                       reading: (store.snapshot?.memory ?? .unavailable(waiting)).map { Format.percent($0.usedFraction) },
                       isWarning: alerts.contains(.memory))
        }
    }
}

private struct NotchGlance: View {
    let store: Store

    var body: some View {
        let waiting = "Waiting for the first reading", network = store.snapshot?.network ?? .unavailable(waiting)
        HStack {
            NotchValue(icon: "thermometer.medium", color: Palette.color(Palette.red), title: "Chip temperature",
                       reading: (store.glanceChip ?? .unavailable(waiting)).map { Format.degrees($0, inFahrenheit: store.preferences.usesFahrenheit) })
            Spacer()
            NotchValue(icon: "arrow.down", color: Palette.color(Palette.indigo), title: "Download",
                       reading: network.map { Format.speedText($0.down, inBits: store.preferences.usesBits) })
            Spacer()
            NotchValue(icon: "arrow.up", color: Palette.wired, title: "Upload",
                       reading: network.map { Format.speedText($0.up, inBits: store.preferences.usesBits) })
        }
        .padding(.top, 5)
    }
}

private struct NotchValue: View {
    let icon: String
    let color: Color
    let title: String
    let reading: Reading<String>
    var isWarning = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(isWarning ? Palette.warning : color).accessibilityLabel(isWarning ? "Warning, \(title)" : title)
            ReadingView(reading: reading) { Text($0).foregroundStyle(isWarning ? Palette.warning : Palette.ink) }
        }
        .font(.system(size: 12, weight: .medium))
        .fixedSize()
    }
}

/// Square with the top of the screen, with small curves into it, and round below.
private struct NotchShape: Shape {
    var radius: CGFloat
    private let flare: CGFloat = 8

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in box: CGRect) -> Path {
        let left = box.minX + flare, right = box.maxX - flare
        var path = Path()
        path.move(to: box.origin)
        path.addQuadCurve(to: CGPoint(x: left, y: box.minY + flare), control: CGPoint(x: left, y: box.minY))
        path.addLine(to: CGPoint(x: left, y: box.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: left + radius, y: box.maxY), control: CGPoint(x: left, y: box.maxY))
        path.addLine(to: CGPoint(x: right - radius, y: box.maxY))
        path.addQuadCurve(to: CGPoint(x: right, y: box.maxY - radius), control: CGPoint(x: right, y: box.maxY))
        path.addLine(to: CGPoint(x: right, y: box.minY + flare))
        path.addQuadCurve(to: CGPoint(x: box.maxX, y: box.minY), control: CGPoint(x: right, y: box.minY))
        path.closeSubpath()
        return path
    }
}
