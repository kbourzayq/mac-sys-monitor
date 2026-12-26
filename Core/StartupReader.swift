import Darwin
import Foundation
import Security
import ServiceManagement

/// Something that starts by itself.
public struct StartupItem: Sendable, Equatable, Identifiable {
    public enum Now: Sendable, Equatable {
        case running(Int32), notRunning, missing
        case unknown(String)
    }

    /// The file that makes it start, or the app itself.
    public let file: String
    public let name: String
    /// Empty when its file names none.
    public let program: String
    /// "When you log in" or "Every hour".
    public let starts: String
    public internal(set) var now: Now
    public let user: String
    /// Part of macOS.
    public let isApple: Bool
    public internal(set) var signer: Reading<Signer>

    public var id: String { file }
}

public struct StartupList: Sendable, Equatable {
    public let items: [StartupItem]
    /// Why some can be missing or incomplete.
    public let problems: [String]
}

/// Keeps what doesn't change between two readings: Apple's 900 files and the signatures.
public actor StartupReader {
    struct Job: Sendable, Equatable {
        let file, label, name, program, starts, user: String
        let isDaemon, isApple, isOffInFile: Bool
        /// It runs a shell or another tool of macOS, so that tool's signature says nothing about it.
        let tool: String?
    }

    /// What launchd says.
    struct Services: Sendable, Equatable {
        /// 0 when it isn't running.
        var pids: [String: Int32] = [:]
        var isOn: [String: Bool] = [:]
    }

    private var apple: [Job]?
    private var signers: [String: Reading<Signer>] = [:]
    private let me = getpwuid(getuid()).map { String(cString: $0.pointee.pw_name) } ?? String(getuid())

    public init() {}

    public func read() -> StartupList {
        var problems: [String] = [], jobs: [Job] = []
        let home = NSHomeDirectory(), domain = "gui/\(getuid())"
        for (folder, isDaemon) in [("\(home)/Library/LaunchAgents", false), ("/Library/LaunchAgents", false), ("/Library/LaunchDaemons", true)] {
            let (found, broken) = self.jobs(in: folder, isDaemon: isDaemon, isApple: false)
            jobs += found
            if broken > 0 { problems.append(broken == 1 ? "1 startup file could not be read" : "\(broken) startup files could not be read") }
        }
        if apple == nil {
            apple = self.jobs(in: "/System/Library/LaunchAgents", isDaemon: false, isApple: true).found + self.jobs(in: "/System/Library/LaunchDaemons", isDaemon: true, isApple: true).found
        }

        let agents = services(domain, extra: "user/\(getuid())"), daemons = services("system")
        if agents == nil || daemons == nil { problems.append("macOS did not say what is running") }
        var items = (jobs + (apple ?? [])).map { job in item(job, job.isDaemon ? daemons : agents, isInApp: false) }
        // An app can hold helpers that it never switched on.
        items += helpers().filter { job in agents.map { $0.pids[job.label] != nil || $0.isOn[job.label] != nil } ?? false }.map { item($0, agents, isInApp: true) }

        if let login = Self.loginList() {
            items += login.map { app in loginItem(app.path, app.name) }
        } else {
            problems.append("macOS did not give the login list, so items can be missing")
        }
        // A login list can hold the same app twice.
        var seen = Set<String>()
        return StartupList(items: items.filter { seen.insert($0.id).inserted }, problems: problems)
    }

    // MARK: Files

    private func jobs(in folder: String, isDaemon: Bool, isApple: Bool) -> (found: [Job], broken: Int) {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".plist") }.map { "\(folder)/\($0)" }
        let found = files.compactMap { file in Self.plist(file).flatMap { Self.job($0, file: file, isDaemon: isDaemon, isApple: isApple, me: me) } }
        return (found, files.count - found.count)
    }

    private static func plist(_ file: String) -> [String: Any]? {
        FileManager.default.contents(atPath: file).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
    }

    static func job(_ plist: [String: Any], file: String, isDaemon: Bool, isApple: Bool, me: String, app: String? = nil) -> Job? {
        guard let label = plist["Label"] as? String else { return nil }
        let program = (plist["BundleProgram"] as? String).flatMap { path in app.map { "\($0)/\(path)" } }
            ?? plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first ?? ""
        let isTool = !isApple && ["/bin/", "/sbin/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/"].contains(where: program.hasPrefix)
        let file = (path: file, name: (program as NSString).lastPathComponent)
        return Job(file: file.path, label: label, name: isTool || file.name.isEmpty ? label : appName(program) ?? file.name, program: program,
                   starts: starts(plist, isDaemon: isDaemon), user: isDaemon ? plist["UserName"] as? String ?? "root" : me,
                   isDaemon: isDaemon, isApple: isApple, isOffInFile: plist["Disabled"] as? Bool ?? false, tool: isTool ? file.name : nil)
    }

    /// Of an app's own program. A helper beside it keeps its own name.
    private static func appName(_ program: String) -> String? {
        guard let end = program.range(of: ".app/Contents/MacOS/", options: .backwards) else { return nil }
        return (program[..<end.lowerBound] as NSString).lastPathComponent
    }

    static func starts(_ plist: [String: Any], isDaemon: Bool) -> String {
        var when: [String] = []
        let isKept = plist["KeepAlive"] as? Bool ?? false
        if isKept || plist["RunAtLoad"] as? Bool == true { when.append((isDaemon ? "when the Mac starts" : "when you log in") + (isKept ? ", kept on" : "")) }
        if let seconds = plist["StartInterval"] as? Int, seconds > 0 { when.append(every(seconds)) }
        if plist["StartCalendarInterval"] != nil { when.append("at set times") }
        if plist["WatchPaths"] != nil || plist["QueueDirectories"] != nil { when.append("when a file changes") }
        if plist["StartOnMount"] as? Bool == true { when.append("when a disk is connected") }
        let text = when.isEmpty ? "when needed" : when.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func every(_ seconds: Int) -> String {
        switch seconds {
        case 86_400: "every day"
        case 3_600: "every hour"
        case 60: "every minute"
        case ..<120: "every \(seconds) s"
        default: "every \(Format.duration(seconds / 60))"
        }
    }

    /// Those an app brings along, inside it.
    private func helpers() -> [Job] {
        let files = FileManager.default
        let apps = ["/Applications", "/Applications/Utilities", "\(NSHomeDirectory())/Applications"].flatMap { folder in
            ((try? files.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { "\(folder)/\($0)" }
        }
        return apps.flatMap { app -> [Job] in
            func inside(_ kind: String) -> [String] { ((try? files.contentsOfDirectory(atPath: "\(app)/Contents/Library/\(kind)")) ?? []).map { "\(app)/Contents/Library/\(kind)/\($0)" } }
            // shortcut: daemons inside apps are left out, none was found to test with; add them with the system's services.
            return inside("LoginItems").compactMap { helper in
                guard let bundle = Bundle(path: helper), let id = bundle.bundleIdentifier, let program = bundle.executablePath else { return nil }
                return Job(file: helper, label: id, name: ((helper as NSString).lastPathComponent as NSString).deletingPathExtension, program: program, starts: "When you log in",
                           user: me, isDaemon: false, isApple: false, isOffInFile: false, tool: nil)
            } + inside("LaunchAgents").compactMap { file in Self.plist(file).flatMap { Self.job($0, file: file, isDaemon: false, isApple: false, me: me, app: app) } }
        }
    }

    // MARK: State

    private func item(_ job: Job, _ services: Services?, isInApp: Bool) -> StartupItem {
        // The user can switch it off in System Settings, launchd can be told to, or its own file says so.
        let isOff = services?.isOn[job.label].map { !$0 } ?? (job.isOffInFile || isInApp && services?.pids[job.label] == nil)
            || !job.isApple && !isInApp && SMAppService.statusForLegacyPlist(at: URL(fileURLWithPath: job.file)) == .requiresApproval
        let pid = services?.pids[job.label] ?? 0
        let now: StartupItem.Now = pid > 0 ? .running(pid) : Self.isMissing(job.program) ? .missing : services == nil ? .unknown("macOS did not say what is running") : .notRunning
        return StartupItem(file: job.file, name: job.name, program: job.program, starts: isOff ? "Turned off" : job.starts, now: now, user: job.user, isApple: job.isApple,
                           signer: signer(job, now))
    }

    private func loginItem(_ path: String?, _ name: String) -> StartupItem {
        let program = path.flatMap { Bundle(path: $0)?.executablePath } ?? path ?? ""
        let pid = program.isEmpty ? nil : pids[program]
        let now: StartupItem.Now = pid.map { .running($0) } ?? (path == nil || Self.isMissing(program) ? .missing : .notRunning)
        return StartupItem(file: path ?? name, name: name, program: program, starts: "When you log in", now: now, user: me, isApple: false, signer: signer(program, now))
    }

    /// Running programs, by their file.
    private var pids: [String: Int32] {
        var pids = [pid_t](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 100)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Dictionary(pids.prefix(Int(max(0, count))).compactMap { pid in AppOwner.path(pid).map { ($0, pid) } }, uniquingKeysWith: { min($0, $1) })
    }

    /// Only when macOS says so: a folder that can't be opened proves nothing.
    static func isMissing(_ program: String) -> Bool {
        var info = stat()
        return program.hasPrefix("/") && stat(program, &info) != 0 && errno == ENOENT
    }

    private func signer(_ job: Job, _ now: StartupItem.Now) -> Reading<Signer> {
        if let tool = job.tool { return .unavailable("It runs a command with \(tool)") }
        // Nobody else can write on the disk of macOS.
        if job.isApple, ["/System/", "/usr/libexec/", "/usr/bin/", "/usr/sbin/", "/bin/", "/sbin/"].contains(where: job.program.hasPrefix) { return .value(.apple) }
        return signer(job.program, now)
    }

    private func signer(_ program: String, _ now: StartupItem.Now) -> Reading<Signer> {
        if now == .missing || program.isEmpty { return .unavailable("No program to check") }
        var info = stat()
        // Checked again once the file changes.
        let key = stat(program, &info) == 0 ? "\(program) \(info.st_ino) \(info.st_mtimespec.tv_sec) \(info.st_size)" : program
        if let known = signers[key] { return known }
        let signer = ProcessDetailsReader.signer(file: program)
        signers[key] = signer
        return signer
    }

    /// Nil when launchd doesn't answer.
    private func services(_ domain: String, extra: String? = nil) -> Services? {
        guard case .value(let state) = AppTrafficReader.run(["/bin/launchctl", "print", domain], timeout: 5),
              case .value(let switches) = AppTrafficReader.run(["/bin/launchctl", "print-disabled", domain], timeout: 5) else { return nil }
        var services = Self.parse(state, switches)
        // Background agents live beside the login session.
        if let extra, case .value(let more) = AppTrafficReader.run(["/bin/launchctl", "print", extra], timeout: 5) {
            services.pids.merge(Self.parse(more, "").pids) { max($0, $1) }
        }
        return services
    }

    /// Lines such as "  1052  -  com.example.sync" in "services = {", and `"com.example.sync" => disabled`.
    static func parse(_ state: String, _ switches: String) -> Services {
        var services = Services()
        if let start = state.range(of: "\n\tservices = {\n"), let end = state[start.upperBound...].range(of: "\n\t}") {
            for line in state[start.upperBound..<end.lowerBound].split(separator: "\n") {
                let fields = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
                if fields.count == 3, let pid = Int32(fields[0]) { services.pids[fields[2].trimmingCharacters(in: .whitespaces)] = pid }
            }
        }
        for line in switches.split(separator: "\n") {
            let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
            if parts.count == 3, parts[2].contains("=>") { services.isOn[String(parts[1])] = !(parts[2].contains("disabled") || parts[2].contains("true")) }
        }
        return services
    }

    // MARK: Login list

    /// "Open at Login" in System Settings. macOS has no newer way to read it, so its old one is looked up by name: nil once that is gone.
    private static func loginList() -> [(path: String?, name: String)]? {
        typealias Create = @convention(c) (CFAllocator?, CFString, CFTypeRef?) -> Unmanaged<CFTypeRef>?
        typealias Snapshot = @convention(c) (CFTypeRef, UnsafeMutablePointer<UInt32>) -> Unmanaged<CFArray>?
        typealias Address = @convention(c) (CFTypeRef, UInt32, UnsafeMutableRawPointer?) -> Unmanaged<CFURL>?
        typealias Name = @convention(c) (CFTypeRef) -> Unmanaged<CFString>?
        guard let library = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY),
              let create = dlsym(library, "LSSharedFileListCreate"), let snapshot = dlsym(library, "LSSharedFileListCopySnapshot"),
              let address = dlsym(library, "LSSharedFileListItemCopyResolvedURL"), let name = dlsym(library, "LSSharedFileListItemCopyDisplayName"),
              let kind = dlsym(library, "kLSSharedFileListSessionLoginItems") else { return nil }
        var seed: UInt32 = 0
        guard let list = unsafeBitCast(create, to: Create.self)(nil, kind.load(as: CFString.self), nil)?.takeRetainedValue(),
              let items = unsafeBitCast(snapshot, to: Snapshot.self)(list, &seed)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        return items.map { item in
            // 3: never ask the user, never connect a disk.
            let url = unsafeBitCast(address, to: Address.self)(item, 3, nil)?.takeRetainedValue() as URL?
            let shown = unsafeBitCast(name, to: Name.self)(item)?.takeRetainedValue() as String?
            let fallback = url.map { $0.deletingPathExtension().lastPathComponent } ?? "Name missing"
            return (url?.path, shown.map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 } ?? fallback)
        }
    }
}
