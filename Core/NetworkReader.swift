import CoreWLAN
@preconcurrency import Darwin
import Foundation
import SystemConfiguration

public protocol NetworkReading: Sendable {
    func counters() throws(ReadError) -> NetworkCounters
    func details() -> NetworkDetails
}

public struct NetworkReader: NetworkReading {
    public init() {}

    private static func global(_ key: String) -> [String: Any]? {
        guard let store = SCDynamicStoreCreate(nil, "Mac Sys Monitor" as CFString, nil, nil) else { return nil }
        return SCDynamicStoreCopyValue(store, "State:/Network/Global/\(key)" as CFString) as? [String: Any]
    }

    private static func primaryInterface() throws(ReadError) -> String {
        guard let name = (global("IPv4") ?? global("IPv6"))?["PrimaryInterface"] as? String else {
            throw ReadError("Not connected to a network")
        }
        return name
    }

    public func counters() throws(ReadError) -> NetworkCounters {
        let name = try Self.primaryInterface()
        // getifaddrs would be simpler, but macOS 27 cuts its counters to 32 bits.
        var data = ifmibdata()
        var size = MemoryLayout<ifmibdata>.size
        var path: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(if_nametoindex(name)), IFDATA_GENERAL]
        guard sysctl(&path, 6, &data, &size, nil, 0) == 0 else {
            throw ReadError("macOS did not return traffic counters for \(name)")
        }
        return NetworkCounters(interface: name, received: data.ifmd_data.ifi_ibytes, sent: data.ifmd_data.ifi_obytes)
    }

    public func details() -> NetworkDetails {
        let primary = Reading { () throws(ReadError) in try Self.primaryInterface() }
        let addresses = Reading { () throws(ReadError) in try Self.addresses() }
        let notConnected = primary.reason ?? "macOS did not return it"
        let router = (Self.global("IPv4") ?? Self.global("IPv6"))?["Router"] as? String
        let dns = Self.global("DNS")?["ServerAddresses"] as? [String] ?? []
        let local: Reading<String> = switch (primary, addresses) {
        case (.unavailable(let reason), _), (_, .unavailable(let reason)): .unavailable(reason)
        case (.value(let name), .value(let all)):
            // Sorted with IPv4 first.
            all.first { $0.interface == name }.map { .value($0.address) } ?? .unavailable("This connection has no address yet")
        }
        return NetworkDetails(
            interface: primary,
            wifi: Reading { () throws(ReadError) in try Self.wifi() },
            local: local,
            router: router.map { .value($0) } ?? .unavailable(notConnected),
            dns: dns.isEmpty ? .unavailable(notConnected) : .value(Calculator.withoutMappedDuplicates(dns)),
            others: addresses.map { all in Self.others(all.filter { $0.interface != primary.value }) }
        )
    }

    /// Routable addresses only, IPv4 first.
    private static func addresses() throws(ReadError) -> [NetworkAddress] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { throw ReadError("macOS did not return network addresses") }
        defer { freeifaddrs(first) }
        var v4: [NetworkAddress] = [], v6: [NetworkAddress] = []
        var next = first
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard let socket = entry.ifa_addr, entry.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let family = Int32(socket.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(socket, socklen_t(socket.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let text = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            guard Calculator.isRoutable(text) else { continue }
            let address = NetworkAddress(interface: String(cString: entry.ifa_name), address: text)
            if family == AF_INET { v4.append(address) } else { v6.append(address) }
        }
        return v4 + v6
    }

    /// One line per interface, with its first address.
    private static func others(_ addresses: [NetworkAddress]) -> [OtherConnection] {
        guard !addresses.isEmpty else { return [] }
        var names: [String: String] = [:]
        for case let interface as SCNetworkInterface in SCNetworkInterfaceCopyAll() as? [Any] ?? [] {
            if let id = SCNetworkInterfaceGetBSDName(interface) as String? {
                names[id] = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?
            }
        }
        var seen: Set<String> = []
        return addresses.filter { seen.insert($0.interface).inserted }.map { item in
            let isVPN = ["utun", "ipsec", "ppp"].contains(where: item.interface.hasPrefix)
            return OtherConnection(name: isVPN ? "VPN (\(item.interface))" : names[item.interface] ?? item.interface,
                                   address: item.address, isVPN: isVPN)
        }
    }

    private static func wifi() throws(ReadError) -> WiFiInfo {
        guard let interface = CWWiFiClient.shared().interface() else { throw ReadError("This Mac has no Wi-Fi") }
        guard interface.powerOn() else { throw ReadError("Wi-Fi is off") }
        // macOS reports 0 dBm and no channel when Wi-Fi is on but not joined.
        guard interface.rssiValue() != 0, let channel = interface.wlanChannel() else { throw ReadError("Not connected to Wi-Fi") }
        return WiFiInfo(signal: interface.rssiValue(), linkSpeed: interface.transmitRate(),
                        channel: .value(describe(channel)),
                        security: describe(interface.security()).map { .value($0) } ?? .unavailable("macOS did not name the security type"))
    }

    private static func describe(_ channel: CWChannel) -> String {
        let band: String? = switch channel.channelBand {
        case .band2GHz: "2.4 GHz"
        case .band5GHz: "5 GHz"
        case .band6GHz: "6 GHz"
        default: nil
        }
        let width: String? = switch channel.channelWidth {
        case .width20MHz: "20 MHz"
        case .width40MHz: "40 MHz"
        case .width80MHz: "80 MHz"
        case .width160MHz: "160 MHz"
        default: nil
        }
        return ["\(channel.channelNumber)", band, width].compactMap(\.self).joined(separator: ", ")
    }

    private static func describe(_ security: CWSecurity) -> String? {
        switch security {
        case .none: "None (open)"
        case .WEP, .dynamicWEP: "WEP"
        case .wpaPersonal, .wpaPersonalMixed: "WPA Personal"
        case .wpa2Personal, .personal: "WPA2 Personal"
        case .wpaEnterprise, .wpaEnterpriseMixed: "WPA Enterprise"
        case .wpa2Enterprise, .enterprise: "WPA2 Enterprise"
        case .wpa3Personal: "WPA3 Personal"
        case .wpa3Enterprise: "WPA3 Enterprise"
        case .wpa3Transition: "WPA2/WPA3 Personal"
        case .OWE, .oweTransition: "Enhanced Open"
        default: nil
        }
    }
}
