/// One plain answer to "Why is my Mac slow?".
public enum SlowAnswer: Sendable, Equatable {
    case hot(busiest: AppUsage?)
    case memory(biggest: AppUsage?)
    /// `share` is of the whole processor.
    case busy(AppUsage, share: Double, minutes: Int)
    case busyWithoutApp
    case disk(free: UInt64)
    /// `unread` is what couldn't be checked.
    case nothing(unread: [String])

    /// The most urgent cause wins: heat slows everything, then memory.
    static func find(in snapshot: SystemSnapshot, apps: Reading<[AppUsage]>, cores: Int, freeDisk: UInt64?, diskLimit: UInt64,
                     minutes: (AppUsage, Double) -> Int) -> SlowAnswer {
        let busiest = Calculator.busiest(apps.value ?? [])
        if snapshot.thermal.value == .serious || snapshot.thermal.value == .critical { return .hot(busiest: busiest) }
        if let pressure = snapshot.pressure.value, pressure != .normal {
            return .memory(biggest: Calculator.top(apps.value ?? [], by: \.memory, count: 1).first)
        }
        if let cpu = snapshot.cpu.value?.total, cpu >= 0.7 {
            guard let busiest, busiest.cpu / Double(cores) >= cpu / 3 else { return .busyWithoutApp }
            let share = busiest.cpu / Double(cores)
            return .busy(busiest, share: share, minutes: minutes(busiest, share / 2))
        }
        if let freeDisk, freeDisk < diskLimit { return .disk(free: freeDisk) }
        let checks = [("processor", snapshot.cpu.value == nil), ("memory", snapshot.pressure.value == nil),
                      ("heat", snapshot.thermal.value == nil), ("disk", freeDisk == nil)]
        return .nothing(unread: checks.filter(\.1).map(\.0))
    }

    public func text(name: (AppUsage) -> String) -> (title: String, body: String) {
        switch self {
        case .hot(let app):
            ("Your Mac is too hot", "macOS slows it down to cool it." + (app.map { " The busiest app is \(name($0))." } ?? ""))
        case .memory(let app):
            ("Memory is running low", (app.map { "\(name($0)) uses the most, \(Format.gigabytes($0.memory)). " } ?? "") + "Closing what you don't need can help.")
        case .busy(let app, let share, let minutes):
            ("\(name(app)) is keeping the processor busy",
             "It uses \(Format.percent(share)) of it\(minutes >= 2 ? ", and has been busy for \(minutes) minutes" : ""). Wait for it to finish, or quit it.")
        case .busyWithoutApp:
            ("The processor is busy", "No single app is behind it. It can be macOS itself, or many short tasks. This usually passes.")
        case .disk(let free):
            ("Your disk is almost full", "\(Format.diskSize(free)) left. The Disk page shows what fills it.")
        case .nothing(unread: []):
            ("Nothing is slowing your Mac down", "Processor, memory, heat and disk are fine. If one app feels slow, the cause is probably that app or your connection.")
        case .nothing(let unread):
            ("No cause found", "But this couldn't be checked: \(unread.joined(separator: ", ")).")
        }
    }
}
