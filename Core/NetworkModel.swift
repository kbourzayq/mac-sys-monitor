/// Byte counters of the interface that carries internet traffic.
public struct NetworkCounters: Sendable, Equatable {
    public let interface: String
    public let received, sent: UInt64
    public init(interface: String, received: UInt64, sent: UInt64) {
        (self.interface, self.received, self.sent) = (interface, received, sent)
    }
}

/// Bytes per second.
public struct NetworkRate: Sendable, Equatable {
    public let down, up: Double
    public init(down: Double, up: Double) { (self.down, self.up) = (down, up) }
}

public struct WiFiInfo: Sendable, Equatable {
    public let signal: Int // dBm
    public let linkSpeed: Double // Mbit/s
    public let channel, security: Reading<String>
}

public struct NetworkAddress: Sendable, Equatable {
    public let interface, address: String
    public init(interface: String, address: String) { (self.interface, self.address) = (interface, address) }
}

public struct OtherConnection: Sendable, Equatable {
    public let name, address: String
    public let isVPN: Bool
}

/// Read only while the Network page is open.
public struct NetworkDetails: Sendable {
    public let interface: Reading<String>
    public let wifi: Reading<WiFiInfo>
    public let local, router: Reading<String>
    public let dns: Reading<[String]>
    public let others: Reading<[OtherConnection]>

    /// Changes with the network. A VPN can connect while the main interface stays the same.
    var connection: String {
        ([interface.value, local.value, router.value].map { $0 ?? "" } + (others.value ?? []).map { $0.name + $0.address })
            .joined(separator: " ")
    }
}

public struct AppTraffic: Sendable, Equatable {
    public let pid: Int32
    public let name: String
    public let rate: NetworkRate
}
