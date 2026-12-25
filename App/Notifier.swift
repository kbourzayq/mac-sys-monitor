import AppKit
import MonitorCore
import UserNotifications

/// Shows alerts as macOS notifications. Costs nothing until an alert is turned on.
@MainActor @Observable
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// True when alerts can't be shown, because macOS or the user refused.
    private(set) var isBlocked = false
    @ObservationIgnored var onClick: (() -> Void)?

    // The app must have a delegate before a click on a notification can reach it.
    @ObservationIgnored private lazy var center: UNUserNotificationCenter = {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        return center
    }()

    /// Asks the first time; macOS remembers the answer.
    func requestPermission() async {
        do { isBlocked = try await !center.requestAuthorization(options: .alert) } catch { isBlocked = true }
    }

    func checkPermission() async {
        isBlocked = await center.notificationSettings().authorizationStatus == .denied
    }

    func send(_ due: DueNotice, _ preferences: Preferences) {
        let content = UNMutableNotificationContent()
        (content.title, content.body) = due.text(preferences, appName: due.busiestApp.map { AppLabel.name($0.pid, $0.name) })
        // One per kind of alert, so a new one replaces the old one.
        center.add(UNNotificationRequest(identifier: due.notice.rawValue, content: content, trigger: nil))
    }

    func openSystemSettings() {
        let page = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")"
        if let url = URL(string: page) { NSWorkspace.shared.open(url) }
    }

    /// Without this, macOS hides them while one of the app's windows is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { onClick?() }
    }
}
