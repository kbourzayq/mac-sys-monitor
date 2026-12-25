import Testing
@testable import MonitorCore

@Suite struct AlertTests {
    private let start = ContinuousClock.now

    private func snapshot(thermal: Reading<ThermalState> = .value(.nominal), pressure: Reading<MemoryPressure> = .value(.normal)) -> SystemSnapshot {
        SystemSnapshot(cpu: .unavailable(""), load: .unavailable(""), memory: .unavailable(""), swapUsed: .unavailable(""),
                       pressure: pressure, thermal: thermal, uptime: .unavailable(""), network: .unavailable(""))
    }

    private func history(_ seconds: [Int], cpu: (Int) -> Double?) -> [HistoryPoint] {
        seconds.map { HistoryPoint(time: start + .seconds($0), cpu: cpu($0), network: nil) }
    }

    @Test func followsWhatMacOSCallsAProblem() {
        #expect(SystemAlert.active(in: snapshot(), history: []) == [])
        #expect(SystemAlert.active(in: snapshot(thermal: .value(.fair)), history: []) == [])
        #expect(SystemAlert.active(in: snapshot(thermal: .value(.critical), pressure: .value(.warning)), history: []) == [.hot, .memory])
        #expect(SystemAlert.active(in: snapshot(thermal: .unavailable("x"), pressure: .unavailable("x")), history: []) == [])
    }

    @Test func cpuMustStayBusyForAMinute() {
        let minute = Array(stride(from: 0, through: 60, by: 2))
        func alerts(_ history: [HistoryPoint]) -> [SystemAlert] { SystemAlert.active(in: snapshot(), history: history) }
        #expect(alerts(history(minute) { _ in 0.95 }) == [.cpuBusy])
        #expect(alerts(history(minute) { $0 == 30 ? 0.5 : 0.95 }) == [], "it calmed down")
        #expect(alerts(history(minute) { $0 == 30 ? nil : 0.95 }) == [], "a reading is missing")
        #expect(alerts(history(Array(minute.prefix(20))) { _ in 0.95 }) == [], "too short")
        #expect(alerts(history([0, 2, 4, 56, 58, 60]) { _ in 0.95 }) == [], "a pause, such as sleep")
    }
}
