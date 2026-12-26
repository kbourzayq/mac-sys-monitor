import Foundation
import IOKit

/// Reads temperatures and fans from AppleSMC, and GPU energy from IOReport. Both are undocumented, and only read here.
public actor SensorReader {
    private var connection: io_connect_t = 0
    private var temperatureKeys: [UInt32] = []
    private var energy: EnergyCounter?
    private var meter = PowerMeter()
    private var minuteMeter = PowerMeter(longestWindow: 90)

    public enum Temperatures: Sendable { case all, chipAndGPU, chip, none }

    public init() {}

    /// Skips what isn't asked for: reading every sensor costs about ten times as much as the chip's.
    public func read(temperatures: Temperatures = .all, fans wantsFans: Bool = true, power wantsPower: Bool = true) -> SensorReadings {
        read(temperatures, fans: wantsFans, power: wantsPower ? gpuPower(&meter) : .unavailable(Self.skipped))
    }

    /// For the charts, once a minute. GPU power is the average since the last one.
    public func readMinute() -> SensorReadings {
        read(.chipAndGPU, fans: true, power: gpuPower(&minuteMeter))
    }

    /// The whole Mac, in watts.
    public func macPower() -> Reading<Double> {
        if let reason = Reading({ () throws(ReadError) in try open() }).reason { return .unavailable(reason) }
        return total("PSTR", of: "whole-Mac")
    }

    private func total(_ key: String, of what: String) -> Reading<Double> {
        float(Self.code(key)).flatMap { Calculator.isPlausible(watts: $0) ? .value($0) : nil } ?? .unavailable("This Mac has no \(what) power sensor we can read")
    }

    private static let skipped = "Not measured"

    private func read(_ temperatures: Temperatures, fans wantsFans: Bool, power gpuPower: Reading<Double>) -> SensorReadings {
        let opened = Reading { () throws(ReadError) in try open() }
        if let reason = opened.reason {
            return SensorReadings(temperatures: .unavailable(reason), fans: .unavailable(reason), gpuPower: gpuPower,
                                  chipPower: .unavailable(reason), macPower: .unavailable(reason))
        }
        let keys: [UInt32] = switch temperatures {
        case .all: temperatureKeys
        case .chip: keys(SensorReadings.chipPrefixes)
        case .chipAndGPU: keys(SensorReadings.chipPrefixes + SensorReadings.gpuPrefixes)
        case .none: []
        }
        // Only the Sensors page shows these, and only it asks for everything.
        func power(_ key: String, of what: String) -> Reading<Double> { temperatures == .all ? total(key, of: what) : .unavailable(Self.skipped) }
        let sensors = keys.compactMap { key in
            float(key).flatMap { Calculator.isPlausible(celsius: $0) ? TemperatureSensor(code: Self.name(key), celsius: $0) : nil }
        }
        return SensorReadings(temperatures: sensors.isEmpty ? .unavailable("The temperature sensors did not answer") : .value(sensors),
                              fans: wantsFans ? fans() : .unavailable(Self.skipped), gpuPower: gpuPower,
                              chipPower: power("PHPC", of: "chip"), macPower: power("PSTR", of: "whole-Mac"))
    }

    private func keys(_ prefixes: [String]) -> [UInt32] {
        temperatureKeys.filter { prefixes.contains(String(Self.name($0).prefix(2))) }
    }

    private func fans() -> Reading<[Fan]> {
        guard let count = bytes(Self.code("FNum"), size: 1)?.first else { return .unavailable("macOS did not return the number of fans") }
        var fans: [Fan] = []
        for index in 0..<count {
            guard let rpm = float(Self.code("F\(index)Ac")), let maximum = float(Self.code("F\(index)Mx")), rpm >= 0, maximum > 0 else {
                return .unavailable("macOS did not return the fan speed")
            }
            fans.append(Fan(rpm: rpm, maximum: maximum))
        }
        return .value(fans)
    }

    private func gpuPower(_ meter: inout PowerMeter) -> Reading<Double> {
        if energy == nil { energy = EnergyCounter() }
        guard let joules = energy?.joules() else { return .unavailable("macOS did not return GPU energy") }
        return meter.update(joules: joules, at: .now)
    }

    // MARK: AppleSMC

    private func open() throws(ReadError) {
        if connection == 0 {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
            guard service != 0 else { throw ReadError("This Mac has no sensor service") }
            defer { IOObjectRelease(service) }
            guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else {
                connection = 0
                throw ReadError("macOS did not open the sensor service")
            }
        }
        guard temperatureKeys.isEmpty else { return }
        // The list never changes, so it's read once: thousands of keys take about 30 ms.
        guard let count = bytes(Self.code("#KEY"), size: 4)?.reduce(UInt32(0), { $0 << 8 | UInt32($1) }) else {
            throw ReadError("macOS did not list its sensors")
        }
        temperatureKeys = (0..<count).compactMap { index in
            guard let key = call(command: 8, index: index).map({ Self.uint32($0, at: 0) }), key >> 24 == UInt32(UInt8(ascii: "T")),
                  let info = call(command: 9, key: key), Self.uint32(info, at: 32) == Self.code("flt ") else { return nil }
            return key
        }.sorted()
        if temperatureKeys.isEmpty { throw ReadError("This Mac has no temperature sensors we can read") }
    }

    private func float(_ key: UInt32) -> Double? {
        guard let bytes = bytes(key, size: 4) else { return nil }
        let value = Double(Float(bitPattern: Self.uint32(bytes, at: 0)))
        return value.isFinite ? value : nil
    }

    private func bytes(_ key: UInt32, size: UInt32) -> [UInt8]? {
        call(command: 5, key: key, size: size).map { Array($0[48..<48 + Int(size)]) }
    }

    /// Commands: 5 reads a value, 8 gives the key at an index, 9 describes a key. None of them write.
    private func call(command: UInt8, key: UInt32 = 0, size: UInt32 = 0, index: UInt32 = 0) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: 80), output = input
        var length = output.count
        input.withUnsafeMutableBytes {
            $0.storeBytes(of: key, toByteOffset: 0, as: UInt32.self)
            $0.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
            $0[42] = command
            $0.storeBytes(of: index, toByteOffset: 44, as: UInt32.self)
        }
        // Byte 40 is the sensor service's own result: the call can succeed while the read failed.
        guard IOConnectCallStructMethod(connection, 2, input, input.count, &output, &length) == KERN_SUCCESS,
              length == 80, output[40] == 0 else { return nil }
        return output
    }

    private static func uint32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }

    private static func code(_ name: String) -> UInt32 { name.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private static func name(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }
}

