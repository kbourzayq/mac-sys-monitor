import CoreServices
import CryptoKit
import Darwin
import Foundation
import os

/// One analysis of the disk. It only reads: nothing is changed, downloaded or sent.
public final class DiskScan: Sendable {
    public struct Progress: Sendable, Equatable {
        public var files = 0
        public var isComparing = false
    }

    struct Limits {
        var listed: UInt64 = 10_000_000, old: UInt64 = 100_000_000, duplicate: UInt64 = 1_000_000
        var rebuildable: UInt64 = 50_000_000
        var listLength = 100
    }

    private let state = OSAllocatedUnfairLock(initialState: (progress: Progress(), isCancelled: false))
    private let root, home: String
    private let limits: Limits

    init(root: String = DiskSpace.volume, home: String = NSHomeDirectory(), limits: Limits = Limits()) {
        (self.root, self.home, self.limits) = (root, home, limits)
    }

    var progress: Progress { state.withLock { $0.progress } }
    func cancel() { state.withLock { $0.isCancelled = true } }
    private var isCancelled: Bool { state.withLock { $0.isCancelled } }

    /// Nil when it was cancelled.
    func run() async -> Reading<DiskAnalysis>? {
        await withCheckedContinuation { continuation in
            // A thread of its own: macOS stops it while it asks the user for access, and the two policies below are per thread.
            let thread = Thread { continuation.resume(returning: self.analyse()) }
            thread.qualityOfService = .utility
            thread.stackSize = 4 << 20
            thread.start()
        }
    }

    private func analyse() -> Reading<DiskAnalysis>? {
        // Never download files that are only in iCloud, and don't count our own reading as "opened".
        guard setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0,
              setiopolicy_np(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_SCOPE_THREAD, IOPOL_ATIME_UPDATES_OFF) == 0
        else { return .unavailable("macOS did not allow a read-only analysis") }

        guard var walk = walk() else { return isCancelled ? nil : .unavailable("macOS did not open the disk") }
        state.withLock { $0.progress.isComparing = true }
        let duplicates = duplicates(in: walk.candidates)
        let yearAgo = Date.now.addingTimeInterval(-365 * 86_400)
        // macOS doesn't always note a file as read, so Spotlight's record of when it was opened counts too.
        let old = walk.old.map { file in
            DiskFile(path: file.path, bytes: file.bytes, lastUsed: max(file.lastUsed, Self.lastOpened(file.path) ?? .distantPast), kind: file.kind)
        }.filter { $0.lastUsed < yearAgo }
        if isCancelled { return nil }

        let known = DiskKind.allCases.filter { $0 != .other }
        var kinds = Dictionary(uniqueKeysWithValues: known.map { ($0, Reading.value(walk.kinds[$0] ?? 0)) })
        let measured = known.reduce(UInt64(0)) { $0 + (walk.kinds[$1] ?? 0) }
        kinds[.other] = switch Reading({ () throws(ReadError) in try DiskSpace.read() }) {
        case .unavailable(let reason): .unavailable(reason)
        // shortcut: copies that share their space are counted in full; look up their clone id if totals are often off.
        case .value(let space): space.used >= measured ? .value(space.used - measured) : .unavailable("Some files share their space, so the rest can't be worked out")
        }
        walk.large.sort { $0.bytes > $1.bytes }
        let oldFiles = Array(old.sorted { $0.bytes > $1.bytes }.prefix(limits.listLength))
        let copies = Array(duplicates.sorted { $0.savings > $1.savings }.prefix(limits.listLength))
        return .value(DiskAnalysis(
            date: .now, root: walk.root, home: home.split(separator: "/").map(String.init), kinds: kinds,
            largeFiles: Array(walk.large.prefix(limits.listLength)),
            oldFiles: oldFiles, duplicates: copies, cleanup: cleanup(walk, oldFiles, copies),
            blockedFolders: walk.blocked))
    }

    // MARK: Cleanup

    /// Where to find it for real: the volume's own paths also work without its name.
    private func url(_ path: String) -> URL { URL(fileURLWithPath: root == DiskSpace.volume ? path : root + path) }

