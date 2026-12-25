import Foundation
import Testing
@testable import MonitorCore

@Suite struct PowerMeterTests {
    private let start = ContinuousClock.now

    @Test func needsASettledWindow() {
        var meter = PowerMeter()
        #expect(meter.update(joules: 100, at: start).value == nil)
        #expect(meter.update(joules: 900, at: start + .seconds(2)).value == nil, "may hold old energy")
        #expect(meter.update(joules: 910, at: start + .seconds(4)) == .value(5))
        #expect(meter.update(joules: 910, at: start + .seconds(6)) == .value(5), "between two steps")
        #expect(meter.update(joules: 930, at: start + .seconds(8)) == .value(5), "divided by the time since the last step")
    }

    @Test func aStoppedCounterIsNotZeroWatts() {
        var meter = PowerMeter()
        for (joules, time) in [(1.0, 0), (2, 2), (3, 4)] { _ = meter.update(joules: joules, at: start + .seconds(time)) }
        #expect(meter.update(joules: 3, at: start + .seconds(15)).value == nil)
        #expect(meter.update(joules: 1, at: start + .seconds(17)).value == nil, "reset")
        #expect(meter.update(joules: 9, at: start + .seconds(60)).value == nil, "a long pause")
    }
}

@Suite struct AppUsageTests {
    private func process(_ pid: Int32, started: UInt64 = 1, cpu: Double, joules: Double = 0, memory: UInt64 = 10) -> ProcessCounters {
        ProcessCounters(pid: pid, started: started, cpuSeconds: cpu, joules: joules, memory: memory)
    }

    @Test func addsHelpersToTheirApp() throws {
        let apps = try #require(Calculator.appUsage(
            from: [process(1, cpu: 10, joules: 4), process(2, cpu: 5), process(3, cpu: 100)],
            to: [process(1, cpu: 11, joules: 8), process(2, cpu: 8), process(3, started: 9, cpu: 1)],
            seconds: 2) { $0 == 2 ? (1, "App") : ($0, $0 == 1 ? "App" : "Other") })
        #expect(Calculator.top(apps, by: \.cpu) == [AppUsage(pid: 1, name: "App", cpu: 2, memory: 20, watts: 2),
                                                    AppUsage(pid: 3, name: "Other", cpu: 0.5, memory: 10, watts: 0)],
                "pid 3 was reused by a new process")
        #expect(Calculator.top(apps, by: \.memory, count: 1).map(\.pid) == [1])
    }

    @Test func rejectsWindowsThatCannotBeCompared() {
        #expect(Calculator.appUsage(from: [], to: [process(1, cpu: 1)], seconds: 0.1) { ($0, "") } == nil)
        #expect(Calculator.appUsage(from: [], to: [process(1, cpu: 1)], seconds: 60) { ($0, "") } == nil)
    }
}

@Test func averagesOnlyTheRightSensors() {
    func readings(_ sensors: [TemperatureSensor]) -> SensorReadings {
        SensorReadings(temperatures: .value(sensors), fans: .value([]), gpuPower: .unavailable(""), chipPower: .unavailable(""), macPower: .unavailable(""))
    }
    let some = readings([.init(code: "Tp01", celsius: 60), .init(code: "Te01", celsius: 40), .init(code: "TB0T", celsius: 30)])
    #expect(some.chip == .value(50))
    #expect(some.gpu.value == nil, "no GPU sensor is not 0°")
    #expect(!Calculator.isPlausible(celsius: 0) && !Calculator.isPlausible(celsius: 8.4) && Calculator.isPlausible(celsius: 43))
    #expect(!Calculator.isPlausible(watts: 0) && !Calculator.isPlausible(watts: -1) && Calculator.isPlausible(watts: 0.4))
}

@Test func formatsAppUse() {
    #expect(Format.appPercent(0) == "0%" && Format.appPercent(0.001) == "<1%" && Format.appPercent(1.5) == "150%")
    #expect(Format.watts(0.004) == "<\(Format.decimal(0.01, places: 2)) W")
    #expect(Format.watts(12.34) == "\(Format.decimal(12.3, places: 1)) W")
}

@Test func readsSensorsAndAppsOfThisMac() async throws {
    // Passes on a Mac without them too: then every reading must give a reason.
    let sensors = await SensorReader().read()
    if let chip = sensors.chip.value { #expect(Calculator.isPlausible(celsius: chip)) } else { #expect(sensors.chip.reason?.isEmpty == false) }
    for power in [sensors.chipPower, sensors.macPower] { #expect(power.value.map { $0 > 0 } ?? (power.reason?.isEmpty == false)) }
    let menuBar = await SensorReader().read(temperatures: .chip)
    #expect(menuBar.macPower.value == nil, "only read for the Sensors page")
    if let fans = sensors.fans.value { #expect(fans.allSatisfy { $0.rpm <= $0.maximum * 1.2 }) }
    let reader = AppUsageReader()
    _ = await reader.read()
    try await Task.sleep(for: .milliseconds(500))
    let apps = try #require(await reader.read().value)
    #expect(apps.contains { $0.memory > 0 })
}
