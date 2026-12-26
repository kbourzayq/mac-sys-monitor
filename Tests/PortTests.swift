import Darwin
import Foundation
import Testing
@testable import MonitorCore

@Suite struct PortTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func listener(_ pid: Int32, _ path: String = "/opt/homebrew/bin/node", folder: String? = "/Users/me/shop", terminal: Bool = false,
                          ports: [UInt16: Bool]) -> PortProgram.Listener {
        .init(pid: pid, path: path, folder: folder, started: start, hasTerminal: terminal, ports: ports)
    }

    /// Processes from 500 up are orphans, 11 is a child of 10, and 21 is a helper of the app 20.
    private func list(_ listeners: [PortProgram.Listener]) -> [PortProgram] {
        PortProgram.list(listeners, home: "/Users/me", family: { ($0 == 11 ? [10] : [], $0 >= 500) }, owner: { ($0 == 21 ? 20 : $0, "App") })
    }

    @Test func tellsServersFromApps() {
        for path in ["/opt/homebrew/bin/node", "/Users/me/Library/Application Support/fnm/node-versions/v24/installation/bin/node", "/Users/me/api/server",
                     "/opt/homebrew/Frameworks/Python.framework/Versions/3.15/Resources/Python.app/Contents/MacOS/Python",
                     "/System/Library/Frameworks/Ruby.framework/Versions/2.6/usr/bin/ruby"] {
            #expect(PortProgram.isDevServer(path), "\(path)")
        }
        for path in ["", "/usr/libexec/rapportd", "/System/Library/CoreServices/AirPlay Receiver.app/Contents/MacOS/AirPlay Receiver",
                     "/Applications/Editor.app/Contents/Resources/node", "/Library/Tool/agent"] {
            #expect(!PortProgram.isDevServer(path), "\(path)")
        }
    }

    @Test func putsForgottenServersFirst() {
        let rows = list([listener(10, ports: [3000: true]), listener(501, ports: [5173: true]), listener(502, terminal: true, ports: [2000: true])])
        #expect(rows.map(\.pid) == [501, 502, 10])
        #expect(rows.map(\.looksForgotten) == [true, false, false], "one in tmux has a terminal")
    }

    @Test func showsWorkersOnceUnderTheirParent() {
        #expect(list([listener(11, ports: [8000: true]), listener(10, ports: [8000: true])]).map(\.pid) == [10])
        #expect(list([listener(11, ports: [8001: true]), listener(10, ports: [8000: true])]).count == 2, "a port of its own")
    }

    @Test func joinsAnAppWithItsHelpers() {
        let app = "/Applications/Editor.app/Contents/MacOS/Editor"
        let rows = list([listener(20, app, ports: [7000: true]), listener(21, app, ports: [5000: false])])
        #expect(rows.count == 1)
        #expect(rows.first?.ports == [5000, 7000])
        #expect(rows.first?.isOpenToNetwork == true)
        #expect(rows.first?.isDevServer == false)
    }

    @Test func leavesOutFoldersThatSayNothing() {
        #expect(list([listener(10, folder: "/", ports: [1: true]), listener(12, folder: "/Users/me", ports: [2: true]), listener(13, ports: [3: true])]).map(\.folder) == [nil, nil, "/Users/me/shop"])
    }

    @Test func knowsWhichAddressesStayOnThisMac() {
        let zeros = [UInt8](repeating: 0, count: 10)
        #expect(PortProgram.isThisMacOnly([127, 0, 0, 1]))
        #expect(PortProgram.isThisMacOnly(zeros + [0, 0, 0, 0, 0, 1]))
        #expect(PortProgram.isThisMacOnly(zeros + [255, 255, 127, 0, 0, 1]))
        #expect(!PortProgram.isThisMacOnly([0, 0, 0, 0]), "every address")
        #expect(!PortProgram.isThisMacOnly([192, 168, 1, 5]))
        #expect(!PortProgram.isThisMacOnly(zeros + [0, 0, 0, 0, 0, 0]))
        #expect(!PortProgram.isThisMacOnly(zeros + [255, 255, 192, 168, 1, 5]))
    }

    // MARK: Live, only on processes started here

    private func program(_ process: Process, started: Date? = nil) throws -> PortProgram {
        var info = proc_bsdinfo()
        try #require(proc_pidinfo(process.processIdentifier, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0)
        let real = Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
        return PortProgram(pid: process.processIdentifier, name: "test", ports: [1], folder: nil, started: started ?? real,
                           isOpenToNetwork: false, isDevServer: true, looksForgotten: false)
    }

    @Test func findsARealPortAndStopsItsServer() async throws {
        let server = Process()
        server.executableURL = URL(filePath: "/usr/bin/nc")
        server.arguments = ["-l", "127.0.0.1", "48739"]
        server.standardInput = Pipe()
        try server.run()
        defer { server.terminate() }
        var found: PortProgram?
        for _ in 0..<50 where found == nil {
            try await Task.sleep(for: .milliseconds(100))
            found = await PortReader.read().value?.first { $0.pid == server.processIdentifier }
        }
        let row = try #require(found)
        #expect(row.ports == [48739])
        #expect(!row.isOpenToNetwork)
        #expect(row.isDevServer)
        #expect(await PortReader.stop(row))
        #expect(await PortReader.read().value?.contains { $0.pid == row.pid } == false)
    }

    @Test func neverStopsAnotherProgramWithTheSameNumber() async throws {
        let other = Process()
        other.executableURL = URL(filePath: "/bin/sleep")
        other.arguments = ["30"]
        try other.run()
        defer { other.terminate() }
        #expect(await PortReader.stop(try program(other, started: start)), "the one we meant is gone")
        #expect(other.isRunning)
    }

    @Test func saysWhenAProgramDoesNotStop() async throws {
        let stubborn = Process(), ready = Pipe()
        stubborn.executableURL = URL(filePath: "/bin/sh")
        stubborn.arguments = ["-c", "trap '' TERM; echo ready; while :; do /bin/sleep 0.2; done"]
        stubborn.standardOutput = ready
        try stubborn.run()
        defer { kill(stubborn.processIdentifier, SIGKILL) }
        _ = ready.fileHandleForReading.availableData
        #expect(await PortReader.stop(try program(stubborn)) == false)
        #expect(stubborn.isRunning)
    }
}
