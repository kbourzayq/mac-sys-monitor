import Foundation
import Testing
@testable import MonitorCore

@Suite struct BatteryTests {
    private func battery(_ changes: [String: Any]) throws -> Battery {
        let values: [String: Any] = ["CurrentCapacity": 64, "MaxCapacity": 100, "ExternalConnected": 1, "IsCharging": 1, "FullyCharged": 0, "TimeRemaining": 48,
                                     "Voltage": 12_500, "Amperage": 3_280, "AdapterDetails": ["Watts": 100], "CycleCount": 39, "DesignCycleCount9C": 1000,
                                     "BatteryData": ["AppleRawMaxCapacity": 6262]]
        return try Battery(values.merging(changes) { $1 })
    }

    @Test func readsAChargingBattery() throws {
        let battery = try battery([:])
        #expect(battery.charge == 0.64 && battery.state == .charging && battery.minutes == 48)
        #expect(battery.chargingWatts == 41 && battery.chargerWatts == 100)
        #expect(battery.capacity == 6262 && battery.cycles == 39 && battery.ratedCycles == 1000)
    }

    @Test func tellsTheFourStatesApart() throws {
        // On battery the current is negative, and macOS may give it as a huge positive number.
        let away = try battery(["ExternalConnected": 0, "IsCharging": 0, "Amperage": NSNumber(value: UInt64(bitPattern: -800)), "TimeRemaining": 310])
        #expect(away.state == .discharging && away.minutes == 310 && away.chargingWatts == nil && away.chargerWatts == nil)
        let full = try battery(["IsCharging": 0, "FullyCharged": 1, "TimeRemaining": 65_535])
        #expect(full.state == .full && full.minutes == nil)
        let held = try battery(["IsCharging": 0])
        #expect(held.state == .held && held.minutes == nil)
    }

    @Test func neverInventsWhatIsMissing() throws {
        #expect(try battery(["TimeRemaining": 65_535]).minutes == nil, "still being worked out")
        #expect(try battery(["Amperage": 0]).chargingWatts == nil)
        #expect(try battery(["AdapterDetails": [String: Any](), "DesignCycleCount9C": 0]).ratedCycles == nil)
        #expect(throws: ReadError.self) { try Battery([:]) }
    }

    private func health(_ entries: String) throws -> BatteryHealth {
        try BatteryHealth(systemProfiler: """
            <?xml version="1.0"?><plist version="1.0"><array><dict><key>_items</key><array><dict><key>other</key><string>x</string></dict>
            <dict><key>sppower_battery_health_info</key><dict>\(entries)</dict></dict></array></dict></array></plist>
            """)
    }

    @Test func readsHealthAsMacOSJudgesIt() throws {
        let condition = "<key>sppower_battery_health</key><string>"
        let good = try health("\(condition)Good</string><key>sppower_battery_health_maximum_capacity</key><string>97 %</string>")
        #expect(good.isNormal && good.capacity == .value(0.97))
        let worn = try health("\(condition)Poor</string>")
        #expect(!worn.isNormal && worn.capacity.value == nil)
        #expect(throws: ReadError.self) { try health("") }
        #expect(throws: ReadError.self) { try BatteryHealth(systemProfiler: "not a list") }
    }

    @Test func averagesEnergyOverTheLastHour() throws {
        func app(_ name: String, _ watts: Double) -> (path: String, usage: AppUsage) { ("/\(name).app/x", AppUsage(pid: 1, name: name, cpu: 0, memory: 0, watts: watts)) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var history = AppHistory()
        #expect(history.energy(until: start) == nil)
        history.add([app("Old", 9)], cpu: nil, macWatts: 50, cores: 10, at: start - 4000)
        history.add([app("A", 2), app("B", 1)], cpu: nil, macWatts: 8, cores: 10, at: start)
        history.add([app("A", 1)], cpu: nil, macWatts: 10, cores: 10, at: start + 30)
        let use = try #require(history.energy(until: start + 45))
        #expect(use.rows.map(\.app.name) == ["A", "B"] && use.rows.map(\.watts) == [1.5, 0.5], "B used nothing in the second note")
        #expect(use.others == .value(7) && use.minutes == 1)
        history.add([], cpu: nil, cores: 10, at: start + 5000)
        #expect(history.energy(until: start + 5000)?.others.value == nil)
    }

    @Test func formatsMinutes() {
        #expect([48, 60, 310].map(Format.duration) == ["48 min", "1 h", "5 h 10 min"])
    }
}