    private func cleanup(_ walk: Walk, _ old: [DiskFile], _ duplicates: [DuplicateFiles]) -> [CleanupItem] {
        var items = walk.rebuildable.compactMap { found in
            FileIdentity(url(found.path)).map {
                CleanupItem(path: found.path, reason: found.rule.reason, bytes: found.bytes, title: found.rule.title, owner: found.rule.owner, identity: $0)
            }
        }
        // A project can need its files, however old or alike they are.
        func isInProject(_ path: String) -> Bool { walk.repositories.contains { path.hasPrefix($0 + "/") } }
        // Listing a file as old and also as the copy to keep could cost the user both.
        let copies = Set(duplicates.flatMap(\.paths))
        for file in old where file.kind == .files && !copies.contains(file.path) && !isInProject(file.path) {
            guard let identity = FileIdentity(url(file.path)) else { continue }
            items.append(CleanupItem(path: file.path, reason: .oldFile(lastUsed: file.lastUsed), bytes: file.bytes, identity: identity))
        }
        for group in duplicates where group.bytes >= limits.listed {
            guard let kept = FileIdentity(url(group.kept)) else { continue }
            for path in group.extras where !isInProject(path) {
                guard let identity = FileIdentity(url(path)) else { continue }
                items.append(CleanupItem(path: path, reason: .extraCopy(kept: group.kept), bytes: group.bytes, identity: identity, kept: kept))
            }
        }
        return items.sorted { $0.bytes > $1.bytes }
    }

    // MARK: Walking the folders

    private struct Candidate {
        let path: String
        let length, bytes: UInt64
    }

    private struct Walk {
        var root = DiskItem(name: "", bytes: 0, isFolder: true, children: [])
        var kinds: [DiskKind: UInt64] = [:]
        var large: [DiskFile] = [], old: [DiskFile] = []
        var candidates: [Candidate] = []
        var blocked = 0
        var rebuildable: [(path: String, rule: CleanupRules.Rule, bytes: UInt64)] = []
        var repositories: [String] = []
    }

    /// A folder like node_modules, waiting to know when its project was last used.
    private struct BuildFolder {
        let path: String
        let bytes: UInt64
        var projectUsed: Int?
    }

    private struct Folder {
        let name: String
        let kind: DiskKind
        /// Its contents belong together, like an app's, so they aren't suggested one by one.
        let isClosed: Bool
        let path: String
        var rule: CleanupRules.Rule?
        var isProjectBuild = false
        var bytes: UInt64 = 0
        var children: [DiskItem] = []
        /// When a file inside last changed, without what a build makes.
        var changed = 0
        var isRepository = false
        var buildFolders: [BuildFolder] = []
    }

    /// These look like one file in Finder.
    private static let packages: Set<String> = ["app", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "logicx", "band",
                                                "bundle", "framework", "sparsebundle", "xcodeproj", "xcarchive", "pages", "numbers", "key", "rtfd", "backupdb"]
    private static let developerFolders: Set<String> = ["node_modules", "DerivedData", ".build", ".git"]

    private func walk() -> Walk? {
        guard let path = strdup(root) else { return nil }
        defer { free(path) }
        var paths: [UnsafeMutablePointer<CChar>?] = [path, nil]
        guard let tree = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return nil }
        defer { fts_close(tree) }

        let places: [String: DiskKind] = [
            "/Applications": .apps, "\(home)/Applications": .apps, home: .files, "/Library": .appData, "\(home)/Library": .appData,
            "/Library/Developer": .developer, "\(home)/Library/Developer": .developer, "/opt": .developer, "/usr/local": .developer,
        ]
        var walk = Walk(), folders: [Folder] = [], linked: Set<UInt64> = [], files = 0
        let quarterAgo = time(nil) - 90 * 86_400

