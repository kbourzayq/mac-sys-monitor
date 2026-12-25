import Testing
@testable import MonitorCore

private func ticks(_ user: UInt32, _ system: UInt32, _ idle: UInt32, _ nice: UInt32 = 0) -> CoreTicks {
    CoreTicks(user: user, system: system, idle: idle, nice: nice)
}

@Suite struct CPUTests {
    @Test func countsUserSystemAndNiceAsBusy() throws {
        let usage = try #require(Calculator.cpu(from: [ticks(0, 0, 0), ticks(0, 0, 0)],
                                                to: [ticks(20, 10, 60, 10), ticks(0, 0, 100)]))
        #expect(usage.cores == [0.4, 0])
        #expect(usage.total == 0.2)
    }

    @Test func survivesCounterWrap() throws {
        let usage = try #require(Calculator.cpu(from: [ticks(.max - 9, 0, 0)], to: [ticks(40, 0, 50)]))
        #expect(usage.total == 0.5)
    }

    @Test func rejectsUnusableSamples() {
        #expect(Calculator.cpu(from: [], to: []) == nil)
        #expect(Calculator.cpu(from: [ticks(0, 0, 0)], to: [ticks(1, 0, 99), ticks(1, 0, 99)]) == nil)
        #expect(Calculator.cpu(from: [ticks(0, 0, 0)], to: [ticks(1, 0, 2)]) == nil, "too close together")
        #expect(Calculator.cpu(from: [ticks(0, 0, 100)], to: [ticks(50, 0, 90)]) == nil, "counter went backwards")
    }
}

@Suite struct MemoryTests {
    @Test func splitsPages() throws {
        let pages = MemoryPages(internal: 50, purgeable: 10, external: 20, wired: 5, compressed: 15)
        let usage = try #require(Calculator.memory(pages: pages, pageSize: 2, total: 200))
        #expect(usage == MemoryUsage(total: 200, app: 80, wired: 10, compressed: 30, cached: 60))
        #expect(usage.used == 120)
    }

    @Test func rejectsImpossibleCounters() {
        let backwards = MemoryPages(internal: 1, purgeable: 2, external: 0, wired: 0, compressed: 0)
        #expect(Calculator.memory(pages: backwards, pageSize: 1, total: 10) == nil)
        let tooMuch = MemoryPages(internal: 11, purgeable: 0, external: 0, wired: 0, compressed: 0)
        #expect(Calculator.memory(pages: tooMuch, pageSize: 1, total: 10) == nil)
    }
}

@Test func groupsCoresByTypeAndKeepsUnknownOnesUnknown() {
    let groups = Calculator.groups(coreCount: 4, types: [0: "E", 1: "E", 2: "P"], names: ["E": "Efficiency", "P": "Super"])
    #expect(groups == [CoreGroup(name: "Efficiency", cores: [0, 1]), CoreGroup(name: "Super", cores: [2]),
                       CoreGroup(name: "Unknown type", cores: [3])])
}

private struct FailingReader: SystemReading {
    func cpuTicks() throws(ReadError) -> [CoreTicks] { throw ReadError("cpu") }
    func load() throws(ReadError) -> LoadAverage { throw ReadError("load") }
    func memory() throws(ReadError) -> MemoryUsage { throw ReadError("memory") }
    func swapUsed() throws(ReadError) -> UInt64 { throw ReadError("swap") }
    func pressure() throws(ReadError) -> MemoryPressure { throw ReadError("pressure") }
    func thermal() throws(ReadError) -> ThermalState { throw ReadError("thermal") }
    func uptime() throws(ReadError) -> Double { throw ReadError("uptime") }
}

@Suite struct SamplerTests {
    @Test func failedReadingsStayUnavailableWithTheirReason() async {
        let snapshot = await Sampler(reader: FailingReader(), networkReader: OfflineReader()).sample()
        #expect(snapshot.cpu == .unavailable("cpu"))
        #expect(snapshot.load == .unavailable("load"))
        #expect(snapshot.memory == .unavailable("memory"))
        #expect(snapshot.swapUsed == .unavailable("swap"))
        #expect(snapshot.pressure == .unavailable("pressure"))
        #expect(snapshot.thermal == .unavailable("thermal"))
        #expect(snapshot.uptime == .unavailable("uptime"))
        #expect(snapshot.network == .unavailable("offline"))
    }

    @Test func missingSystemValueThrows() {
        #expect(throws: ReadError.self) { try SystemReader.sysctl("no.such.value", as: Int32(0), what: "it") }
        #expect(throws: ReadError.self) { try SystemReader.sysctl("hw.memsize", as: Int32(0), what: "it") }
    }

    @Test func readsThisMac() async throws {
        let sampler = Sampler()
        #expect(await sampler.sample().cpu.value == nil, "the first sample has nothing to compare with")
        try await Task.sleep(for: .milliseconds(500))
        let snapshot = await sampler.sample()
        let cpu = try #require(snapshot.cpu.value)
        #expect((0...1).contains(cpu.total))
        let machine = Machine()
        #expect(machine.coreGroups.flatMap(\.cores) == Array(cpu.cores.indices))
        #expect(machine.chip.value?.hasPrefix("Apple") == true)
        #expect(snapshot.load.value != nil)
        #expect(snapshot.memory.value != nil)
        #expect(snapshot.swapUsed.value != nil)
        #expect(snapshot.pressure.value != nil)
        #expect(snapshot.thermal.value != nil)
        #expect(snapshot.uptime.value != nil)
    }
}

@MainActor @Test func historyKeepsOneMinuteAndRecordsFailuresAsGaps() async {
    let store = Store()
    let failed = await Sampler(reader: FailingReader(), networkReader: OfflineReader()).sample()
    let start = ContinuousClock.now
    for seconds in stride(from: 0, through: 80, by: 2) { store.record(failed, at: start + .seconds(seconds)) }
    #expect(store.history.count == 31)
    #expect(store.history.first?.time == start + .seconds(20))
    #expect(store.history.allSatisfy { $0.cpu == nil && $0.network == nil })
}

@MainActor @Test func graphBreaksAtFailuresAndPauses() {
    let start = ContinuousClock.now
    func point(_ seconds: Int, _ cpu: Double?) -> HistoryPoint { HistoryPoint(time: start + .seconds(seconds), cpu: cpu, network: nil) }
    let segments = Store.segments([point(0, 0.1), point(2, 0.2), point(4, nil), point(6, 0.3), point(30, 0.4), point(32, 0.5)], \.cpu)
    #expect(segments.map { $0.map(\.value) } == [[0.1, 0.2], [0.3], [0.4, 0.5]])
}

@Test func formatsNumbers() {
    #expect(Format.percent(0.324) == "32%")
    #expect(Format.gigabytes(0) == "0 GB")
    #expect(Format.gigabytes(500) == "<1 MB")
    #expect(Format.gigabytes(20 * 1_048_576) == "20 MB")
    #expect(Format.gigabytes(13_314_398_618) == "\(Format.decimal(12.4, places: 1)) GB")
    #expect(Format.uptime(2 * 86400 + 23 * 3600 + 3599) == "2 days, 23 hours")
}
