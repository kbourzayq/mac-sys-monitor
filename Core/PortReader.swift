import Darwin
import Foundation

/// A program that waits for connections on one or more ports.
public struct PortProgram: Sendable, Equatable {
    public let pid: Int32
    public let name: String
    /// Lowest first.
    public let ports: [UInt16]
    /// Where it was started, usually the project. Nil if macOS doesn't say, or if it says nothing useful.
    public let folder: String?
    public let started: Date
    /// Accepts connections from other devices, unless a firewall blocks them.
    public let isOpenToNetwork: Bool
    /// Not part of macOS or of an app.
    public let isDevServer: Bool
    /// What started it is gone, and it has no terminal.
    public let looksForgotten: Bool

    struct Listener {
        var pid: Int32
        var path: String
        var folder: String?
        var started: Date
        var hasTerminal: Bool
        /// Each port, and whether only this Mac can reach it.
        var ports: [UInt16: Bool]
    }

    /// `ancestors`: from its parent up to the one launchd holds. `isOrphan`: that last one wasn't started by launchd.
    typealias Family = (ancestors: [Int32], isOrphan: Bool)

    /// Forgotten ones first, then by port. Apps get one row each, with their helpers.
    static func list(_ listeners: [Listener], home: String, family: (Int32) -> Family, owner: (Int32) -> (pid: Int32, name: String)) -> [PortProgram] {
        let servers = listeners.filter { isDevServer($0.path) }
        var rows: [PortProgram] = servers.compactMap { server in
            let family = family(server.pid)
            // Workers share their parent's port. Stopping the parent stops them all.
            if servers.contains(where: { family.ancestors.contains($0.pid) && !Set($0.ports.keys).isDisjoint(with: server.ports.keys) }) { return nil }
            return PortProgram(pid: server.pid, name: server.path.split(separator: "/").last.map(String.init) ?? "Process \(server.pid)",
                               ports: server.ports.keys.sorted(), folder: server.folder.flatMap { ["/", home].contains($0) ? nil : $0 },
                               started: server.started, isOpenToNetwork: server.ports.values.contains(false), isDevServer: true,
                               // A terminal keeps tmux's servers out: tmux itself looks like an orphan.
                               looksForgotten: family.isOrphan && !server.hasTerminal)
        }
        let apps = Dictionary(grouping: listeners.filter { !isDevServer($0.path) }) { owner($0.pid).pid }
        rows += apps.map { pid, parts in
            PortProgram(pid: pid, name: owner(pid).name, ports: Set(parts.flatMap(\.ports.keys)).sorted(), folder: nil,
                        started: parts.map(\.started).min() ?? .distantPast, isOpenToNetwork: parts.contains { $0.ports.values.contains(false) },
                        isDevServer: false, looksForgotten: false)
        }
        return rows.sorted { ($0.looksForgotten ? 0 : 1, $0.ports.first ?? 0, $0.pid) < ($1.looksForgotten ? 0 : 1, $1.ports.first ?? 0, $1.pid) }
    }

    static func isDevServer(_ path: String) -> Bool {
        // These two live in an app bundle and in macOS, but run the user's code.
        if path.hasSuffix("/Python.app/Contents/MacOS/Python") || path.hasSuffix("/bin/ruby") { return true }
        return !path.isEmpty && !path.contains(".app/Contents/")
            && !["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/"].contains { path.hasPrefix($0) }
    }

    /// 127.x.x.x or ::1, also when IPv4 is written as IPv6. Takes the 4 or 16 bytes of the address.
    static func isThisMacOnly(_ address: [UInt8]) -> Bool {
        if address.count == 4 { return address[0] == 127 }
        return address == [UInt8](repeating: 0, count: 15) + [1]
            || address.prefix(12) == [UInt8](repeating: 0, count: 10) + [255, 255] && address[12] == 127
    }
}

