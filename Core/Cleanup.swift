import Darwin
import Foundation

/// Enough to tell that something is still what the analysis saw.
struct FileIdentity: Sendable, Equatable {
    let url: URL
    let inode: UInt64
    let size: Int64
    let changed: Int
    let isFolder: Bool

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let type = info.st_mode & S_IFMT
        guard type == S_IFDIR || type == S_IFREG else { return nil }
        self.url = url
        (inode, size, changed, isFolder) = (info.st_ino, info.st_size, info.st_mtimespec.tv_sec, type == S_IFDIR)
    }

    var isUnchanged: Bool { FileIdentity(url) == self }
    /// Caches change all the time, so for them it only has to be the same folder.
    var isSameFolder: Bool { FileIdentity(url).map { $0.isFolder && isFolder && $0.inode == inode } ?? false }
}

public struct RunningApp: Sendable, Equatable {
    public let id, name: String

    public init(id: String, name: String) { (self.id, self.name) = (id, name) }
}

/// Something the user may choose to move to the Trash.
public struct CleanupItem: Sendable, Equatable, Identifiable {
    public enum Reason: Sendable, Equatable {
        case appCache, download, buildFiles
        case oldProject(lastUsed: Date)
        case oldFile(lastUsed: Date)
        case extraCopy(kept: String)
    }

    public let path: String
    public let reason: Reason
    public let bytes: UInt64
    /// A name people know, when the folder's own name isn't one.
    public var title: String?
    /// The app that uses it: its identifier, or part of it.
    public var owner: String?
    let identity: FileIdentity
    /// For an extra copy: the one that stays.
    var kept: FileIdentity?

    public var id: String { path }
    public var url: URL { identity.url }
    public var isUserFile: Bool {
        switch reason {
        case .oldFile, .extraCopy: true
        case .appCache, .download, .buildFiles, .oldProject: false
        }
    }

    public func isInUse(by apps: [RunningApp]) -> Bool {
        guard let owner = owner?.lowercased() else { return false }
        return apps.contains { app in
            let id = app.id.lowercased()
            return id == owner || owner.hasPrefix(id + ".") || id.hasPrefix(owner + ".")
                || id.split(separator: ".").contains(Substring(owner)) || app.name.lowercased() == owner
        }
    }
}

public struct TrashedItem: Sendable {
    public let item: CleanupItem
    let place: URL
}

public struct CleanupProblem: Sendable, Equatable {
    public let item: CleanupItem
    public let reason: String
}

/// The only code that moves files. It never deletes and never overwrites.
enum Cleaner {
    static func trash(_ item: CleanupItem, running: [RunningApp]) throws(ReadError) -> TrashedItem {
        if item.isInUse(by: running) { throw ReadError("its app is open") }
        let isSame = switch item.reason {
        case .appCache, .download, .buildFiles: item.identity.isSameFolder
        case .oldProject, .oldFile, .extraCopy: item.identity.isUnchanged
        }
        guard isSame else { throw ReadError("it has changed since the analysis") }
        if case .extraCopy = item.reason, item.kept?.isUnchanged != true { throw ReadError("the copy to keep has changed since the analysis") }
        var place: NSURL?
        do { try FileManager.default.trashItem(at: item.url, resultingItemURL: &place) } catch { throw ReadError("macOS refused to move it") }
        guard let place = place as URL? else { throw ReadError("it was moved, but macOS did not say where: look in the Trash") }
        return TrashedItem(item: item, place: place)
    }

    static func putBack(_ trashed: TrashedItem) throws(ReadError) {
        // Apps make a new cache as soon as they need one. moveItem never replaces it.
        if FileIdentity(trashed.item.url) != nil { throw ReadError("there is a new one in its place, so the old one stays in the Trash") }
        do { try FileManager.default.moveItem(at: trashed.place, to: trashed.item.url) } catch { throw ReadError("it is no longer in the Trash, or macOS refused") }
    }
}

/// What can be made or downloaded again. A fixed list: some tools also keep things there that can't be, like JetBrains' local history.
enum CleanupRules {
    struct Rule {
        let reason: CleanupItem.Reason
        var title: String?
        var owner: String?
    }

    private static let places: [String: Rule] = [
        "Library/Caches/Google/Chrome": Rule(reason: .appCache, title: "Google Chrome", owner: "com.google.Chrome"),
        "Library/Caches/Firefox": Rule(reason: .appCache, title: "Firefox", owner: "firefox"),
        "Library/Caches/Microsoft Edge": Rule(reason: .appCache, title: "Microsoft Edge", owner: "com.microsoft.edgemac"),
        "Library/Caches/BraveSoftware": Rule(reason: .appCache, title: "Brave", owner: "com.brave.Browser"),
        "Library/Caches/Steam": Rule(reason: .appCache, title: "Steam", owner: "steam"),
        "Library/Caches/Homebrew": Rule(reason: .download, title: "Homebrew downloads"),
        "Library/Caches/CocoaPods": Rule(reason: .download, title: "CocoaPods downloads"),
        "Library/Caches/pip": Rule(reason: .download, title: "pip downloads"),
        "Library/Caches/Yarn": Rule(reason: .download, title: "Yarn downloads"),
        "Library/Caches/node-gyp": Rule(reason: .download, title: "node-gyp downloads"),
        "Library/Caches/ms-playwright": Rule(reason: .download, title: "Playwright browsers"),
        "Library/Caches/ms-playwright-go": Rule(reason: .download, title: "Playwright browsers for Go"),
        "Library/Caches/go-build": Rule(reason: .buildFiles, title: "Go build files"),
        ".npm/_cacache": Rule(reason: .download, title: "npm downloads"),
        ".cache/uv": Rule(reason: .download, title: "uv downloads"),
        ".cache/pip": Rule(reason: .download, title: "pip downloads"),
        ".cache/puppeteer": Rule(reason: .download, title: "Puppeteer browsers"),
        ".gradle/caches": Rule(reason: .download, title: "Gradle downloads"),
        ".cargo/registry": Rule(reason: .download, title: "Cargo downloads"),
        "go/pkg/mod": Rule(reason: .download, title: "Go downloads"),
        "Library/Developer/Xcode/DerivedData": Rule(reason: .buildFiles, title: "Xcode build files", owner: "com.apple.dt.Xcode"),
    ]

    /// Folders that a project's own file says how to make again.
    static let projectFolders = ["node_modules": "package.json", ".build": "Package.swift", "target": "Cargo.toml"]

    /// The path as seen from the home folder.
    static func rule(for path: Substring) -> Rule? {
        if let rule = places[String(path)] { return rule }
        let prefix = "Library/Caches/"
        guard path.hasPrefix(prefix) else { return nil }
        // Apps use their identifier, like com.example.app. macOS looks after its own.
        let name = path.dropFirst(prefix.count), lowercased = name.lowercased()
        guard !name.contains("/"), name.split(separator: ".").count >= 3, !lowercased.contains("com.apple."), !lowercased.contains("jetbrains"),
              !lowercased.contains("android") else { return nil }
        return Rule(reason: .appCache, owner: String(name))
    }
}
