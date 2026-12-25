import Foundation

public enum Metric: Int, CaseIterable, Sendable {
    case cpu, memory, chip, gpu, fan, power, download, upload
}

public enum ChartRange: String, CaseIterable, Sendable {
    case hour = "Last hour", day = "Last 24 hours"

    /// Seconds.
    public var length: Double { self == .hour ? 3600 : 86_400 }
    /// Seconds averaged into one point.
    var bucket: Double { self == .hour ? 10 : 240 }
    /// Points further apart than this aren't joined. Sensors are read once a minute, so a minute is not a gap.
    var longestJoin: Double { max(150, bucket * 2.5) }
}

public struct ChartPoint: Sendable, Equatable {
    public let time: Date
    public let value: Double
}

public struct ChartGap: Sendable, Equatable {
    public let start, end: Date
    public let reason: String
    public static let asleep = "Asleep"
}

/// Averages for the Dashboard, in memory only.
public struct ChartHistory: Sendable {
    private struct Bucket {
        let index: Int
        var sums = [Double](repeating: 0, count: Metric.allCases.count)
        var counts = [Int](repeating: 0, count: Metric.allCases.count)
        var reasons: [Metric: String] = [:]
    }

    private var buckets: [ChartRange: [Bucket]] = [:]
    private var sleeps: [(start: Date, end: Date)] = []
    public private(set) var latest: [Metric: Reading<Double>] = [:]
    public private(set) var lastTime: Date?
    private var firstTime: Date?

    public init() {}

    /// Leave a metric out when it wasn't read this time: that is not a failure.
    public mutating func add(_ readings: [Metric: Reading<Double>], at time: Date, afterSleep: Bool = false) {
        if afterSleep, let lastTime, lastTime < time { sleeps.append((lastTime, time)) }
        sleeps.removeAll { $0.end < time - ChartRange.day.length }
        for range in ChartRange.allCases {
            var list = buckets[range] ?? []
            buckets[range] = nil // Keeps `list` the only copy, so changing it doesn't copy the array.
            let index = Int((time.timeIntervalSince1970 / range.bucket).rounded(.down))
            if list.last?.index != index {
                // Drops what is too old, and what lies in the future after the clock was set back.
                list.removeAll { $0.index >= index || Double(index - $0.index) * range.bucket > range.length }
                list.append(Bucket(index: index))
            }
            for (metric, reading) in readings {
                switch reading {
                case .value(let value):
                    list[list.count - 1].sums[metric.rawValue] += value
                    list[list.count - 1].counts[metric.rawValue] += 1
                case .unavailable(let reason): list[list.count - 1].reasons[metric] = reason
                }
            }
            buckets[range] = list
        }
        latest.merge(readings) { $1 }
        firstTime = min(firstTime ?? time, time)
        lastTime = time
    }

    /// Lines to draw, and the gaps between them.
    public func chart(_ metric: Metric, _ range: ChartRange) -> (lines: [[ChartPoint]], gaps: [ChartGap]) {
        guard let lastTime, let firstTime, let list = buckets[range] else { return ([], []) }
        var lines: [[ChartPoint]] = [], gaps: [ChartGap] = []
        var previous = max(firstTime, lastTime - range.length)
        func addGap(to end: Date) {
            guard end.timeIntervalSince(previous) > range.longestJoin else { return }
            gaps.append(ChartGap(start: previous, end: end, reason: reason(metric, range, from: previous, to: end)))
        }
        for bucket in list where bucket.counts[metric.rawValue] > 0 {
            let middle = Date(timeIntervalSince1970: (Double(bucket.index) + 0.5) * range.bucket)
            let point = ChartPoint(time: min(middle, lastTime), value: bucket.sums[metric.rawValue] / Double(bucket.counts[metric.rawValue]))
            let known = gaps.count
            addGap(to: point.time)
            if lines.isEmpty || gaps.count > known { lines.append([point]) } else { lines[lines.count - 1].append(point) }
            previous = point.time
        }
        addGap(to: lastTime)
        return (lines, gaps)
    }

    private func reason(_ metric: Metric, _ range: ChartRange, from start: Date, to end: Date) -> String {
        if sleeps.contains(where: { $0.start < end && $0.end > start }) { return ChartGap.asleep }
        let failed = (buckets[range] ?? []).last {
            let time = Double($0.index) * range.bucket
            return $0.reasons[metric] != nil && time + range.bucket >= start.timeIntervalSince1970 && time <= end.timeIntervalSince1970
        }
        return failed?.reasons[metric] ?? "No readings"
    }

    /// The value nearest to a moment, or why there is none.
    public static func reading(at time: Date, in chart: (lines: [[ChartPoint]], gaps: [ChartGap]), _ range: ChartRange) -> Reading<Double> {
        if let gap = chart.gaps.first(where: { $0.start < time && time < $0.end }) { return .unavailable(gap.reason) }
        let nearest = chart.lines.joined().min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
        guard let nearest, abs(nearest.time.timeIntervalSince(time)) <= range.longestJoin / 2 else {
            return .unavailable(chart.lines.isEmpty ? "No readings yet" : "Before the app started")
        }
        return .value(nearest.value)
    }
}

extension Calculator {
    /// The next round number (1, 2 or 5 times a power of ten), for the top of a chart.
    public static func roundedUp(_ value: Double, atLeast minimum: Double) -> Double {
        let value = max(value, minimum)
        let power = pow(10, log10(value).rounded(.down))
        return [1, 2, 5, 10].map { $0 * power }.first { $0 >= value * 0.999_999 } ?? value
    }
}
