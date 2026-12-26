import Darwin
import Foundation
import Security

/// What the details window shows about one process.
public struct ProcessDetails: Sendable, Equatable {
    /// Can hold a password, if it was started with one: only for the screen, never kept or logged.
    public let command: Reading<String>
    public let folder: Reading<String>
    public let started: Reading<Date>
    public let files: Reading<OpenFiles>
    public let connections: Reading<[Connection]>
}

public struct OpenFiles: Codable, Sendable, Equatable {
    public struct File: Codable, Sendable, Equatable {
        public let path: String
        public let isRead, isWritten: Bool
    }

    /// By path. A file opened twice is listed once.
    public let files: [File]
    /// Open too, but macOS has no path for them, such as deleted ones.
    public let withoutPath: Int

    init(_ opened: [File?]) {
        var files: [String: File] = [:]
        for file in opened.compactMap({ $0 }) {
            let known = files[file.path]
            files[file.path] = File(path: file.path, isRead: file.isRead || known?.isRead == true, isWritten: file.isWritten || known?.isWritten == true)
        }
        self.files = files.values.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        withoutPath = opened.count { $0 == nil }
    }
}

public struct Connection: Codable, Sendable, Hashable {
    public let isTCP: Bool
    /// "127.0.0.1:3000", or "Any" for every address.
    public let local, remote: String
    /// Nil for UDP, which has none.
    public let state: String?

    static func state(_ state: Int32) -> String {
        switch Int(state) {
        case Int(TSI_S_CLOSED): "Closed"
        case Int(TSI_S_LISTEN): "Waiting"
        case Int(TSI_S_SYN_SENT), Int(TSI_S_SYN_RECEIVED): "Connecting"
        case Int(TSI_S_ESTABLISHED): "Connected"
        default: "Closing"
        }
    }

    /// Takes the 4 or 16 bytes of the address.
    static func text(_ address: [UInt8], port: UInt16) -> String {
        guard address.contains(where: { $0 != 0 }) else { return port == 0 ? "Any" : "Any:\(port)" }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(address.count == 4 ? AF_INET : AF_INET6, address, &buffer, socklen_t(buffer.count)) != nil else { return "—" }
        let text = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        return address.count == 4 ? "\(text):\(port)" : "[\(text)]:\(port)"
    }
}

public enum Signer: Sendable, Equatable {
    case apple, appStore, nobody
    /// Its certificate comes from Apple.
    case developer(String)
    /// Signed, but not with a certificate from Apple.
    case unknown(String)
    /// The file is not what was signed.
    case mismatch

    /// "Developer ID Application: Example Inc. (AB12CD34EF)" is Example Inc.
    static func name(_ certificate: String) -> String {
        let name = certificate.split(separator: ": ", maxSplits: 1).last.map(String.init) ?? certificate
        return name.replacing(/\ \([A-Z0-9]{10}\)$/, with: "")
    }
}

enum ProcessDetailsReader {
    private static var hidden: String { Admin.isOn ? "macOS did not give it, even in admin mode" : "macOS shows this to administrators only" }

    static func read(_ row: ProcessRow) async -> ProcessDetails {
        let isYours = row.uid == getuid()
        var command = arguments(row.pid).map { Reading.value($0) }
        var started = PortReader.info(row.pid).map { Reading.value(PortReader.started($0)) }
        if command == nil || started == nil, case .value(let line) = AppTrafficReader.run(["/bin/ps", "-ww", "-o", "etime=,args=", "-p", String(row.pid)], timeout: 2),
           let (seconds, text) = parse(line) {
            started = started ?? .value(Date(timeIntervalSinceNow: -seconds))
            command = command ?? .value(text)
        }
        let opened = PortReader.descriptors(row.pid) ?? (isYours ? [] : nil)
        let admin: AdminTask.Details? = isYours ? nil : await Admin.ask(.details(pid: row.pid))
        return ProcessDetails(
            command: command ?? .unavailable("macOS did not give the command"),
            folder: (PortReader.folder(row.pid) ?? admin?.folder).map { .value($0) } ?? .unavailable(isYours ? "macOS did not give the folder" : hidden),
            started: started ?? .unavailable("macOS did not give the start time"),
            files: (opened.map { files(row.pid, $0) } ?? admin?.files).map { .value($0) } ?? .unavailable(hidden),
            connections: (opened.map { connections(row.pid, $0) } ?? admin?.connections).map { .value($0) } ?? .unavailable(hidden))
    }

