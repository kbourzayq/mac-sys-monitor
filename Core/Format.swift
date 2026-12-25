import Foundation

public enum Format {
    /// Whole percent, from a fraction.
    public static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    /// Binary units labelled GB, like Activity Monitor.
    public static func gigabytes(_ bytes: UInt64) -> String {
        if bytes == 0 { return "0 GB" }
        let megabytes = Double(bytes) / 1_048_576
        // A small amount must not read as "0.0 GB".
        if megabytes < 102.4 { return megabytes < 1 ? "<1 MB" : "\(Int(megabytes.rounded())) MB" }
        return "\(decimal(megabytes / 1024, places: 1)) GB"
    }

    /// Decimal units, like network speeds elsewhere: 1 KB is 1,000 bytes.
    public static func speed(_ bytesPerSecond: Double) -> (number: String, unit: String) {
        switch bytesPerSecond {
        case ...0: ("0", "KB/s")
        case ..<1000: ("<1", "KB/s") // A trickle is not nothing.
        case ..<999_500: ("\(Int((bytesPerSecond / 1000).rounded()))", "KB/s")
        case ..<999_950_000: (decimal(bytesPerSecond / 1_000_000, places: 1), "MB/s")
        default: (decimal(bytesPerSecond / 1_000_000_000, places: 1), "GB/s")
        }
    }

    public static func speedText(_ bytesPerSecond: Double) -> String {
        let speed = speed(bytesPerSecond)
        return "\(speed.number) \(speed.unit)"
    }

    /// Per app, where 100% is one core and a little is not nothing.
    public static func appPercent(_ fraction: Double) -> String {
        fraction > 0 && fraction < 0.005 ? "<1%" : percent(fraction)
    }

    public static func watts(_ watts: Double) -> String {
        if watts > 0 && watts < 0.01 { return "<\(decimal(0.01, places: 2)) W" }
        return "\(decimal(watts, places: watts < 1 ? 2 : 1)) W"
    }

    public static func decimal(_ value: Double, places: Int) -> String {
        value.formatted(.number.precision(.fractionLength(places)))
    }

    public static func uptime(_ seconds: Double) -> String {
        // The rest of the app is in English, so the units are too.
        Duration.seconds(seconds).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2,
                   fractionalPart: .hide(rounded: .down))
            .locale(Locale(identifier: "en")))
    }
}
