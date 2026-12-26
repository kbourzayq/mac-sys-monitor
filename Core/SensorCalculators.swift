extension Calculator {
    /// Sensors that are asleep or missing report values far outside what a running Mac can have.
    public static func isPlausible(celsius: Double) -> Bool { (20...110).contains(celsius) }

    /// A running Mac always uses some power, so 0 means the sensor isn't working.
    public static func isPlausible(watts: Double) -> Bool { watts > 0 && watts < 1000 }

    /// Use per app, helpers included. Nil when the window is too short or long to compare.
    public static func appUsage(from old: [ProcessCounters], to new: [ProcessCounters], seconds: Double, longest: Double = 15,
                                owner: (Int32) -> (pid: Int32, name: String)) -> [AppUsage]? {
        guard (0.4...longest).contains(seconds) else { return nil }
        let before = Dictionary(old.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var apps: [Int32: AppUsage] = [:]
        for now in new {
            // A process we haven't seen started since the last reading, so it counts in full.
            let then = before[now.pid].flatMap { $0.started == now.started ? $0 : nil }
            let app = owner(now.pid)
            var usage = apps[app.pid] ?? AppUsage(pid: app.pid, name: app.name, cpu: 0, memory: 0, watts: 0)
            usage.cpu += max(0, now.cpuSeconds - (then?.cpuSeconds ?? 0)) / seconds
            usage.watts += max(0, now.joules - (then?.joules ?? 0)) / seconds
            usage.memory += now.memory
            apps[app.pid] = usage
        }
        return Array(apps.values)
    }

    public static func top<Value: Comparable>(_ apps: [AppUsage], by value: KeyPath<AppUsage, Value>, count: Int = 5) -> [AppUsage] {
        Array(apps.sorted {
            $0[keyPath: value] == $1[keyPath: value] ? $0.pid < $1.pid : $0[keyPath: value] > $1[keyPath: value]
        }.prefix(count))
    }
}

/// Turns an energy counter that moves in steps into watts.
struct PowerMeter {
    /// Seconds. A longer pause starts fresh.
    private let longestWindow: Double
    private var last: (joules: Double, time: ContinuousClock.Instant)?
    private var watts: Double?
    private var isSettled = false

    init(longestWindow: Double = 15) { self.longestWindow = longestWindow }

    mutating func update(joules: Double, at now: ContinuousClock.Instant) -> Reading<Double> {
        let measuring = Reading<Double>.unavailable("Measuring GPU power")
        guard let last, joules >= last.joules else {
            self = PowerMeter(longestWindow: longestWindow)
            last = (joules, now)
            return measuring
        }
        let seconds = (now - last.time) / .seconds(1)
        if joules == last.joules {
            // A counter that stopped is not 0 W.
            if seconds > 10 { return .unavailable("macOS stopped updating the GPU energy counter") }
            return watts.map { .value($0) } ?? measuring
        }
        // The counter steps about once a second, so a shorter window would catch one step or two by chance.
        guard seconds >= 1.5 else { return watts.map { .value($0) } ?? measuring }
        self.last = (joules, now)
        // The first change can include energy from long before.
        guard isSettled, seconds <= longestWindow else {
            (watts, isSettled) = (nil, true)
            return measuring
        }
        watts = (joules - last.joules) / seconds
        return .value(watts!)
    }
}
