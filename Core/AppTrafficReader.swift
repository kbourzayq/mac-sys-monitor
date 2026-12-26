import Darwin
import Foundation

/// Runs `nettop` apart from the main sampler, so a stuck one can't hold up other readings.
public actor AppTrafficReader {
    private var baseline: (connections: [ConnectionCounters], time: ContinuousClock.Instant)?
    private static let command = ["/usr/bin/nettop", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"]

    public init() {}

    public func read(count: Int = 5) -> Reading<[AppTraffic]> {
        let old = baseline
        baseline = nil
        let output: String
        switch Self.run(Self.command, timeout: 2) {
        case .value(let text): output = text
        case .unavailable(let reason): return .unavailable(reason)
        }
        let now = ContinuousClock.now
        guard let connections = Calculator.parseNettop(output) else {
            return .unavailable("nettop's output was not in the expected format")
        }
        baseline = (connections, now)
        guard let old else { return .unavailable("Measuring app traffic") }
        guard let traffic = Calculator.traffic(from: old.connections, to: connections, seconds: (now - old.time) / .seconds(1)) else {
            return .unavailable("Measuring app traffic")
        }
        return .value(Calculator.topApps(traffic, count: count, owner: { AppOwner.find($0.pid, fallbackName: $0.name) }))
    }

    // shortcut: blocks one background thread for up to 2 s, make it asynchronous if more tools are run this way.
    /// Runs a command to its end, or kills it for good after `timeout` seconds.
    static func run(_ arguments: [String], timeout: Double) -> Reading<String> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: arguments[0])
        process.arguments = Array(arguments.dropFirst())
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // In the admin helper, the input is what the app asks.
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return .unavailable("Could not start \(process.executableURL!.lastPathComponent)") }
        let pid = process.processIdentifier
        let killer = DispatchWorkItem { kill(pid, SIGKILL) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
        // Ends when the process does, since it holds the only other end of the pipe.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            return .unavailable("\(process.executableURL!.lastPathComponent) did not finish")
        }
        return .value(String(decoding: data, as: UTF8.self))
    }
}