        func closeFolders(downTo level: Int) {
            while folders.count > level, let folder = folders.popLast() {
                let item = DiskItem(name: folder.name, bytes: folder.bytes, isFolder: !folder.isClosed || folder.name == ".Trash",
                                    children: folder.isClosed ? [] : folder.children.sorted { $0.bytes > $1.bytes })
                guard let parent = folders.last else { walk.root = item; return }
                let last = folders.count - 1
                folders[last].bytes += item.bytes
                if !folder.isProjectBuild { folders[last].changed = max(parent.changed, folder.changed) }
                if item.bytes >= limits.rebuildable {
                    if let rule = folder.rule { walk.rebuildable.append((folder.path, rule, item.bytes)) }
                    if folder.isProjectBuild { folders[last].buildFolders.append(BuildFolder(path: folder.path, bytes: item.bytes)) }
                }
                // A project is the whole repository, or without one, the folder around the build folder.
                for var build in folder.buildFolders {
                    build.projectUsed = folder.isRepository ? folder.changed : build.projectUsed ?? folder.changed
                    if !folder.isRepository, parent.kind == .files { folders[last].buildFolders.append(build); continue }
                    let used = build.projectUsed ?? 0
                    if used < quarterAgo {
                        let rule = CleanupRules.Rule(reason: .oldProject(lastUsed: Date(timeIntervalSince1970: Double(used))))
                        walk.rebuildable.append((build.path, rule, build.bytes))
                    }
                }
                if item.bytes >= limits.listed { folders[folders.count - 1].children.append(item) }
            }
        }