enum PortReader {
    /// Asynchronous, so it stays off the main thread.
    static func read() async -> Reading<[PortProgram]> {
        // Room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 100)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return .unavailable("macOS did not list the running programs") }
        return .value(PortProgram.list(pids.prefix(Int(count)).compactMap(listener), home: NSHomeDirectory(), family: family, owner: { AppOwner.find($0) }))
    }

    /// Asks it to close, as Control-C would, and waits up to 3 seconds. False if it is still there.
    static func stop(_ program: PortProgram) async -> Bool {
        // macOS reuses numbers, so this one could belong to another program by now.
        func isRunning() -> Bool { info(program.pid).map(started) == program.started }
        guard program.isDevServer, isRunning() else { return !isRunning() }
        kill(program.pid, SIGTERM)
        for _ in 0..<30 {
            try? await Task.sleep(for: .milliseconds(100))
            if !isRunning() { return true }
        }
        return false
    }

    /// Nil if it has no open port, or if it belongs to another user: macOS hides those.
    private static func listener(_ pid: Int32) -> PortProgram.Listener? {
        guard let files = descriptors(pid) else { return nil }
        var ports: [UInt16: Bool] = [:]
        for file in files where file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var socket = socket_fdinfo()
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &socket, Int32(MemoryLayout<socket_fdinfo>.size)) > 0,
                  socket.psi.soi_kind == Int32(SOCKINFO_TCP), socket.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
            let end = socket.psi.soi_proto.pri_tcp.tcpsi_ini
            let (address, port) = addresses(end).local
            ports[port] = PortProgram.isThisMacOnly(address) && ports[port] != false
        }
        guard !ports.isEmpty, let info = info(pid) else { return nil }
        return PortProgram.Listener(pid: pid, path: AppOwner.path(pid) ?? "", folder: folder(pid), started: started(info),
                                    hasTerminal: info.e_tdev != UInt32.max, ports: ports)
    }

    /// Files, sockets and the rest. Nil if macOS hides them.
    static func descriptors(_ pid: Int32) -> [proc_fdinfo]? {
        let size = Int32(MemoryLayout<proc_fdinfo>.stride), needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return nil }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed / size) + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count) * size)
        return Array(files.prefix(Int(max(0, filled) / size)))
    }

    typealias End = (address: [UInt8], port: UInt16)

    /// Addresses of 4 or 16 bytes.
    static func addresses(_ socket: in_sockinfo) -> (local: End, remote: End) {
        let isIPv4 = socket.insi_vflag & UInt8(INI_IPV4) != 0
        func port(_ value: Int32) -> UInt16 { UInt16(bigEndian: UInt16(truncatingIfNeeded: value)) }
        let local = isIPv4 ? withUnsafeBytes(of: socket.insi_laddr.ina_46.i46a_addr4) { Array($0) } : withUnsafeBytes(of: socket.insi_laddr.ina_6) { Array($0) }
        let remote = isIPv4 ? withUnsafeBytes(of: socket.insi_faddr.ina_46.i46a_addr4) { Array($0) } : withUnsafeBytes(of: socket.insi_faddr.ina_6) { Array($0) }
        return ((local, port(socket.insi_lport)), (remote, port(socket.insi_fport)))
    }

    static func info(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    static func started(_ info: proc_bsdinfo) -> Date {
        Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
    }

    /// Only asks for the path. Looking inside could make macOS ask the user for access.
    static func folder(_ pid: Int32) -> String? {
        var paths = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &paths, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return nil }
        let path = withUnsafeBytes(of: paths.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    private static func family(_ pid: Int32) -> PortProgram.Family {
        var ancestors: [Int32] = [], current = pid
        while ancestors.count < 100 {
            // The short version also answers for other users' processes, such as a terminal's "login".
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            guard proc_pidinfo(current, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return (ancestors, false) }
            let parent = Int32(truncatingIfNeeded: info.pbsi_ppid)
            if parent <= 1 {
                // launchd's own children share its session. An orphan keeps the one it was born in.
                let session = getsid(current)
                return (ancestors, session > 1)
            }
            ancestors.append(parent)
            current = parent
        }
        return (ancestors, false)
    }
}
