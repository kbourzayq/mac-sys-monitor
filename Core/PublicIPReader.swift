import Foundation

/// The app's only outside request. Asked for only while the Network page is open.
public actor PublicIPReader {
    public typealias Fetch = @Sendable (URL) async throws -> String
    private let fetch: Fetch
    private var last: (reading: Reading<String>, connection: String, time: ContinuousClock.Instant)?

    public init(fetch: @escaping Fetch = PublicIPReader.download) { self.fetch = fetch }

    /// `connection` is any text that changes when the network does, such as when a VPN connects.
    public func read(connection: String, now: ContinuousClock.Instant = .now) async -> Reading<String> {
        if let last, last.connection == connection, now - last.time < (last.reading.value == nil ? .seconds(60) : .seconds(600)) {
            return last.reading
        }
        var reading: Reading<String> = .unavailable("The public address lookup failed; trying again in a minute")
        for host in ["ipv4", "ipv6"] {
            guard let text = try? await fetch(URL(string: "https://\(host).icanhazip.com")!) else { continue }
            let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // A login page or an error must not be shown as an address.
            if Calculator.isIPAddress(address) { reading = .value(address); break }
        }
        last = (reading, connection, now)
        return reading
    }

    public static func download(_ url: URL) async throws -> String {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 5
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 100 else { throw URLError(.badServerResponse) }
        return String(decoding: data, as: UTF8.self)
    }
}
