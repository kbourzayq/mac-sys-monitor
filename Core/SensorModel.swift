/// One temperature sensor, by the undocumented code macOS uses for it.
public struct TemperatureSensor: Sendable, Equatable {
    public let code: String
    public let celsius: Double
}

public struct Fan: Sendable, Equatable {
    /// 0 is normal: the fan is off while the Mac is cool.
    public let rpm, maximum: Double
}

public struct Temperatures: Sendable, Equatable {
    public let chip, gpu: Double?
}

public struct SensorReadings: Sendable {
    public let temperatures: Reading<[TemperatureSensor]>
    /// Empty on a Mac without a fan.
    public let fans: Reading<[Fan]>
    /// Watts. The chip's includes the GPU.
    public let gpuPower, chipPower, macPower: Reading<Double>

    // shortcut: some older chips report fast cores only while busy, so "chip" may jump there; revisit when tested on one.
    static let chipPrefixes = ["Tp", "Te"], gpuPrefixes = ["Tg"]
    public var chip: Reading<Double> { average(Self.chipPrefixes, of: "the chip") }
    public var gpu: Reading<Double> { average(Self.gpuPrefixes, of: "the GPU") }

    /// The fastest, when there are two.
    public var fan: Reading<Fan> {
        switch fans {
        case .unavailable(let reason): .unavailable(reason)
        case .value(let fans): fans.max { $0.rpm < $1.rpm }.map { .value($0) } ?? .unavailable("This Mac has no fan")
        }
    }

    private func average(_ prefixes: [String], of what: String) -> Reading<Double> {
        switch temperatures {
        case .unavailable(let reason): return .unavailable(reason)
        case .value(let sensors):
            let values = sensors.filter { prefixes.contains(String($0.code.prefix(2))) }.map(\.celsius)
            return values.isEmpty ? .unavailable("No working sensor for \(what)") : .value(values.reduce(0, +) / Double(values.count))
        }
    }
}

/// What one process has used since it started.
public struct ProcessCounters: Sendable, Equatable {
    public let pid: Int32
    /// Tells a process from a later one that reuses its pid.
    public let started: UInt64
    public let cpuSeconds, joules: Double
    public let memory: UInt64
}

public struct AppUsage: Sendable, Equatable {
    public let pid: Int32
    public let name: String
    /// 1 is one full core, as in Activity Monitor.
    public var cpu: Double
    public var memory: UInt64
    public var watts: Double
}
