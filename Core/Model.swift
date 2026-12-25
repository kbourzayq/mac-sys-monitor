/// A reading that is either real or missing for a stated reason. Never a stand-in value.
public enum Reading<Value: Sendable>: Sendable {
    case value(Value)
    case unavailable(String)

    public var value: Value? {
        if case .value(let value) = self { value } else { nil }
    }

    public var reason: String? {
        if case .unavailable(let reason) = self { reason } else { nil }
    }
}

extension Reading {
    init(_ read: () throws(ReadError) -> Value) {
        do throws(ReadError) { self = .value(try read()) } catch { self = .unavailable(error.reason) }
    }

    public func map<New: Sendable>(_ transform: (Value) -> New) -> Reading<New> {
        switch self {
        case .value(let value): .value(transform(value))
        case .unavailable(let reason): .unavailable(reason)
        }
    }
}

extension Reading: Equatable where Value: Equatable {}

public struct ReadError: Error {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
}

public struct CoreTicks: Sendable, Equatable {
    public var user, system, idle, nice: UInt32
    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        (self.user, self.system, self.idle, self.nice) = (user, system, idle, nice)
    }
}

/// Fractions from 0 to 1. `cores` is in logical CPU order.
public struct CPUUsage: Sendable, Equatable {
    public let total: Double
    public let cores: [Double]
}

public struct MemoryPages: Sendable {
    public var `internal`, purgeable, external, wired, compressed: UInt64
    public init(internal: UInt64, purgeable: UInt64, external: UInt64, wired: UInt64, compressed: UInt64) {
        self.internal = `internal`
        self.purgeable = purgeable
        self.external = external
        self.wired = wired
        self.compressed = compressed
    }
}

/// Bytes.
public struct MemoryUsage: Sendable, Equatable {
    public let total, app, wired, compressed, cached: UInt64
    public var used: UInt64 { app + wired + compressed }
    public var usedFraction: Double { Double(used) / Double(total) }
}

public enum MemoryPressure: Int32, Sendable {
    case normal = 1, warning = 2, critical = 4

    public var label: String {
        switch self {
        case .normal: "Normal"
        case .warning: "High"
        case .critical: "Critical"
        }
    }
}

public enum ThermalState: Sendable {
    case nominal, fair, serious, critical

    public var label: String {
        switch self {
        case .nominal: "Normal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        }
    }
}

public struct LoadAverage: Sendable, Equatable {
    public let one, five, fifteen: Double
    public init(one: Double, five: Double, fifteen: Double) {
        (self.one, self.five, self.fifteen) = (one, five, fifteen)
    }
}

public struct CoreGroup: Sendable, Equatable {
    public let name: String
    public let cores: [Int]
}

public struct SystemSnapshot: Sendable {
    public let cpu: Reading<CPUUsage>
    public let load: Reading<LoadAverage>
    public let memory: Reading<MemoryUsage>
    public let swapUsed: Reading<UInt64>
    public let pressure: Reading<MemoryPressure>
    public let thermal: Reading<ThermalState>
    public let uptime: Reading<Double>
    public let network: Reading<NetworkRate>
}
