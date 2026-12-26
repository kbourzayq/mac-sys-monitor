import Foundation
import Testing
@testable import MonitorCore

/// A small disk of its own. Paths inside it look like the real ones: "/Users/me/…".
final class TestDisk {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/msm-\(UUID())"
    deinit { try? FileManager.default.removeItem(atPath: root) }

    func add(_ path: String, _ data: Data, changed: Int? = nil) throws {
        let url = URL(fileURLWithPath: root + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        guard let changed else { return }
        var times = [timeval(tv_sec: changed, tv_usec: 0), timeval(tv_sec: changed, tv_usec: 0)]
        #expect(utimes(url.path, &times) == 0)
    }
}

func noise(_ bytes: Int) -> Data { Data((0..<bytes).map { _ in UInt8.random(in: 0...255) }) }

@Suite struct DiskTests {
    private func scan(_ disk: TestDisk) async throws -> DiskAnalysis {
        try #require(await DiskScan(root: disk.root, home: "/Users/me", limits: .init(listed: 50_000, old: 50_000, duplicate: 50_000)).run()?.value)
    }

    @Test func addsUpFoldersAndSortsThem() async throws {
        let disk = TestDisk()
        try disk.add("/Applications/Tool.app/Contents/big", noise(200_000))
        try disk.add("/Users/me/Movies/film", noise(400_000))
        try disk.add("/Users/me/Movies/note", noise(100))
        try disk.add("/Users/me/Projects/web/node_modules/lib", noise(100_000))
        try disk.add("/Users/me/Library/Caches/cache", noise(150_000))
        try disk.add("/Users/me/.tool/data", noise(80_000))
        let analysis = try await scan(disk)
        let home = try #require(analysis.root.child(["Users", "me"]))
        #expect(home.children.map(\.name) == ["Movies", "Library", "Projects", ".tool"])
        let movies = try #require(home.child(["Movies"]))
        #expect(movies.children.map(\.name) == ["film"] && movies.smaller > 0 && movies.smaller < 50_000)
        #expect(analysis.root.child(["Applications", "Tool.app"])?.children == [], "an app is one item")
        #expect(analysis.largeFiles.map(\.path).first == "/Users/me/Movies/film")
        #expect(!analysis.largeFiles.contains { $0.path.contains("Tool.app") })
        func bytes(_ kind: DiskKind) -> UInt64 { analysis.kinds[kind]?.value ?? 0 }
        #expect((200_000..<250_000).contains(bytes(.apps)) && (400_000..<450_000).contains(bytes(.files)))
        #expect((150_000..<200_000).contains(bytes(.appData)) && (180_000..<250_000).contains(bytes(.developer)))
        #expect(analysis.blockedFolders == 0)
    }

    @Test func findsOnlyCopiesThatTakeSpace() async throws {
        let disk = TestDisk(), data = noise(100_000)
        var almost = data
        almost[99_999] ^= 1
        try disk.add("/Users/me/a", data)
        try disk.add("/Users/me/b", data)
        try disk.add("/Users/me/almost", almost)
        let shared = noise(120_000)
        try disk.add("/Users/me/original", shared)
        #expect(clonefile(disk.root + "/Users/me/original", disk.root + "/Users/me/clone", 0) == 0)
        try FileManager.default.linkItem(atPath: disk.root + "/Users/me/almost", toPath: disk.root + "/Users/me/link")
        let duplicates = try await scan(disk).duplicates
        #expect(duplicates.map(\.paths) == [["/Users/me/a", "/Users/me/b"]])
        #expect((100_000..<120_000).contains(duplicates.first?.savings ?? 0))
    }

    @Test func oldMeansNeitherOpenedNorChanged() async throws {
        let disk = TestDisk(), longAgo = Int(Date.now.timeIntervalSince1970) - 2 * 365 * 86_400, now = Int(Date.now.timeIntervalSince1970)
        for (name, opened) in [("old", longAgo), ("opened", now)] {
            try disk.add("/Users/me/\(name)", noise(100_000))
            var times = [timeval(tv_sec: opened, tv_usec: 0), timeval(tv_sec: longAgo, tv_usec: 0)]
            #expect(utimes(disk.root + "/Users/me/\(name)", &times) == 0)
        }
        #expect(try await scan(disk).oldFiles.map(\.path) == ["/Users/me/old"])
    }

    @Test func canBeStoppedAndReportsAMissingTestDisk() async {
        let stopped = DiskScan(root: "/Applications")
        stopped.cancel()
        #expect(await stopped.run() == nil)
        #expect(await DiskScan(root: "/does/not/exist").run()?.reason != nil, "not an empty disk")
    }
}

@Test func formatsDiskSizes() {
    #expect(Format.diskSize(674_600_000_000, places: 0) == "675 GB")
    #expect(Format.diskSize(41_520_000_000) == "\(Format.decimal(41.5, places: 1)) GB")
    #expect(Format.diskSize(2_000_000_000_000) == "\(Format.decimal(2, places: 1)) TB")
    #expect(Format.ago(30) == "just now" && Format.ago(300) == "5 min ago" && Format.ago(7_300) == "2 h ago" && Format.ago(200_000) == "2 d ago")
    #expect(Format.diskSize(12_400_000) == "12 MB" && Format.diskSize(400) == "<1 MB" && Format.diskSize(0) == "0 MB")
}
