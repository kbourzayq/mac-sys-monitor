import Foundation
import IOKit

public struct Battery: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case discharging, charging, full
        /// Plugged in, but macOS holds the charge where it is.
        case held
    }

    /// From 0 to 1.
    public let charge: Double
    public let state: State
    /// Until empty or full. Nil while macOS is still working it out.
    public let minutes: Int?
    /// Going into the battery. Nil unless it charges.
    public let chargingWatts: Double?
    /// The most the charger can give. Nil when unplugged or unknown.
    public let chargerWatts: Int?
    /// When full, in mAh.
    public let capacity: Int?
    public let cycles, ratedCycles: Int?

    init(_ values: [String: Any]) throws(ReadError) {
        // Some versions of macOS keep a few of these one level deeper.
        let deeper = values["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Int? { (values[key] as? NSNumber ?? deeper[key] as? NSNumber).map { Int($0.int64Value) } }
        func isOn(_ key: String) -> Bool { number(key) == 1 }
        guard let current = number("CurrentCapacity"), let maximum = number("MaxCapacity"), maximum > 0 else {
            throw ReadError("macOS did not return the battery's charge")
        }
        charge = min(1, max(0, Double(current) / Double(maximum)))
        let state: State = !isOn("ExternalConnected") ? .discharging : isOn("IsCharging") ? .charging : isOn("FullyCharged") ? .full : .held
        self.state = state
        minutes = number("TimeRemaining").flatMap { state != .full && state != .held && $0 > 0 && $0 < 65_535 ? $0 : nil }
        if state == .charging, let volts = number("Voltage"), let current = number("Amperage"), current > 0 {
            chargingWatts = Double(volts) * Double(current) / 1e6
        } else {
            chargingWatts = nil
        }
        let adapter = values["AdapterDetails"] as? [String: Any]
        chargerWatts = state == .discharging ? nil : (adapter?["Watts"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        capacity = number("AppleRawMaxCapacity")
        cycles = number("CycleCount")
        ratedCycles = number("DesignCycleCount9C").flatMap { $0 > 0 ? $0 : nil }
    }
}

/// As macOS judges it, so it matches System Settings.
public struct BatteryHealth: Sendable, Equatable {
    public let isNormal: Bool
    /// Of a new battery, from 0 to 1.
    public let capacity: Reading<Double>

    init(systemProfiler output: String) throws(ReadError) {
        guard let list = try? PropertyListSerialization.propertyList(from: Data(output.utf8), format: nil) as? [[String: Any]],
              let items = list.first?["_items"] as? [[String: Any]],
              let health = items.lazy.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first,
              let condition = health["sppower_battery_health"] as? String else { throw ReadError("macOS did not return the battery's condition") }
        isNormal = condition == "Good"
        let percent = (health["sppower_battery_health_maximum_capacity"] as? String).flatMap { Double($0.filter(\.isNumber)) }
        capacity = percent.map { .value($0 / 100) } ?? .unavailable("macOS did not return the maximum capacity")
    }
}

/// Reads only. The battery updates its values about once a minute.
public actor BatteryReader {
    public init() {}

    public static var hasBattery: Bool { (values()["BatteryInstalled"] as? NSNumber)?.boolValue ?? false }

    public func read() -> Reading<Battery> { Reading { () throws(ReadError) in try Battery(Self.values()) } }

    /// Runs a macOS tool, about 50 ms, because no public function gives the condition.
    public func health() -> Reading<BatteryHealth> {
        switch AppTrafficReader.run(["/usr/sbin/system_profiler", "-xml", "SPPowerDataType"], timeout: 10) {
        case .value(let output): Reading { () throws(ReadError) in try BatteryHealth(systemProfiler: output) }
        case .unavailable(let reason): .unavailable(reason)
        }
    }

    private static func values() -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var values: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &values, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return [:] }
        return values?.takeRetainedValue() as? [String: Any] ?? [:]
    }
}