/// The GPU's energy counter in IOReport, which has no public header. It's loaded by name, so a missing one is only a missing reading.
private struct EnergyCounter {
    private typealias CopyChannels = @convention(c) (CFString, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias Subscribe = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> Unmanaged<CFTypeRef>?
    private typealias Sample = @convention(c) (CFTypeRef, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Text = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias Value = @convention(c) (CFDictionary, Int32) -> Int64

    private let subscription: CFTypeRef
    private let channels: CFMutableDictionary
    private let sample: Sample
    private let value: Value
    private let joulesPerUnit: Double

    init?() {
        // Not on disk: it lives in the system's shared cache.
        guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW),
              let copy = dlsym(library, "IOReportCopyChannelsInGroup"), let subscribe = dlsym(library, "IOReportCreateSubscription"),
              let sample = dlsym(library, "IOReportCreateSamples"), let value = dlsym(library, "IOReportSimpleGetIntegerValue"),
              let name = dlsym(library, "IOReportChannelGetChannelName"), let unit = dlsym(library, "IOReportChannelGetUnitLabel"),
              let wanted = unsafeBitCast(copy, to: CopyChannels.self)("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue()
        else { return nil }
        let nameOf = unsafeBitCast(name, to: Text.self), unitOf = unsafeBitCast(unit, to: Text.self)
        let all = (wanted as NSDictionary)["IOReportChannels"] as? [CFDictionary] ?? []
        guard let gpu = all.first(where: { nameOf($0)?.takeUnretainedValue() as String? == "GPU Energy" }) else { return nil }
        let units = ["nJ": 1e-9, "uJ": 1e-6, "µJ": 1e-6, "mJ": 1e-3, "J": 1]
        guard let label = unitOf(gpu)?.takeUnretainedValue() as String?,
              let joules = units[label.trimmingCharacters(in: .whitespaces)] else { return nil }
        // Asking for one channel instead of all of them keeps each reading cheap.
        (wanted as NSMutableDictionary)["IOReportChannels"] = [gpu]
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let subscription = unsafeBitCast(subscribe, to: Subscribe.self)(nil, wanted, &subscribed, 0, nil)?.takeRetainedValue(),
              let channels = subscribed?.takeRetainedValue() else { return nil }
        self.subscription = subscription
        self.channels = channels
        self.sample = unsafeBitCast(sample, to: Sample.self)
        self.value = unsafeBitCast(value, to: Value.self)
        joulesPerUnit = joules
    }

    func joules() -> Double? {
        guard let result = sample(subscription, channels, nil)?.takeRetainedValue(),
              let channel = ((result as NSDictionary)["IOReportChannels"] as? [CFDictionary])?.first else { return nil }
        return Double(value(channel, 0)) * joulesPerUnit
    }
}
