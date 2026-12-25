import Foundation
import Testing
@testable import MonitorCore

@Suite struct ChartTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000) // On a bucket's edge in both ranges.

    @Test func averagesEachBucketAndSkipsMissingReadings() {
        var history = ChartHistory()
        history.add([.cpu: .value(0.2)], at: start)
        history.add([.cpu: .value(0.4)], at: start + 2)
        history.add([.cpu: .unavailable("failed")], at: start + 4)
        history.add([.cpu: .value(1)], at: start + 12)
        let chart = history.chart(.cpu, .hour)
        #expect(chart.lines.map { $0.map(\.value) } == [[(0.2 + 0.4) / 2, 1]])
        #expect(chart.gaps == [])
        #expect(history.chart(.fan, .hour).lines.isEmpty)
        #expect(history.latest[.cpu] == .value(1))
    }

    @Test func sleepIsAGapInEveryChart() {
        var history = ChartHistory()
        for second in stride(from: 0.0, through: 1200, by: 60) { history.add([.cpu: .value(0.1), .chip: .value(40)], at: start + second) }
        history.add([.cpu: .value(0.1), .chip: .value(40)], at: start + 9000, afterSleep: true)
        for (metric, range) in [(Metric.cpu, ChartRange.day), (.chip, .day), (.cpu, .hour)] {
            let chart = history.chart(metric, range)
            #expect(chart.gaps.map(\.reason) == ["Asleep"], "also when the hour began during it")
        }
        let day = history.chart(.cpu, .day)
        #expect(day.lines.count == 2)
        #expect(ChartHistory.reading(at: start + 5000, in: day, .day) == .unavailable("Asleep"))
        #expect(ChartHistory.reading(at: start + 600, in: day, .day) == .value(0.1))
        #expect(ChartHistory.reading(at: start - 5000, in: day, .day) == .unavailable("Before the app started"))
    }

    @Test func aFailingReadingIsAGapWithItsReason() {
        var history = ChartHistory()
        for second in stride(from: 0.0, through: 900, by: 10) {
            let fails = (300...600).contains(second)
            history.add([.cpu: .value(0.1), .power: fails ? .unavailable("stopped") : .value(2)], at: start + second)
        }
        #expect(history.chart(.power, .hour).gaps.map(\.reason) == ["stopped"])
        #expect(history.chart(.cpu, .hour).gaps == [])
        for second in stride(from: 910.0, through: 1300, by: 10) { history.add([.power: .unavailable("stopped")], at: start + second) }
        #expect(history.chart(.power, .hour).gaps.count == 2, "also when it hasn't come back yet")
    }

    @Test func sensorsReadOnceAMinuteAreNotGaps() {
        var history = ChartHistory()
        for minute in 0..<30 { history.add([.chip: .value(40)], at: start + Double(minute) * 60) }
        #expect(history.chart(.chip, .hour).gaps == [] && history.chart(.chip, .hour).lines.count == 1)
    }

    @Test func forgetsWhatIsTooOldOrInTheFuture() {
        var history = ChartHistory()
        for hour in 0..<30 { history.add([.cpu: .value(Double(hour))], at: start + Double(hour) * 3600) }
        #expect(history.chart(.cpu, .day).lines.joined().map(\.value) == (5..<30).map(Double.init))
        history.add([.cpu: .value(99)], at: start + 10 * 3600)
        #expect(history.chart(.cpu, .day).lines.joined().map(\.value).last == 99, "the clock was set back")
        #expect(history.chart(.cpu, .day).lines.joined().allSatisfy { $0.time <= start + 10 * 3600 })
    }
}

@Test func roundsTheTopOfAChart() {
    #expect(Calculator.roundedUp(0, atLeast: 1) == 1)
    #expect(Calculator.roundedUp(3.1, atLeast: 1) == 5)
    #expect(Calculator.roundedUp(8_200_000, atLeast: 1) == 10_000_000)
    #expect(Calculator.roundedUp(200, atLeast: 1) == 200)
}

@Test func measuresPowerOnceAMinute() {
    var meter = PowerMeter(longestWindow: 90)
    let start = ContinuousClock.now
    _ = meter.update(joules: 0, at: start)
    _ = meter.update(joules: 60, at: start + .seconds(60))
    #expect(meter.update(joules: 180, at: start + .seconds(120)) == .value(2))
    #expect(meter.update(joules: 180, at: start + .seconds(180)).value == nil, "stopped")
}
