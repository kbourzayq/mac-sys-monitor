import Foundation
import Testing
@testable import MonitorCore

struct OfflineReader: NetworkReading {
    func counters() throws(ReadError) -> NetworkCounters { throw ReadError("offline") }
    func details() -> NetworkDetails {
        NetworkDetails(interface: .unavailable("offline"), wifi: .unavailable("offline"), local: .unavailable("offline"),
                       router: .unavailable("offline"), dns: .unavailable("offline"), others: .unavailable("offline"))
    }
}

private func counters(_ received: UInt64, _ sent: UInt64, _ interface: String = "en0") -> NetworkCounters {
    NetworkCounters(interface: interface, received: received, sent: sent)
}

@Suite struct RateTests {
    @Test func dividesByRealTime() {
        #expect(Calculator.rate(from: counters(100, 10), to: counters(500, 30), seconds: 2) == NetworkRate(down: 200, up: 10))
    }

    @Test func rejectsWindowsThatCannotBeCompared() {
        #expect(Calculator.rate(from: counters(0, 0), to: counters(9, 9, "en5"), seconds: 2) == nil, "another interface")
        #expect(Calculator.rate(from: counters(9, 9), to: counters(1, 9), seconds: 2) == nil, "counter reset")
        #expect(Calculator.rate(from: counters(0, 0), to: counters(9, 9), seconds: 0.01) == nil, "would show a false spike")
        #expect(Calculator.rate(from: counters(0, 0), to: counters(9, 9), seconds: 60) == nil, "after sleep")
    }
}

@Suite struct NettopTests {
    private static let sample = """
        ,bytes_in,bytes_out,
        com.apple.WebKi.1426,300,30,
        tcp4 10.0.0.2:5000<->1.1.1.1:443,100,10,
        tcp4 10.0.0.2:5000<->1.1.1.1:443,200,20,
        Odd, name v1.2.77,0,0,
        udp4 *:5353<->*:*,,,
        quic4 10.0.0.2:6000<->1.1.1.1:443,7,3,
        quic6 fe80::1.6000<->2606:4700::1.443,5,2,

        """

    @Test func readsOddNamesEmptyCountsAndDuplicates() throws {
        let parsed = try #require(Calculator.parseNettop(Self.sample))
        #expect(parsed.map(\.pid) == [1426, 77, 77, 77])
        #expect(parsed.map(\.process) == ["com.apple.WebKi", "Odd, name v1.2", "Odd, name v1.2", "Odd, name v1.2"])
        #expect(parsed.map(\.received) == [300, 0, 7, 5])
        #expect(parsed.map(\.sent) == [30, 0, 3, 2])
    }

    @Test func rejectsUnexpectedOutput() {
        for text in ["", "usage: nettop", ",bytes_in,\nfoo.1,2,", ",bytes_in,bytes_out,\nno pid,1,2,",
                     ",bytes_in,bytes_out,\nfoo.1,x,2,", ",bytes_in,bytes_out,\ntcp4 a:1<->b:2,1,2,"] {
            #expect(Calculator.parseNettop(text) == nil, "\(text)")
        }
    }

    @Test func countsGrowthPerConnection() throws {
        func connection(_ pid: Int32, _ name: String, _ received: UInt64) -> ConnectionCounters {
            ConnectionCounters(pid: pid, process: "p\(pid)", connection: name, received: received, sent: 0)
        }
        // "closed" disappears with 9000 bytes: that must not hide the growth of "open".
        let old = [connection(1, "closed", 9000), connection(1, "open", 100), connection(2, "idle", 50)]
        let new = [connection(1, "open", 300), connection(1, "fresh", 40), connection(2, "idle", 50)]
        let traffic = try #require(Calculator.traffic(from: old, to: new, seconds: 2))
        #expect(traffic.first { $0.pid == 1 }?.rate.down == 120)
        #expect(traffic.first { $0.pid == 2 }?.rate.down == 0)
        #expect(Calculator.traffic(from: old, to: new, seconds: 0.1) == nil)
    }

    @Test func groupsHelpersAndDropsIdleApps() {
        func item(_ pid: Int32, _ down: Double) -> AppTraffic { AppTraffic(pid: pid, name: "\(pid)", rate: NetworkRate(down: down, up: 0)) }
        let top = Calculator.topApps([item(1, 5), item(2, 30), item(3, 26), item(4, 0)], count: 2) { $0.pid == 3 ? (1, "app") : ($0.pid, $0.name) }
        #expect(top.map(\.pid) == [1, 2])
        #expect(top.first?.rate.down == 31)
    }