        while let entry = fts_read(tree) {
            let type = Int32(entry.pointee.fts_info)
            closeFolders(downTo: Int(entry.pointee.fts_level))
            var path: String { String(String(cString: entry.pointee.fts_path).dropFirst(root.count)) }
            switch type {
            case FTS_D:
                let path = path, name = path.split(separator: "/").last.map(String.init) ?? "", parent = folders.last
                let isInHome = parent != nil && path == "\(home)/\(name)"
                var kind = places[path] ?? parent?.kind ?? .other
                // Tools keep their data in hidden folders.
                if isInHome, name.hasPrefix("."), name != ".Trash" { kind = .developer }
                if kind == .files, Self.developerFolders.contains(name) { kind = .developer }
                if name == ".git", !folders.isEmpty {
                    folders[folders.count - 1].isRepository = true
                    walk.repositories.append(folders[folders.count - 1].path)
                }
                var isProjectBuild = false
                if parent?.kind == .files, parent?.isClosed == false, let source = CleanupRules.projectFolders[name],
                   access("\(root)\(parent?.path ?? "")/\(source)", F_OK) == 0 { (isProjectBuild, kind) = (true, .developer) }
                let rule = path.hasPrefix(home + "/") ? CleanupRules.rule(for: path.dropFirst(home.count + 1)) : nil
                let isPackage = name.split(separator: ".").count > 1 && Self.packages.contains(name.split(separator: ".").last?.lowercased() ?? "")
                folders.append(Folder(name: name, kind: kind, isClosed: parent?.isClosed == true || isPackage || (isInHome && name == ".Trash"),
                                      path: path, rule: rule, isProjectBuild: isProjectBuild))
            case FTS_NS where folders.isEmpty, FTS_DNR where folders.isEmpty: return nil // The disk itself.
            case FTS_DNR where entry.pointee.fts_errno == EPERM:
                // Any other error is a system folder that only an administrator can read, which giving access won't change.
                walk.blocked += 1
            case FTS_F:
                files += 1
                if files.isMultiple(of: 2_000) {
                    if isCancelled { return nil }
                    state.withLock { [files] in $0.progress.files = files }
                }
                guard let folder = folders.last, let info = entry.pointee.fts_statp?.pointee else { continue }
                folders[folders.count - 1].changed = max(folder.changed, info.st_mtimespec.tv_sec)
                // A file with several names takes its space once.
                if info.st_nlink > 1, !linked.insert(info.st_ino).inserted { continue }
                let bytes = UInt64(max(0, info.st_blocks)) * 512, length = UInt64(max(0, info.st_size))
                folders[folders.count - 1].bytes += bytes
                walk.kinds[folder.kind, default: 0] += bytes
                guard !folder.isClosed else { continue }
                if folder.kind == .files, bytes >= limits.duplicate { walk.candidates.append(Candidate(path: path, length: length, bytes: bytes)) }
                guard bytes >= limits.listed else { continue }
                let path = path
                folders[folders.count - 1].children.append(DiskItem(name: path.split(separator: "/").last.map(String.init) ?? "", bytes: bytes, isFolder: false, children: []))
                let lastUsed = max(info.st_atimespec.tv_sec, info.st_mtimespec.tv_sec, info.st_birthtimespec.tv_sec)
                let file = DiskFile(path: path, bytes: bytes, lastUsed: Date(timeIntervalSince1970: Double(lastUsed)), kind: folder.kind)
                walk.large.append(file)
                if folder.kind == .files || folder.kind == .developer, bytes >= limits.old, lastUsed < time(nil) - 365 * 86_400 { walk.old.append(file) }
            default: break
            }
        }
        closeFolders(downTo: 0)
        state.withLock { [files] in $0.progress.files = files }
        return isCancelled ? nil : walk
    }

    private static func lastOpened(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, "kMDItemLastUsedDate" as CFString) as? Date
    }

    // MARK: Duplicates

    private func duplicates(in files: [Candidate]) -> [DuplicateFiles] {
        var found: [DuplicateFiles] = []
        for sameLength in Dictionary(grouping: files, by: \.length).values where sameLength.count > 1 {
            // The first part is enough to tell most files apart without reading them whole.
            for sameStart in groups(sameLength, by: { digest($0.path, upTo: 1 << 16) }) {
                for same in groups(sameStart, by: { digest($0.path, upTo: .max) }) {
                    if isCancelled { return [] }
                    // Copies made in Finder can share their space: removing one of those frees nothing.
                    let shared = Dictionary(grouping: same.map(\.path)) { Self.cloneID(root + $0) }
                    let separate = shared.filter { $0.key != nil }
                    guard separate.count > 1, let bytes = same.map(\.bytes).min(), let kept = separate.values.joined().min(by: isBetterToKeep) else { continue }
                    let extras = separate.values.filter { $0.count == 1 && $0 != [kept] }.joined().sorted()
                    found.append(DuplicateFiles(paths: same.map(\.path).sorted(), savings: bytes * UInt64(separate.count - 1), kept: kept, extras: extras, bytes: bytes))
                }
            }
        }
        return found
    }

    /// Downloads and the Desktop collect leftovers, so a copy elsewhere is the better one.
    private func isBetterToKeep(_ a: String, _ b: String) -> Bool {
        func rank(_ path: String) -> (Int, Int, String) {
            (["Downloads", "Desktop"].contains { path.hasPrefix("\(home)/\($0)/") } ? 1 : 0, path.count, path)
        }
        return rank(a) < rank(b)
    }

    private func groups(_ files: [Candidate], by key: (Candidate) -> SHA256Digest?) -> [[Candidate]] {
        var groups: [SHA256Digest: [Candidate]] = [:]
        // A file that can't be read is left out, not guessed.
        for file in files { if let key = key(file) { groups[key, default: []].append(file) } }
        return groups.values.filter { $0.count > 1 }
    }

    private func digest(_ path: String, upTo limit: Int) -> SHA256Digest? {
        let file = open(root + path, O_RDONLY | O_NOFOLLOW)
        guard file >= 0 else { return nil }
        defer { close(file) }
        _ = fcntl(file, F_NOCACHE, 1) // Big files must not push everything else out of memory.
        var hash = SHA256(), left = limit
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: min(limit, 1 << 22), alignment: 4096)
        defer { buffer.deallocate() }
        while left > 0 {
            if isCancelled { return nil }
            let count = read(file, buffer.baseAddress, min(left, buffer.count))
            guard count >= 0 else { return nil }
            if count == 0 { break }
            hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[..<count]))
            left -= count
        }
        return hash.finalize()
    }

    private static func cloneID(_ path: String) -> UInt64? {
        var list = attrlist()
        list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_CLONEID)
        var bytes = [UInt8](repeating: 0, count: 16)
        guard getattrlist(path, &list, &bytes, bytes.count, UInt32(FSOPT_ATTR_CMN_EXTENDED)) == 0 else { return nil }
        return bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self) }
    }
}
