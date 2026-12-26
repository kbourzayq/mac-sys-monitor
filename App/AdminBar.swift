import AppKit
import MonitorCore
import SwiftUI

/// "Unlock…" or "Lock", at the top right of the Processes and details windows.
struct AdminBar: View {
    static func accessory() -> NSTitlebarAccessoryViewController {
        let accessory = NSTitlebarAccessoryViewController(), view = NSHostingView(rootView: AdminBar())
        // Wide enough for the longest text, as macOS doesn't follow its changes.
        view.setFrameSize(NSSize(width: 250, height: 28))
        accessory.view = view
        accessory.layoutAttribute = .right
        return accessory
    }

    var body: some View {
        HStack(spacing: 10) {
            switch Admin.shared.state {
            case .unlocked:
                Label("Admin mode is on", systemImage: "lock.open.fill").fontWeight(.semibold).foregroundStyle(Palette.warning)
                Button("Lock") { Admin.shared.lock() }
            case .unlocking: Text("Waiting for the password…").foregroundStyle(Palette.dim)
            case .locked, .ended, .failed: UnlockButton(hasIcon: true)
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .padding(.trailing, 10)
        .frame(width: 250, height: 28, alignment: .trailing)
    }
}

/// macOS asks for the password. This app never sees it.
struct UnlockButton: View {
    var hasIcon = false

    var body: some View {
        Button { Task { await Admin.shared.unlock() } } label: {
            if hasIcon { Label("Unlock…", systemImage: "lock.fill") } else { Text("Unlock…") }
        }
        .disabled(Admin.shared.state == .unlocking)
        .help("Shows and stops system processes, with an administrator’s password")
    }
}