    @Test func killsAStuckTool() {
        let start = ContinuousClock.now
        #expect(AppTrafficReader.run(["/bin/sleep", "20"], timeout: 0.3) == .unavailable("sleep did not finish"))
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(AppTrafficReader.run(["/no/such/tool"], timeout: 1).value == nil)
    }

    @Test func readsThisMac() async throws {
        let reader = AppTrafficReader()
        #expect(await reader.read().reason == "Measuring app traffic")
        try await Task.sleep(for: .milliseconds(600))
        let second = await reader.read()
        let apps = try #require(second.value, "\(second.reason ?? "")")
        #expect(apps.count <= 5)
    }
}

@Suite struct PublicIPTests {
    private actor Calls {
        var urls: [String] = []
        func add(_ url: URL) { urls.append(url.host() ?? "") }
    }

    @Test func validatesCachesAndRefetches() async {
        let calls = Calls()
        let reader = PublicIPReader { url in await calls.add(url); return "203.0.113.7\n" }
        let start = ContinuousClock.now
        #expect(await reader.read(connection: "en0", now: start) == .value("203.0.113.7"))
        _ = await reader.read(connection: "en0", now: start + .seconds(599))
        #expect(await calls.urls.count == 1)
        _ = await reader.read(connection: "utun4", now: start + .seconds(599))
        #expect(await calls.urls.count == 2, "a new interface can mean a new address")
        _ = await reader.read(connection: "utun4", now: start + .seconds(1300))
        #expect(await calls.urls.count == 3)
    }

    @Test func neverShowsALoginPageAsAnAddress() async {
        let calls = Calls()
        let reader = PublicIPReader { url in await calls.add(url); return "<html>Sign in</html>" }
        let start = ContinuousClock.now
        #expect(await reader.read(connection: "en0", now: start).value == nil)
        _ = await reader.read(connection: "en0", now: start + .seconds(30))
        #expect(await calls.urls == ["ipv4.icanhazip.com", "ipv6.icanhazip.com"], "failures wait a minute")
        _ = await reader.read(connection: "en0", now: start + .seconds(61))
        #expect(await calls.urls.count == 4)
    }
}

@Test func recognisesAddresses() {
    #expect(["192.168.1.2", "2001:db8::1", "10.8.0.2"].allSatisfy(Calculator.isRoutable))
    #expect(!["127.0.0.1", "::1", "169.254.3.4", "fe80::1%en0"].contains(where: Calculator.isRoutable))
    #expect(Calculator.isIPAddress("2001:db8::1") && !Calculator.isIPAddress("1.2.3") && !Calculator.isIPAddress(""))
}

@Test func listsEachDNSServerOnce() {
    #expect(Calculator.withoutMappedDuplicates(["127.0.2.2", "127.0.2.3", "::ffff:7f00:202", "::ffff:7f00:203"]) == ["127.0.2.2", "127.0.2.3"])
    #expect(Calculator.withoutMappedDuplicates(["192.168.1.1", "2001:db8::1"]) == ["192.168.1.1", "2001:db8::1"])
}

@Test func connectingAVPNChangesTheConnection() {
    func details(_ others: [OtherConnection]) -> NetworkDetails {
        NetworkDetails(interface: .value("en0"), wifi: .unavailable(""), local: .value("192.168.1.2"), router: .value("192.168.1.1"),
                       dns: .unavailable(""), others: .value(others))
    }
    #expect(details([]).connection == details([]).connection)
    #expect(details([]).connection != details([OtherConnection(name: "VPN (utun9)", address: "10.8.0.2", isVPN: true)]).connection)
}

@Test func formatsSpeeds() {
    func text(_ value: Double) -> String { let speed = Format.speed(value); return "\(speed.number) \(speed.unit)" }
    #expect(text(0) == "0 KB/s")
    #expect(text(12) == "<1 KB/s")
    #expect(text(310_400) == "310 KB/s")
    #expect(text(999_700) == "\(Format.decimal(1, places: 1)) MB/s")
    #expect(text(2_700_000) == "\(Format.decimal(2.7, places: 1)) MB/s")
}

@Test func readsNetworkOfThisMac() {
    // Passes offline too: then every reading must give a reason.
    let details = NetworkReader().details()
    #expect(details.interface.value != nil || details.interface.reason?.isEmpty == false)
    if let local = details.local.value { #expect(Calculator.isIPAddress(local) && Calculator.isRoutable(local)) }
    if let router = details.router.value { #expect(Calculator.isIPAddress(router)) }
}
