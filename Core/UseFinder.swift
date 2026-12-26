import Darwin
import Foundation

/// One way in which a process uses what was looked for.
public struct ProcessUse: Codable, Sendable, Equatable, Identifiable {
    public let id: Int
    public let pid: Int32
    public let how: String
}

public enum UseFinder {
    public enum Target: Sendable, Equatable {
        case path(String, isFolder: Bool)
        case port(UInt16)
        case missing

        /// "3000" or ":3000" is a port, anything else a path.
        public init(_ text: String) {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let number = text.hasPrefix(":") ? text.dropFirst() : text[...]
            if !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }) {
                self = UInt16(number).flatMap { $0 > 0 ? .port($0) : nil } ?? .missing
                return
            }
            // macOS names files by their real place: /tmp is a link to /private/tmp.
            let path = (text as NSString).expandingTildeInPath
            guard path.hasPrefix("/"), let real = realpath(path, nil) else { self = .missing; return }
            defer { free(real) }
            var info = stat()
            guard stat(real, &info) == 0 else { self = .missing; return }
            self = .path(String(cString: real), isFolder: info.st_mode & S_IFMT == S_IFDIR)
        }
    }

    public static func find(_ target: Target) async -> Reading<[ProcessUse]> {
        let found: [(Int32, String)]
        switch target {
        case .missing: found = []
        case .path(let path, let isFolder):
            let mine = files(path, isFolder) { ProcessReader.info($0)?.pbsi_uid == getuid() }
            guard Admin.isOn else { found = mine; break }
            guard let others: [ProcessUse] = await Admin.ask(.uses(path: path, isFolder: isFolder), timeout: 30) else { return .unavailable("Admin mode did not answer") }
            found = mine + others.map { ($0.pid, $0.how) }
        case .port(let port):
            // Not `netstat`: it answers nothing when an app like this one starts it.
            switch AppTrafficReader.run(["/usr/bin/nettop", "-L", "1", "-n", "-x", "-J", "state"], timeout: 5) {
            case .value(let lines): found = ports(lines, port)
            case .unavailable(let reason): return .unavailable(reason)
            }
        }
        return .value(found.enumerated().map { ProcessUse(id: $0.offset, pid: $0.element.0, how: $0.element.1) })
    }

    // MARK: Ports

    /// A line for each process, "node.3977,,", then one for each of its connections, "tcp4 127.0.0.1:3000<->*:*,Listen,".
    static func ports(_ lines: String, _ port: UInt16) -> [(Int32, String)] {
        var found: [(Int32, String)] = [], owner: Int32?
        for line in lines.split(separator: "\n") {
            let ends = line.prefix { $0 != "," }.split(separator: "<->")
            guard ends.count == 2, let space = ends[0].firstIndex(of: " "), Calculator.connectionKinds.contains(ends[0][..<space]) else {
                // The name can hold dots and commas, so the number is what follows the last dot.
                owner = line.lastIndex(of: ".").flatMap { Int32(line[$0...].dropFirst().prefix { $0.isNumber }) }
                continue
            }
            let isIPv6 = ends[0][..<space].hasSuffix("6"), local = end(ends[0][space...].dropFirst(), isIPv6), remote = end(ends[1], isIPv6)
            guard let owner, local.port == String(port) else { continue }
            let kind = ends[0][..<space].dropLast().uppercased()
            let how = remote.port == nil ? "Waits on \(local.text) (\(kind))" : "Connected from \(local.text) to \(remote.text) (\(kind))"
            // The same for IPv4 and IPv6, or on two networks, is one line.
            if !found.contains(where: { $0 == (owner, how) }) { found.append((owner, how)) }
        }
        return found
    }

    /// "127.0.0.1:3000", "::1.3000", "*:3000" or "*:*", written as in the details window.
    private static func end(_ text: Substring, _ isIPv6: Bool) -> (text: String, port: String?) {
        guard let split = text.lastIndex(of: isIPv6 ? "." : ":") else { return ("Any", nil) }
        let host = text[..<split], port = String(text[split...].dropFirst())
        if port == "*" { return ("Any", nil) }
        return ("\(host == "*" ? "Any" : isIPv6 ? "[\(host)]" : String(host)):\(port)", port)
    }

    // MARK: Files

    static func isInside(_ path: String, _ target: String) -> Bool { path == target || path.hasPrefix(target == "/" ? "/" : target + "/") }

    /// macOS hides the files of other users' processes, except from the admin helper.
    static func files(_ target: String, _ isFolder: Bool, of isWanted: (Int32) -> Bool) -> [(Int32, String)] {
        AppOwner.allPids().filter(isWanted).flatMap { pid -> [(Int32, String)] in
            guard let descriptors = PortReader.descriptors(pid) else { return [] }
            let open = ProcessDetailsReader.files(pid, descriptors).files.filter { isInside($0.path, target) }
            let program = AppOwner.path(pid) ?? "", runs = isInside(program, target)
            let mapped = mappedFiles(pid).subtracting(open.map(\.path) + [program]).filter { isInside($0, target) }
            var how: [String] = []
            if !open.isEmpty { how.append(isFolder ? opened(open, in: target) : "Has it open for \(open[0].isWritten ? open[0].isRead ? "reading and writing" : "writing" : "reading")") }
            if isFolder, PortReader.folder(pid).map({ isInside($0, target) }) == true { how.append("Works in this folder") }
            if runs { how.append(isFolder ? "Runs from it" : "Runs it") }
            if !mapped.isEmpty { how.append(isFolder ? "Has \(files(mapped.count)) from it in memory" : "Has it in memory") }
            return how.map { (pid, $0) }
        }
    }

    static func opened(_ files: [OpenFiles.File], in folder: String) -> String {
        let inside = files.filter { $0.path != folder }, written = inside.count(where: \.isWritten)
        if inside.isEmpty { return "Has the folder itself open" }
        return "Has \(Self.files(inside.count)) open in it" + (written == 0 ? "" : ", \(written) for writing")
    }

    private static func files(_ count: Int) -> String { count == 1 ? "1 file" : "\(count) files" }

    /// Libraries and other files a process has in memory, often closed since.
    private static func mappedFiles(_ pid: Int32) -> Set<String> {
        var paths: Set<String> = [], address: UInt64 = 0
        while true {
            var region = proc_regionwithpathinfo()
            // PROC_PIDREGIONPATHINFO2, which Swift doesn't see: skips memory without a file.
            guard proc_pidinfo(pid, 22, address, &region, Int32(MemoryLayout<proc_regionwithpathinfo>.size)) > 0 else { return paths }
            let path = withUnsafeBytes(of: region.prp_vip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if !path.isEmpty { paths.insert(path) }
            let next = region.prp_prinfo.pri_address + region.prp_prinfo.pri_size
            guard next > address else { return paths }
            address = next
        }
    }
}