    /// Only the arguments: the environment comes right after them, and it can hold passwords.
    private static func arguments(_ pid: Int32) -> String? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0 else { return nil }
        return parse(bytes.prefix(size))
    }

    /// The count, the program's path, some zeros, then each argument with a zero after it.
    static func parse(_ bytes: ArraySlice<UInt8>) -> String? {
        guard bytes.count > 4 else { return nil }
        let count = bytes.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        let rest = bytes.dropFirst(4).drop { $0 != 0 }.drop { $0 == 0 }
        guard count > 0, !rest.isEmpty else { return nil }
        return rest.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false).prefix(count)
            .map { String(decoding: $0, as: UTF8.self) }.joined(separator: " ")
    }

    /// "03-18:13:13 /sbin/launchd": days, hours, minutes and seconds since it started, then the command.
    static func parse(_ line: String) -> (seconds: Double, command: String)? {
        let parts = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let time = parts[0].split(separator: "-"), clock = time.last?.split(separator: ":").map { Double($0) } ?? []
        let days = time.count == 2 ? Double(time[0]) : 0
        guard let days, clock.count >= 2, !clock.contains(nil) else { return nil }
        return (days * 86_400 + clock.reduce(0) { $0 * 60 + ($1 ?? 0) }, parts[1].trimmingCharacters(in: .whitespaces))
    }

    static func files(_ pid: Int32, _ opened: [proc_fdinfo]) -> OpenFiles {
        OpenFiles(opened.filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) }.map { file in
            var info = vnode_fdinfowithpath()
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0 else { return nil }
            let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let flags = Int32(bitPattern: info.pfi.fi_openflags)
            return path.isEmpty ? nil : .init(path: path, isRead: flags & FREAD != 0, isWritten: flags & FWRITE != 0)
        })
    }

    static func connections(_ pid: Int32, _ opened: [proc_fdinfo]) -> [Connection] {
        let found: [Connection] = opened.filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) }.compactMap { file in
            var info = socket_fdinfo()
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, Int32(MemoryLayout<socket_fdinfo>.size)) > 0 else { return nil }
            let isTCP = info.psi.soi_kind == Int32(SOCKINFO_TCP)
            guard isTCP || info.psi.soi_kind == Int32(SOCKINFO_IN) else { return nil }
            let end = isTCP ? info.psi.soi_proto.pri_tcp.tcpsi_ini : info.psi.soi_proto.pri_in
            // Made, but not used yet.
            guard end.insi_lport != 0 || end.insi_fport != 0 else { return nil }
            let (local, remote) = PortReader.addresses(end)
            return Connection(isTCP: isTCP, local: Connection.text(local.address, port: local.port), remote: Connection.text(remote.address, port: remote.port),
                              state: isTCP ? Connection.state(info.psi.soi_proto.pri_tcp.tcpsi_state) : nil)
        }
        return Set(found).sorted { ($0.isTCP ? 0 : 1, $0.local, $0.remote, $0.state ?? "") < ($1.isTCP ? 0 : 1, $1.local, $1.remote, $1.state ?? "") }
    }

    // MARK: Signature

    // Without the first one, a check could ask Apple's servers: kSecCSNoNetworkAccess, which Swift doesn't see.
    private static let offline = SecCSFlags(rawValue: 1 << 29)
    // Resources can be thousands of files.
    private static let fileOnly = SecCSFlags(rawValue: 1 << 29 | kSecCSDoNotValidateResources)

    /// Up to 0.1 s, as it reads the program's file.
    static func signer(_ pid: Int32) async -> Reading<Signer> {
        var running: SecCode?, file: SecStaticCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &running) == errSecSuccess, let running else {
            return .unavailable("macOS could not check it")
        }
        switch SecCodeCheckValidity(running, offline, nil) {
        case errSecSuccess: break
        case errSecCSUnsigned: return .value(.nobody)
        case errSecCSStaticCodeChanged: return .unavailable("Its file was replaced since it started, as after an update")
        case errSecCSSignatureFailed: return .value(.mismatch)
        default: return .unavailable("macOS could not check it")
        }
        guard SecCodeCopyStaticCode(running, [], &file) == errSecSuccess, let file else { return .unavailable("macOS could not find its file") }
        // macOS doesn't look at the file again while it runs, so a changed one shows only here.
        return signer(file) { SecCodeCheckValidity(running, offline, $0) == errSecSuccess }
    }

    /// Of a program that may not be running.
    static func signer(file path: String) -> Reading<Signer> {
        var file: SecStaticCode?
        guard access(path, R_OK) == 0 else { return .unavailable("Only administrators can read it") }
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &file) == errSecSuccess, let file else { return .unavailable("macOS could not check its file") }
        return signer(file) { SecStaticCodeCheckValidity(file, fileOnly, $0) == errSecSuccess }
    }

    private static func signer(_ file: SecStaticCode, _ check: (SecRequirement) -> Bool) -> Reading<Signer> {
        switch SecStaticCodeCheckValidity(file, fileOnly, nil) {
        case errSecSuccess: break
        case errSecCSUnsigned: return .value(.nobody)
        case errSecCSSignatureFailed: return .value(.mismatch)
        default: return .unavailable("macOS could not check its file")
        }
        func meets(_ text: String) -> Bool {
            var requirement: SecRequirement?
            return SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess && requirement.map(check) == true
        }
        if meets("anchor apple") { return .value(.apple) }
        if meets("anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists") { return .value(.appStore) }
        var details: CFDictionary?
        guard SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess,
              let details = details as? [String: Any] else { return .unavailable("macOS could not read its signature") }
        guard let certificate = (details[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first else { return .value(.nobody) }
        let name = SecCertificateCopySubjectSummary(certificate).map { Signer.name($0 as String) } ?? "Name missing"
        return .value(meets("anchor apple generic") ? .developer(name) : .unknown(name))
    }
}

/// One details window: follows its process until it ends, then keeps what was last known.
@MainActor @Observable
public final class ProcessWatch {
    public private(set) var row: ProcessRow
    /// Nil before the first reading.
    public private(set) var details: ProcessDetails?
    public private(set) var signer: Reading<Signer>?
    public private(set) var endedAt: Date?
    /// What started it. Nil if that had already ended.
    public private(set) var launcher: ProcessRow?
    /// The last minute, since the Processes window opened.
    public private(set) var history: [HistoryPoint] = []

    public init(_ row: ProcessRow) { self.row = row }

    /// Until the window closes.
    public func follow(_ store: Store) async {
        while !Task.isCancelled, endedAt == nil {
            // Without a list, nobody knows whether it ended.
            if let rows = store.processes?.value {
                await update(rows)
                if endedAt == nil { history = store.history(of: row.id) }
            }
            try? await Task.sleep(for: .seconds(store.preferences.refresh))
        }
    }

    func update(_ rows: [ProcessRow]) async {
        guard endedAt == nil else { return }
        guard let now = rows.first(where: { $0.id == row.id && $0.change != .ended }) else { return endedAt = .now }
        let new = await ProcessDetailsReader.read(now)
        guard endedAt == nil else { return }
        // macOS hides the start time of system processes from the list, so a reused number shows only here.
        if let before = details?.started.value, let after = new.started.value, abs(after.timeIntervalSince(before)) > 2 { return endedAt = .now }
        // It can end while being read. Then the next list says so.
        if row.uid == getuid(), !ProcessControl.isRunning(now) { return }
        (row, details) = (now, new)
        launcher = rows.first { $0.pid == now.launcher && $0.pid != now.pid && $0.change != .ended }
        if signer == nil { signer = await ProcessDetailsReader.signer(now.pid) }
    }
}
