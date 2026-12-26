import Foundation
import Testing
@testable import MonitorCore

private let gigabyte: UInt64 = 1 << 30

@Suite struct ExplanationTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func app(_ name: String, cores: Double = 0, gigabytes: Double = 0) -> (path: String, usage: AppUsage) {
        ("/Applications/\(name).app/Contents/MacOS/x", AppUsage(pid: 1, name: name, cpu: cores, memory: UInt64(gigabytes * Double(gigabyte)), watts: 0))
    }

    @Test func namesAppsByTheirBundle() {
        func named(_ path: String) -> String { AppNote.App(path: path, share: 0, memory: 0, watts: 0).name }
        #expect(named("/Applications/Visual Studio Code.app/Contents/MacOS/Electron") == "Visual Studio Code")
        #expect(named("/Applications/Xcode.app/Contents/Applications/Simulator.app/Contents/MacOS/Simulator") == "Simulator")
        #expect(named("/usr/bin/tool") == "tool")
        #expect(AppNote.App(path: "/usr/bin/tool", share: 0, memory: 0, watts: 0).bundle == nil)
    }

    @Test func aClickBesideASpikeFindsIt() {
        var history = AppHistory()
        history.add([app("Calm", cores: 0.5)], cpu: 0.1, cores: 10, at: start)
        history.add([app("Xcode", cores: 6), app("Safari", cores: 1)], cpu: 0.8, cores: 10, at: start + 30)
        let found = history.processor(at: start + 5, .hour)
        #expect(found?.headline == "Xcode used most of the processor")
        #expect(found?.rows.map(\.value) == ["60%", "10%", "10%"])
        #expect(found?.rows.last?.app == nil, "what no app explains")
        #expect(history.processor(at: start - 40, .hour) == nil)
        #expect(history.processor(at: start - 40, .day)?.headline == "Xcode used most of the processor")
    }

    @Test func blamesNoAppWithoutReason() {
        var history = AppHistory()
        history.add([app("Safari", cores: 0.4)], cpu: 0.14, cores: 10, at: start)
        #expect(history.processor(at: start, .hour) == Explanation(headline: "The processor was not busy", detail: "The busiest app, Safari, used 4% of it."))
        history.add([app("Safari", cores: 0.4)], cpu: 0.9, cores: 10, at: start + 300)
        #expect(history.processor(at: start + 300, .hour)?.headline == "Mostly macOS and short tasks")
        history.add([], cpu: nil, cores: 10, at: start + 600)
        #expect(history.processor(at: start + 600, .hour)?.rows == [])
    }

    @Test func findsTheAppThatTookMemory() {
        var history = AppHistory()
        history.add([app("Safari", gigabytes: 9), app("Xcode", gigabytes: 2)], cpu: 0.1, cores: 10, at: start)
        #expect(history.memory(at: start)?.headline == "The biggest apps then", "nothing to compare with")
        history.add([app("Safari", gigabytes: 9), app("Xcode", gigabytes: 7)], cpu: 0.1, cores: 10, at: start + 600)
        let found = history.memory(at: start + 610)
        #expect(found?.headline == "Xcode took \(Format.gigabytes(5 * gigabyte)) more in 10 minutes")
        #expect(found?.rows.map(\.value) == [Format.gigabytes(9 * gigabyte), "\(Format.gigabytes(7 * gigabyte))  +\(Format.gigabytes(5 * gigabyte))"])
        history.add([app("Safari", gigabytes: 9), app("Xcode", gigabytes: 7), app("New", gigabytes: 3)], cpu: 0.1, cores: 10, at: start + 1200)
        #expect(history.memory(at: start + 1200)?.headline == "New grew to \(Format.gigabytes(3 * gigabyte)) in 10 minutes")
        #expect(history.memory(at: start + 1200)?.rows.count == 3)
        history.add([app("Safari", gigabytes: 9), app("Xcode", gigabytes: 7), app("New", gigabytes: 3)], cpu: 0.1, cores: 10, at: start + 1800)
        #expect(history.memory(at: start + 1800)?.headline == "No app grew much in 10 minutes")
        #expect(history.memory(at: start + 5000) == nil)
    }

    @Test func forgetsNotesAfterADay() {
        var history = AppHistory()
        for hour in 0..<30 { history.add([], cpu: 0.1, cores: 10, at: start + Double(hour) * 3600) }
        #expect(history.notes.count == 25)
        history.add([], cpu: 0.1, cores: 10, at: start + 10 * 3600)
        #expect(history.notes.last?.time == start + 10 * 3600 && history.notes.count == 6, "the clock was set back")
    }

    @Test func notesOnlyBusyOrBigApps() {
        func usage(_ pid: Int32, _ cpu: Double, _ megabytes: UInt64) -> AppUsage { AppUsage(pid: pid, name: "", cpu: cpu, memory: megabytes << 20, watts: 0) }
        let apps = [usage(1, 2, 900), usage(2, 0.5, 10), usage(3, 0.4, 10), usage(4, 0.3, 10), usage(5, 0, 600)]
        #expect(AppHistory.worthNoting(apps).map(\.pid) == [1, 2, 3, 5])
        #expect(AppHistory.worthNoting([usage(1, 0.001, 10)]) == [])
    }

    // MARK: Why is my Mac slow?

    private func answer(cpu: Double? = 0.1, pressure: MemoryPressure? = .normal, thermal: ThermalState? = .nominal, free: UInt64? = 500,
                        apps: [AppUsage] = []) -> SlowAnswer {
        let failed = "failed"
        let snapshot = SystemSnapshot(cpu: cpu.map { .value(CPUUsage(total: $0, cores: [])) } ?? .unavailable(failed), load: .unavailable(failed),
                                      memory: .unavailable(failed), swapUsed: .unavailable(failed), pressure: pressure.map { .value($0) } ?? .unavailable(failed),
                                      thermal: thermal.map { .value($0) } ?? .unavailable(failed), uptime: .unavailable(failed), network: .unavailable(failed))
        return .find(in: snapshot, apps: .value(apps), cores: 10, freeDisk: free, diskLimit: 100, minutes: { _, _ in 4 })
    }

    @Test func givesTheMostUrgentCause() {
        let xcode = AppUsage(pid: 1, name: "Xcode", cpu: 6, memory: 1, watts: 0), safari = AppUsage(pid: 2, name: "Safari", cpu: 0.1, memory: 9, watts: 0)
        let apps = [xcode, safari]
        #expect(answer(cpu: 0.9, pressure: .critical, thermal: .serious, free: 1, apps: apps) == .hot(busiest: xcode))
        #expect(answer(cpu: 0.9, pressure: .warning, free: 1, apps: apps) == .memory(biggest: safari))
        #expect(answer(cpu: 0.9, free: 1, apps: apps) == .busy(xcode, share: 0.6, minutes: 4))
        #expect(answer(cpu: 0.9, free: 1, apps: [safari]) == .busyWithoutApp)
        #expect(answer(free: 1, apps: apps) == .disk(free: 1))
        #expect(answer(apps: apps) == .nothing(unread: []))
        #expect(answer(pressure: nil, free: nil) == .nothing(unread: ["memory", "disk"]), "never says all is well without looking")
        #expect(answer(cpu: 0.9, apps: apps).text(name: \.name).body == "It uses 60% of it, and has been busy for 4 minutes. Wait for it to finish, or quit it.")
    }

    @Test func countsHowLongAnAppHasBeenBusy() {
        var history = AppHistory()
        let path = app("Xcode").path
        #expect(history.minutes(path, above: 0.3) == 0)
        for (index, cores) in [6.0, 1, 6, 6, 6, 6].enumerated() {
            history.add([app("Xcode", cores: cores)], cpu: 0.9, cores: 10, at: start + Double(index) * 30)
        }
        #expect(history.minutes(path, above: 0.3) == 2)
    }
}
