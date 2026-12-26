import Darwin

/// One connection's byte counters, as `nettop` lists them.
public struct ConnectionCounters: Sendable, Equatable {
    public let pid: Int32
    public let process: String
    public let connection: String
    public var received, sent: UInt64
}

extension Calculator {
    /// Nil when the counters can't be compared: another interface, a reset, or a window that is too short or long.
    public static func rate(from old: NetworkCounters, to new: NetworkCounters, seconds: Double) -> NetworkRate? {
        guard old.interface == new.interface, (0.4...15).contains(seconds),
              new.received >= old.received, new.sent >= old.sent else { return nil }
        return NetworkRate(down: Double(new.received - old.received) / seconds,
                           up: Double(new.sent - old.sent) / seconds)
    }

    /// How a connection's line starts in `nettop`. macOS 27.0 lists QUIC apart, macOS 27.3 as UDP.
    static let connectionKinds: Set<Substring> = ["tcp4", "tcp6", "udp4", "udp6", "quic4", "quic6"]

    /// Nil when the output isn't in the expected format: half-understood numbers would be wrong ones.
    public static func parseNettop(_ output: String) -> [ConnectionCounters]? {
        let lines = output.split(separator: "\n")
        guard lines.first == ",bytes_in,bytes_out," else { return nil }
        var result: [ConnectionCounters] = []
        var index: [String: Int] = [:]
        var process: (pid: Int32, name: String)?
        for line in lines.dropFirst() {
            // Names can contain commas, dots and spaces, so read from the right.
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 4, fields.last == "" else { return nil }
            let name = fields.dropLast(3).joined(separator: ",")
            let counts = fields.dropLast().suffix(2).map { $0.isEmpty ? 0 : UInt64($0) }
            guard let received = counts[0], let sent = counts[1] else { return nil }
            if connectionKinds.contains(name.prefix { $0 != " " }), name.contains("<->") {
                guard let process else { return nil }
                let key = "\(process.pid) \(name)"
                if let existing = index[key] {
                    result[existing].received += received
                    result[existing].sent += sent
                } else {
                    index[key] = result.count
                    result.append(ConnectionCounters(pid: process.pid, process: process.name, connection: name,
                                                     received: received, sent: sent))
                }
            } else {
                guard let dot = name.lastIndex(of: "."), let pid = Int32(name[name.index(after: dot)...]) else { return nil }
                process = (pid, String(name[..<dot]))
            }
        }
        return result
    }

    /// Traffic per process, by growth of each connection: process totals drop when a connection closes.
    public static func traffic(from old: [ConnectionCounters], to new: [ConnectionCounters], seconds: Double) -> [AppTraffic]? {
        guard (0.4...15).contains(seconds) else { return nil }
        let before = Dictionary(old.map { ("\($0.pid) \($0.connection)", $0) }, uniquingKeysWith: { first, _ in first })
        var totals: [Int32: (name: String, down: UInt64, up: UInt64)] = [:]
        for now in new {
            var down = now.received, up = now.sent
            // Without an earlier reading, or after a reset, the connection is new and counts in full.
            if let then = before["\(now.pid) \(now.connection)"], then.received <= down, then.sent <= up {
                down -= then.received
                up -= then.sent
            }
            let total = totals[now.pid] ?? (now.process, 0, 0)
            totals[now.pid] = (total.name, total.down + down, total.up + up)
        }
        return totals.map { pid, total in
            AppTraffic(pid: pid, name: total.name,
                       rate: NetworkRate(down: Double(total.down) / seconds, up: Double(total.up) / seconds))
        }
    }

    /// Adds helpers to the app they work for, and keeps the busiest.
    public static func topApps(_ traffic: [AppTraffic], count: Int, owner: (AppTraffic) -> (pid: Int32, name: String)) -> [AppTraffic] {
        var apps: [Int32: AppTraffic] = [:]
        for item in traffic where item.rate.down + item.rate.up > 0 {
            let app = owner(item)
            let sum = apps[app.pid]?.rate ?? NetworkRate(down: 0, up: 0)
            apps[app.pid] = AppTraffic(pid: app.pid, name: app.name,
                                       rate: NetworkRate(down: sum.down + item.rate.down, up: sum.up + item.rate.up))
        }
        return Array(apps.values.sorted {
            let (a, b) = ($0.rate.down + $0.rate.up, $1.rate.down + $1.rate.up)
            return a == b ? $0.pid < $1.pid : a > b
        }.prefix(count))
    }

    /// Hides addresses that lead nowhere: loopback, self-assigned and link-local.
    public static func isRoutable(_ address: String) -> Bool {
        let address = address.lowercased()
        return !(address.hasPrefix("127.") || address == "::1" || address.hasPrefix("169.254.") || address.hasPrefix("fe80:"))
    }

    /// With a VPN on, macOS can list each server twice: 127.0.2.2 and, as IPv6, ::ffff:127.0.2.2.
    public static func withoutMappedDuplicates(_ addresses: [String]) -> [String] {
        var seen: Set<String> = []
        return addresses.map { address in
            var bytes = [UInt8](repeating: 0, count: 16)
            guard inet_pton(AF_INET6, address, &bytes) == 1, bytes.prefix(12) == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF] else { return address }
            return bytes.suffix(4).map(String.init).joined(separator: ".")
        }.filter { seen.insert($0).inserted }
    }

    public static func isIPAddress(_ text: String) -> Bool {
        var v4 = in_addr(), v6 = in6_addr()
        return inet_pton(AF_INET, text, &v4) == 1 || inet_pton(AF_INET6, text, &v6) == 1
    }

    /// Our own wording for the usual signal ranges; macOS only gives the number.
    public static func signalQuality(_ dBm: Int) -> String {
        switch dBm {
        case (-55)...: "Excellent"
        case (-67)...: "Good"
        case (-75)...: "Fair"
        default: "Weak"
        }
    }
}
