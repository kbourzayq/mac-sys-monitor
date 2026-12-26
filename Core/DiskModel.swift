import Darwin
import Foundation

public struct DiskSpace: Sendable, Equatable {
    public let total, free: UInt64
    public var used: UInt64 { total - min(free, total) }

    static let volume = "/System/Volumes/Data"

    static func read() throws(ReadError) -> DiskSpace {
        var info = statfs()
        guard statfs(volume, &info) == 0, info.f_blocks > 0 else { throw ReadError("macOS did not return the disk's size") }
        return DiskSpace(total: info.f_blocks * UInt64(info.f_bsize), free: info.f_bavail * UInt64(info.f_bsize))
    }
}

public enum DiskKind: String, CaseIterable, Sendable {
    case apps = "Apps", files = "Your files", developer = "Developer files", appData = "App data and caches", other = "macOS and other"
}

/// A folder, or a file big enough to be listed.
public struct DiskItem: Sendable, Equatable {
    public let name: String
    /// Space taken on the disk.
    public let bytes: UInt64
    public let isFolder: Bool
    /// Biggest first. Only the big ones: `smaller` is the rest.
    public let children: [DiskItem]
    public var smaller: UInt64 { bytes - children.reduce(0) { $0 + $1.bytes } }

    public func child(_ path: ArraySlice<String>) -> DiskItem? {
        guard let name = path.first else { return self }
        return children.first { $0.name == name }?.child(path.dropFirst())
    }
}

public struct DiskFile: Sendable, Equatable {
    public let path: String
    public let bytes: UInt64
    /// Last opened or changed, as far as macOS knows.
    public let lastUsed: Date
    let kind: DiskKind
}

/// Files with exactly the same content.
public struct DuplicateFiles: Sendable, Equatable {
    public let paths: [String]
    /// What keeping only one would free.
    public let savings: UInt64
    /// The one to keep in a cleanup, and those that would each free `bytes`.
    let kept: String
    let extras: [String]
    let bytes: UInt64
}

public struct DiskAnalysis: Sendable {
    public let date: Date
    public let root: DiskItem
    public let home: [String]
    public let kinds: [DiskKind: Reading<UInt64>]
    public let largeFiles, oldFiles: [DiskFile]
    public let duplicates: [DuplicateFiles]
    /// What the user could move to the Trash, biggest first.
    public let cleanup: [CleanupItem]
    /// Folders macOS keeps private until the user gives access.
    public let blockedFolders: Int
}
