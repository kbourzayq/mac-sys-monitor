import Foundation
import Testing
@testable import MonitorCore

@Suite struct CleanupTests {
    private let now = Int(Date.now.timeIntervalSince1970)

    private func scan(_ disk: TestDisk) async throws -> [CleanupItem] {
        let limits = DiskScan.Limits(listed: 50_000, old: 50_000, duplicate: 50_000, rebuildable: 50_000)
        return try #require(await DiskScan(root: disk.root, home: "/Users/me", limits: limits).run()?.value).cleanup
    }

    @Test func suggestsOnlyKnownCaches() async throws {
        let disk = TestDisk()
        for path in [".npm/_cacache", ".npm/_npx", "Library/Caches/com.example.player", "Library/Caches/com.apple.Safari", "Library/Caches/JetBrains",
                     "Library/Caches/Unknown", "Library/Application Support/com.example.player", "Documents/com.example.player"] {
            try disk.add("/Users/me/\(path)/data", noise(60_000))
        }
        let items = try await scan(disk)
        #expect(Set(items.map(\.path)) == ["/Users/me/.npm/_cacache", "/Users/me/Library/Caches/com.example.player"])
        #expect(items.allSatisfy { !$0.isUserFile })
    }

    @Test func suggestsBuildFoldersOnlyOfUnusedProjects() async throws {
        let disk = TestDisk(), longAgo = now - 200 * 86_400
        for project in ["old", "active", "repo/web", "stale/web", "nosource"] {
            try disk.add("/Users/me/Projects/\(project)/node_modules/lib", noise(60_000))
            if project != "nosource" { try disk.add("/Users/me/Projects/\(project)/package.json", Data("{}".utf8), changed: project == "active" ? now : longAgo) }
        }
        // The rest of a repository counts as using it.
        try disk.add("/Users/me/Projects/repo/.git/index", Data("x".utf8), changed: longAgo)
        try disk.add("/Users/me/Projects/repo/server/main", Data("x".utf8), changed: now)
        try disk.add("/Users/me/Projects/stale/.git/index", Data("x".utf8), changed: longAgo)
        let items = try await scan(disk)
        #expect(Set(items.map(\.path)) == ["/Users/me/Projects/old/node_modules", "/Users/me/Projects/stale/web/node_modules"])
        #expect(items.allSatisfy { $0.reason == .oldProject(lastUsed: Date(timeIntervalSince1970: Double(longAgo))) })
    }

    @Test func neverSuggestsEveryCopyOrAProjectsFiles() async throws {
        let disk = TestDisk(), data = noise(100_000), longAgo = now - 2 * 365 * 86_400
        for place in ["Downloads", "Desktop", "Documents/Safe"] { try disk.add("/Users/me/\(place)/a", data, changed: longAgo) }
        let shared = noise(90_000)
        try disk.add("/Users/me/Downloads/b", shared)
        try disk.add("/Users/me/Movies/b", shared)
        #expect(clonefile(disk.root + "/Users/me/Downloads/b", disk.root + "/Users/me/Downloads/clone", 0) == 0)
        let asset = noise(80_000)
        try disk.add("/Users/me/Projects/app/.git/index", Data("x".utf8))
        try disk.add("/Users/me/Projects/app/one", asset)
        try disk.add("/Users/me/Projects/app/two", asset)
        try disk.add("/Users/me/Projects/app/old", noise(70_000), changed: longAgo)
        let items = try await scan(disk)
        #expect(Set(items.map(\.path)) == ["/Users/me/Downloads/a", "/Users/me/Desktop/a"])
        #expect(items.allSatisfy { $0.reason == .extraCopy(kept: "/Users/me/Documents/Safe/a") && $0.isUserFile })
    }

    @Test func leavesAloneWhatChangedOrIsInUse() async throws {
        let disk = TestDisk(), data = noise(100_000)
        try disk.add("/Users/me/Documents/a", data)
        try disk.add("/Users/me/Downloads/a", data)
        try disk.add("/Users/me/Library/Caches/com.example.player/data", noise(60_000))
        let items = try await scan(disk)
        let copy = try #require(items.first { $0.isUserFile }), cache = try #require(items.first { !$0.isUserFile })
        func problem(_ item: CleanupItem, _ apps: [RunningApp] = []) -> String? {
            Reading { () throws(ReadError) in try Cleaner.trash(item, running: apps) }.reason
        }
        #expect(problem(cache, [RunningApp(id: "com.example.player", name: "Player")]) == "its app is open")
        try disk.add("/Users/me/Documents/a", noise(100_001))
        #expect(problem(copy) == "the copy to keep has changed since the analysis")
        try disk.add("/Users/me/Downloads/a", noise(100_001))
        #expect(problem(copy) == "it has changed since the analysis")
        // Something else in the cache's place, like a link to a folder that matters.
        try FileManager.default.moveItem(at: cache.url, to: URL(fileURLWithPath: disk.root + "/real"))
        try FileManager.default.createSymbolicLink(atPath: cache.url.path, withDestinationPath: disk.root + "/real")
        #expect(problem(cache) == "it has changed since the analysis")
        #expect(FileManager.default.fileExists(atPath: disk.root + "/real/data"))
    }

    @Test func movesToTheTrashAndBack() async throws {
        let disk = TestDisk()
        try disk.add("/Users/me/Library/Caches/com.example.player/data", noise(60_000))
        let item = try #require(try await scan(disk).first)
        let trashed = try Cleaner.trash(item, running: [])
        #expect(!FileManager.default.fileExists(atPath: item.url.path) && FileManager.default.fileExists(atPath: trashed.place.path))
        try disk.add("/Users/me/Library/Caches/com.example.player/new", Data("new".utf8))
        #expect(throws: ReadError.self) { try Cleaner.putBack(trashed) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: item.url.path) == ["new"], "a new cache is never replaced")
        try FileManager.default.removeItem(at: item.url)
        try Cleaner.putBack(trashed)
        #expect(FileManager.default.fileExists(atPath: item.url.path + "/data") && !FileManager.default.fileExists(atPath: trashed.place.path))
    }

    @Test func recognisesAnOpenApp() async throws {
        let disk = TestDisk()
        try disk.add("/Users/me/Library/Caches/com.example.player.helper/data", noise(60_000))
        try disk.add("/Users/me/Library/Caches/Firefox/data", noise(60_000))
        let items = try await scan(disk)
        func inUse(_ id: String, _ name: String = "x") -> Set<String> { Set(items.filter { $0.isInUse(by: [RunningApp(id: id, name: name)]) }.map(\.url.lastPathComponent)) }
        #expect(inUse("com.example.player") == ["com.example.player.helper"])
        #expect(inUse("org.mozilla.firefox") == ["Firefox"])
        #expect(inUse("com.example.play").isEmpty && inUse("").isEmpty)
    }
}
