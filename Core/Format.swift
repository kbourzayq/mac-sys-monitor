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
