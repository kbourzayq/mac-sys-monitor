import Foundation
import Testing
@testable import MonitorCore

@Suite struct NoticeTests {
    private let start = ContinuousClock.now

    /// The seconds at which an alert was sent, with a reading every 2 s.
    private func sent(after wait: Duration, until end: Int, skipping pause: Range<Int> = 0..<0, _ isProblem: (Int) -> Bool?) -> [Int] {
        var timer = NoticeTimer()
        return stride(from: 0, through: end, by: 2).filter { !pause.contains($0) }.filter {
            timer.isDue(isProblem($0), after: wait, at: start + .seconds($0))
        }
    }

    @Test func comesOnceWhenTheProblemLasts() {
        #expect(sent(after: .seconds(60), until: 600) { _ in true } == [60])
        #expect(sent(after: .zero, until: 600) { _ in true } == [0])
        #expect(sent(after: .seconds(60), until: 600) { _ in false } == [])
        #expect(sent(after: .seconds(60), until: 100) { $0 != 50 } == [], "a short dip starts the time again")
    }

    @Test func comesBackOnlyAfterAMinuteWithoutTheProblem() {
        #expect(sent(after: .zero, until: 300) { !(100..<150).contains($0) } == [0], "gone too briefly")
        #expect(sent(after: .zero, until: 300) { !(100..<170).contains($0) } == [0, 170])
    }

    @Test func missingReadingsProveNothing() {
        #expect(sent(after: .seconds(60), until: 600) { _ in nil } == [])
        #expect(sent(after: .seconds(60), until: 100) { $0 == 50 ? nil : true } == [])
        #expect(sent(after: .zero, until: 400) { (100..<300).contains($0) ? nil : true } == [0], "not proof that it's over")
    }

    @Test func aPauseStartsTheTimeAgain() {
        #expect(sent(after: .seconds(60), until: 170, skipping: 40..<120) { _ in true } == [])
        #expect(sent(after: .seconds(60), until: 190, skipping: 40..<120) { _ in true } == [180])
    }

    @Test func saysWhatWasMeasured() {
        var preferences = Preferences()
        let hot = DueNotice(notice: .temperature, chip: 97, busiestApp: nil)
        #expect(hot.text(preferences, appName: "Xcode") == ("The chip is at 97 °C", "It has been above 95 °C for a minute. Busiest app: Xcode."))
        #expect(hot.text(preferences, appName: nil).body == "It has been above 95 °C for a minute.")
        preferences.usesFahrenheit = true
        #expect(hot.text(preferences, appName: nil).title == "The chip is at 207 °F")
        preferences.busyMinutes = 1
        #expect(DueNotice(notice: .cpu, chip: nil, busiestApp: nil).text(preferences, appName: nil).title == "The CPU has been busy for a minute")
        #expect(DueNotice(notice: .disk, chip: nil, busiestApp: nil, freeDisk: 9_000_000_000).text(preferences, appName: nil).body
            == "\(Format.decimal(9, places: 1)) GB left. The Disk page shows what fills it.")
    }

    @Test func blamesOnlyAnAppThatStandsOut() {
        func app(_ pid: Int32, _ cpu: Double) -> AppUsage { AppUsage(pid: pid, name: "\(pid)", cpu: cpu, memory: 0, watts: 0) }
        #expect(Calculator.busiest([app(1, 0.7), app(2, 3)])?.pid == 2)
        #expect(Calculator.busiest([app(1, 0.2)]) == nil)
        #expect(Calculator.busiest([]) == nil)
    }
}
