/// The alerts that can be sent as notifications. All are off until turned on in Settings.
public enum Notice: String, Codable, CaseIterable, Sendable {
    case temperature, overheating, memory, cpu, disk
}

/// Says when an alert is due: once, then not again before the problem has been gone for a minute.
struct NoticeTimer {
    private static let recovery: Duration = .seconds(60)
    private var last, problemSince, calmSince: ContinuousClock.Instant?
    private var wasSent = false

    /// Nil means no reading. It proves nothing either way, so the time starts again.
    mutating func isDue(_ isProblem: Bool?, after wait: Duration, at time: ContinuousClock.Instant) -> Bool {
        // The same goes for a pause, such as sleep.
        if let last, time - last > .seconds(30) { (problemSince, calmSince) = (nil, nil) }
        last = time
        problemSince = isProblem == true ? problemSince ?? time : nil
        calmSince = isProblem == false ? calmSince ?? time : nil
        if let calmSince, time - calmSince >= Self.recovery { wasSent = false }
        guard !wasSent, let problemSince, time - problemSince >= wait else { return false }
        wasSent = true
        return true
    }
}

/// An alert to send now, with what was measured.
public struct DueNotice: Sendable {
    public let notice: Notice
    /// Only for the temperature alert.
    public let chip: Double?
    /// Nil when it couldn't be measured, or when no app stands out.
    public let busiestApp: AppUsage?
    /// Only for the disk alert.
    public var freeDisk: UInt64?

    public func text(_ preferences: Preferences, appName: String?) -> (title: String, body: String) {
        func degrees(_ celsius: Double) -> String { Format.degreesWithUnit(celsius, inFahrenheit: preferences.usesFahrenheit) }
        let minutes = preferences.busyMinutes
        let (title, body) = switch notice {
        case .temperature: ("The chip is at \(chip.map(degrees) ?? "—")", "It has been above \(degrees(Double(preferences.temperatureLimit))) for a minute.")
        case .overheating: ("Your Mac is too hot", "macOS is slowing it down to cool it.")
        case .memory: ("Memory is running low", "Closing apps you don't need can help.")
        case .cpu: ("The CPU has been busy for \(minutes == 1 ? "a minute" : "\(minutes) minutes")", "It has stayed above 90%.")
        case .disk: ("Your disk is almost full", "\(freeDisk.map { Format.diskSize($0) } ?? "—") left. The Disk page shows what fills it.")
        }
        return (title, appName.map { "\(body) Busiest app: \($0)." } ?? body)
    }
}

extension Calculator {
    /// An app that uses less than half a core isn't the cause, so it isn't blamed.
    static func busiest(_ apps: [AppUsage]) -> AppUsage? {
        top(apps, by: \.cpu, count: 1).first { $0.cpu >= 0.5 }
    }
}
