import XCTest
@testable import FoldLinkCore

final class CleanupTests: XCTestCase {
    func exerciseCleanup(listFails: Bool, active: Bool, unknown: Bool = false, repository: Bool = false, symlink: Bool = false) async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("foldlink-integration.fixture")
        defer { try? FileManager.default.removeItem(at: base) }
        for path in [root, root.appendingPathComponent("source"), root.appendingPathComponent("view-a"), root.appendingPathComponent("view-b"), root.appendingPathComponent("readonly")] {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        }
        try Data().write(to: root.appendingPathComponent(".foldlink-test-root"))
        let original = root.appendingPathComponent("source/original")
        try Data("keep".utf8).write(to: original)
        for name in ["fidelity-file", "fidelity-cache", "fidelity-copy", "fidelity-control", "fidelity-sparse", "fidelity-preallocate"] {
            try Data("fixture".utf8).write(to: root.appendingPathComponent("source/" + name))
        }
        let repo = root.appendingPathComponent("source/workflow-repo")
        if repository {
            let objects = repo.appendingPathComponent(".git/objects/ab")
            try FileManager.default.createDirectory(at: objects, withIntermediateDirectories: true)
            try Data("git fixture".utf8).write(to: repo.appendingPathComponent(".git/config"))
            try Data("object".utf8).write(to: objects.appendingPathComponent(String(repeating: "c", count: 38)))
            try Data("tracked".utf8).write(to: repo.appendingPathComponent("tracked.txt"))
        }
        let unexpected = repository ? repo.appendingPathComponent("unexpected") : root.appendingPathComponent("source/unexpected")
        if unknown {
            if symlink {
                let outside = base.appendingPathComponent("outside")
                try Data("retain".utf8).write(to: outside)
                try FileManager.default.createSymbolicLink(at: unexpected, withDestinationURL: outside)
            } else { try Data("retain".utf8).write(to: unexpected) }
        }
        let cli = base.appendingPathComponent("cli")
        let records = active ? [MountRecord(source: root.appendingPathComponent("source").path, target: root.appendingPathComponent("view-a").path)] : []
        try JSONEncoder().encode(records).write(to: base.appendingPathComponent("mounts.json"))
        try Data("#!/bin/bash\nif [ \"$1\" = list ]; then\n\(listFails ? "exit 1" : "cat \"$(dirname \"$0\")/mounts.json\"")\nelse\nexit 1\nfi\n".utf8).write(to: cli)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let helper = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/integration-cleanup.sh")
        let result = try await ProcessRunner.run(CommandInvocation(executable: "/bin/bash", arguments: [helper.path, root.path, cli.path]))
        if listFails || active {
            XCTAssertNotEqual(result.status, 0)
            XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "keep")
        } else if unknown {
            XCTAssertNotEqual(result.status, 0)
            XCTAssertEqual(try String(contentsOf: unexpected, encoding: .utf8), "retain")
            if repository { XCTAssertEqual(try String(contentsOf: repo.appendingPathComponent(".git/config"), encoding: .utf8), "git fixture") }
        } else {
            XCTAssertEqual(result.status, 0, result.stderr)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        }
    }
    func testCleanupPreservesDataIfMountQueryFails() async throws { try await exerciseCleanup(listFails: true, active: false) }
    func testCleanupPreservesDataIfEscapedJSONReportsBusyMount() async throws { try await exerciseCleanup(listFails: false, active: true) }
    func testCleanupRemovesOnlyUnmountedOwnedFixtures() async throws { try await exerciseCleanup(listFails: false, active: false) }
    func testCleanupPreservesUnknownFiles() async throws { try await exerciseCleanup(listFails: false, active: false, unknown: true) }
    func testCleanupRemovesKnownWorkflowRepository() async throws { try await exerciseCleanup(listFails: false, active: false, repository: true) }
    func testCleanupPreservesRepositoryWithUnknownFile() async throws { try await exerciseCleanup(listFails: false, active: false, unknown: true, repository: true) }
    func testCleanupNeverFollowsRepositorySymlink() async throws { try await exerciseCleanup(listFails: false, active: false, unknown: true, repository: true, symlink: true) }
}
